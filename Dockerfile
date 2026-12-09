# syntax=docker/dockerfile:1

# Exact versions so the build is reproducible (same image every time).
ARG PYTHON_IMAGE=python:3.14.11-alpine3.25
ARG UV_IMAGE=ghcr.io/astral-sh/uv:0.13.13

FROM ${UV_IMAGE} AS uv

# ---------- Stage 1: build the virtual environment ----------
FROM ${PYTHON_IMAGE} AS builder

COPY --from=uv /uv /usr/local/bin/uv

# copy: files are copied into .venv, not hard-linked to the cache
# never: use the Python from the base image, do not download another one
# frozen: install exactly what uv.lock says, fail if it is outdated
ENV UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never \
    UV_FROZEN=1

WORKDIR /app

# Only the dependency files first: this layer stays cached while
# pyproject.toml and uv.lock do not change.
COPY pyproject.toml uv.lock .python-version ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --no-dev --no-install-project

# Remove debug symbols from the compiled extensions (~15 MB less).
# binutils is only installed here, it never reaches the final image.
RUN apk add --no-cache binutils \
 && find /app/.venv -name "*.so*" -type f -exec strip --strip-unneeded {} +

# ---------- Stage 2: runtime image ----------
FROM ${PYTHON_IMAGE}

COPY --from=uv /uv /usr/local/bin/uv

# no-sync: `uv run` uses the .venv as it is, it never downloads anything at runtime
ENV UV_NO_SYNC=1 \
    UV_PYTHON_DOWNLOADS=never \
    UV_CACHE_DIR=/tmp/uv-cache \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

# Unprivileged user; it owns /app because SQLite writes database.db there.
RUN adduser -D -H -u 10001 app \
 && mkdir /app \
 && chown app:app /app
WORKDIR /app

COPY --from=builder /app/.venv /app/.venv
COPY . .

USER app
EXPOSE 8000

CMD ["uv", "run", "fastapi", "run"]
