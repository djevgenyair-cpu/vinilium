FROM python:3.12-slim

LABEL org.opencontainers.image.source="https://github.com/djevgenyair-cpu/vinilium"
LABEL org.opencontainers.image.description="VINILIUM album server with web admin"
LABEL org.opencontainers.image.licenses="MIT"

WORKDIR /srv
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app ./app

ENV VINILIUM_DATA_DIR=/data \
    PYTHONUNBUFFERED=1
VOLUME /data
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/api/health', timeout=4)" || exit 1

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers"]
