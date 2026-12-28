FROM python:3.15-alpine AS build
WORKDIR /build
COPY requirements.txt .
RUN python -m venv /venv && /venv/bin/pip install --no-cache-dir --require-hashes -r requirements.txt \
    && /venv/bin/pip uninstall -y pip

FROM python:3.15-alpine
# Latest security fixes, and no package installer in the final image
RUN apk upgrade --no-cache && pip uninstall -y pip && adduser -D -u 10001 app
COPY --from=build /venv /venv
WORKDIR /srv
COPY headway_api headway_api
ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION PATH=/venv/bin:$PATH PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
USER 10001
EXPOSE 8000
CMD ["uvicorn", "headway_api.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
