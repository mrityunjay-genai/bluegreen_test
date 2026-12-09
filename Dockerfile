# One stage, no tricks - easy to read out loud in class.
FROM python:3.12-slim

WORKDIR /app

# Install dependencies first so Docker caches this layer between builds.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app

# Do not run as root.
RUN useradd --create-home appuser
USER appuser

EXPOSE 8000

# --no-access-log: our own middleware already logs every request as JSON,
# and we do not want two different log formats in the same stream.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
