# From example at: https://github.com/astral-sh/uv-docker-example/blob/main/multistage.Dockerfile

# Build the web app (ui/, Vue + Codex, TypeScript: type-checked first) into src/wikicross/web
FROM node:22-slim AS web
WORKDIR /app
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY tsconfig.json ./
COPY ui ui
RUN npm run build:web

# Build app dependencies
FROM python:3.15-slim-bookworm@sha256:d774b04182cb28e408cc2857045ca7de23fcd4e813e901ea7c7038c0f43c8017 AS builder
WORKDIR /app

ENV UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy
COPY --from=ghcr.io/astral-sh/uv:latest /uv /bin/

RUN --mount=type=cache,target=/root/.cache/uv \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    --mount=type=bind,source=.python-version,target=.python-version \
    uv sync --locked --no-dev --group otel --no-install-project --no-editable

# Build app
COPY . .
COPY --from=web /app/src/wikicross/web src/wikicross/web
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --locked --no-dev --group otel --no-editable


# Copy app to runtime stage
FROM python:3.15-slim-bookworm@sha256:d774b04182cb28e408cc2857045ca7de23fcd4e813e901ea7c7038c0f43c8017
WORKDIR /app

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
    dumb-init=1.2.5-2 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /app/.venv /app/.venv

# Place executables in the environment at the front of the path
ENV PATH="/app/.venv/bin:$PATH"

ENTRYPOINT ["/usr/bin/dumb-init", "--"]
# Not the `wikicross` script: that binds 127.0.0.1, and Caddy reaches the app from another container.
# Only Caddy can reach the app (no published port), so its X-Forwarded-For is trusted as the client IP.
# Under opentelemetry-instrument: traces and metrics as the OTEL_* variables say (docker-compose.yml).
CMD ["opentelemetry-instrument", "uvicorn", "wikicross.app:app", "--host", "0.0.0.0", "--port", "8000", "--forwarded-allow-ips", "*"]
