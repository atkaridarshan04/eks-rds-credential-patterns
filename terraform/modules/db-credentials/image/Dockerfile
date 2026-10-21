FROM python:3.12-slim

RUN pip install --no-cache-dir boto3==1.35.* psycopg2-binary==2.9.*

# bootstrap.py is mounted from a ConfigMap at runtime, not baked in - rebuild only on dependency changes.
ENTRYPOINT ["python3"]
