#!/bin/sh
# Container start: wait for Postgres, apply migrations, collect static, start Gunicorn.
set -eu

echo "Waiting for database..."
i=0
until python -c "import django,os;os.environ.setdefault('DJANGO_SETTINGS_MODULE','kyisa_cms.settings');django.setup();from django.db import connection;connection.ensure_connection()" 2>/dev/null; do
  i=$((i+1))
  if [ "$i" -ge 30 ]; then echo "Database not reachable after 60s" >&2; exit 1; fi
  sleep 2
done

python manage.py migrate --noinput
python manage.py collectstatic --noinput --verbosity 0

# 2 workers x 4 threads fits a 1 GB instance; long timeout for large uploads.
exec gunicorn kyisa_cms.wsgi \
  --bind 0.0.0.0:8080 \
  --workers "${GUNICORN_WORKERS:-2}" \
  --threads "${GUNICORN_THREADS:-4}" \
  --worker-class gthread \
  --timeout 300 \
  --max-requests 1000 --max-requests-jitter 100 \
  --access-logfile - --error-logfile -
