FROM python:3.12-slim-bookworm
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
    && useradd --uid 1000 --create-home appuser
COPY . .
USER appuser
EXPOSE 8005
HEALTHCHECK --interval=30s --timeout=3s CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8005/health')"
CMD ["gunicorn", "--bind", "0.0.0.0:8005", "app:app"]
