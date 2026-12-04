# KYISA CMS production image (works on both x86_64 and ARM/Graviton).
# psycopg[binary] ships prebuilt wheels, so no compiler is needed.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

COPY requirements.txt .
RUN pip install -r requirements.txt

COPY . .

# Run as an unprivileged user
RUN useradd --system --uid 10001 --home /app kyisa \
 && mkdir -p /app/staticfiles /app/media \
 && chown -R kyisa:kyisa /app/staticfiles /app/media \
 && chmod +x /app/deploy/entrypoint.sh
USER kyisa

EXPOSE 8080
ENTRYPOINT ["/app/deploy/entrypoint.sh"]
