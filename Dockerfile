# From example at: https://github.com/astral-sh/uv-docker-example/blob/main/multistage.Dockerfile

# Build the web app (ui/, Vue + Codex, TypeScript: type-checked first) into src/wikicross/web
FROM node:22-slim@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e AS web
WORKDIR /app
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY tsconfig.json ./
COPY ui ui
RUN npm run build:web

# Build app dependencies
FROM python:3.13-slim-bookworm@sha256:e7eb637a371cde6969075753238611dfda78dc9eeea4b5790708ebf4f1addee7 AS builder
WORKDIR /app

ENV UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy
COPY --from=ghcr.io/astral-sh/uv:latest@sha256:63f073253f2826c7776cfd6072c08003422c4ada0ed87c7edc734ad2358f2c7f /uv /bin/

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
FROM python:3.13-slim-bookworm@sha256:e7eb637a371cde6969075753238611dfda78dc9eeea4b5790708ebf4f1addee7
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
