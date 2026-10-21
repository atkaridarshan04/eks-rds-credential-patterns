#!/usr/bin/env python3
"""Creates each database and its migrator/app roles, sets their passwords as
SCRAM-SHA-256 verifiers (plaintext never reaches Postgres), and grants the
app role DML on the migrator's current and future tables."""
import base64
import hashlib
import hmac
import json
import os
import secrets as secrets_module
import sys

import boto3
import psycopg2
from psycopg2 import sql

SCRAM_ITERATIONS = 4096


def scram_sha_256_verifier(password: str, iterations: int = SCRAM_ITERATIONS) -> str:
    salt = secrets_module.token_bytes(16)
    salted_password = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations, dklen=32)
    client_key = hmac.new(salted_password, b"Client Key", hashlib.sha256).digest()
    stored_key = hashlib.sha256(client_key).digest()
    server_key = hmac.new(salted_password, b"Server Key", hashlib.sha256).digest()
    b64 = lambda raw: base64.b64encode(raw).decode("ascii")
    return f"SCRAM-SHA-256${iterations}:{b64(salt)}${b64(stored_key)}:{b64(server_key)}"


def get_secret_json(client, secret_arn: str) -> dict:
    resp = client.get_secret_value(SecretId=secret_arn)
    return json.loads(resp["SecretString"])


def ensure_role(cur, role_name: str) -> None:
    cur.execute("SELECT 1 FROM pg_roles WHERE rolname = %s", (role_name,))
    if cur.fetchone() is None:
        print(f"creating role {role_name}")
        cur.execute(sql.SQL("CREATE ROLE {} WITH LOGIN").format(sql.Identifier(role_name)))
    # CREATEROLE doesn't grant membership in the role it creates; needed for OWNER/FOR ROLE below.
    cur.execute(sql.SQL("GRANT {} TO CURRENT_USER").format(sql.Identifier(role_name)))


def ensure_database(cur, db_name: str, owner_role: str) -> bool:
    cur.execute("SELECT 1 FROM pg_database WHERE datname = %s", (db_name,))
    if cur.fetchone() is None:
        print(f"creating database {db_name} owned by {owner_role}")
        cur.execute(sql.SQL("CREATE DATABASE {} OWNER {}").format(sql.Identifier(db_name), sql.Identifier(owner_role)))
        return True
    cur.execute(sql.SQL("ALTER DATABASE {} OWNER TO {}").format(sql.Identifier(db_name), sql.Identifier(owner_role)))
    return False


def set_role_password(cur, role_name: str, verifier: str) -> None:
    cur.execute(sql.SQL("ALTER ROLE {} PASSWORD %s").format(sql.Identifier(role_name)), (verifier,))


def grant_database_privileges(conn, db_name: str, migrator_role: str, app_role: str) -> None:
    with conn.cursor() as cur:
        cur.execute(sql.SQL("GRANT ALL ON SCHEMA public TO {}").format(sql.Identifier(migrator_role)))
        cur.execute(sql.SQL("REVOKE CREATE ON SCHEMA public FROM PUBLIC"))

        cur.execute(sql.SQL("GRANT CONNECT ON DATABASE {} TO {}").format(sql.Identifier(db_name), sql.Identifier(app_role)))
        cur.execute(sql.SQL("GRANT USAGE ON SCHEMA public TO {}").format(sql.Identifier(app_role)))
        cur.execute(
            sql.SQL("GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO {}").format(sql.Identifier(app_role))
        )
        cur.execute(
            sql.SQL("GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO {}").format(sql.Identifier(app_role))
        )
        # Covers tables the migrator creates later, with no re-run needed.
        cur.execute(
            sql.SQL("ALTER DEFAULT PRIVILEGES FOR ROLE {} IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO {}").format(
                sql.Identifier(migrator_role), sql.Identifier(app_role)
            )
        )
        cur.execute(
            sql.SQL("ALTER DEFAULT PRIVILEGES FOR ROLE {} IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO {}").format(
                sql.Identifier(migrator_role), sql.Identifier(app_role)
            )
        )
    conn.commit()


def main() -> None:
    pg_host = os.environ["PGHOST"]
    pg_port = int(os.environ.get("PGPORT", "5432"))
    master_secret_arn = os.environ["MASTER_SECRET_ARN"]
    role_specs = json.loads(os.environ["ROLE_SPECS_JSON"])

    secrets_client = boto3.client("secretsmanager")
    master = get_secret_json(secrets_client, master_secret_arn)

    admin_conn = psycopg2.connect(
        host=pg_host, port=pg_port, dbname="postgres",
        user=master["username"], password=master["password"], sslmode="require",
    )
    admin_conn.autocommit = True

    databases = {}
    for spec in role_specs.values():
        databases.setdefault(spec["database"], {"migrator": None, "app": None})
        databases[spec["database"]][spec["purpose"]] = spec

    with admin_conn.cursor() as cur:
        for db_name, roles in databases.items():
            migrator = roles["migrator"]
            app = roles["app"]

            ensure_role(cur, migrator["role"])
            created = ensure_database(cur, db_name, migrator["role"])
            ensure_role(cur, app["role"])

            if created:
                # Safe only for a database we just created - nothing has connected yet.
                # An existing database (migration.md) needs this revoked by hand instead.
                cur.execute(sql.SQL("REVOKE CONNECT ON DATABASE {} FROM PUBLIC").format(sql.Identifier(db_name)))

            migrator_secret = get_secret_json(secrets_client, migrator["secret_arn"])
            set_role_password(cur, migrator["role"], scram_sha_256_verifier(migrator_secret["password"]))

            app_secret = get_secret_json(secrets_client, app["secret_arn"])
            set_role_password(cur, app["role"], scram_sha_256_verifier(app_secret["password"]))

    admin_conn.close()

    for db_name, roles in databases.items():
        db_conn = psycopg2.connect(
            host=pg_host, port=pg_port, dbname=db_name,
            user=master["username"], password=master["password"], sslmode="require",
        )
        try:
            grant_database_privileges(db_conn, db_name, roles["migrator"]["role"], roles["app"]["role"])
        finally:
            db_conn.close()

    print(f"bootstrap complete for databases: {', '.join(databases.keys())}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"bootstrap failed: {exc}", file=sys.stderr)
        sys.exit(1)
