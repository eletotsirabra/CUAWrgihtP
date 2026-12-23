# syntax=docker/dockerfile:1
FROM python:3.12.16-slim-trixie@sha256:d348349087e79cfc52b4a3eda389c62ff9cee8f71f01cafb9e0f4e3e7eb70c14 AS base
ENV LANG=C.UTF-8 LC_ALL=C.UTF-8 PYTHONUTF8=1 PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright
RUN apt-get update && apt-get install -y --no-install-recommends \
    bash ca-certificates git fonts-noto-cjk fontconfig && rm -rf /var/lib/apt/lists/*

# Only fetch public upstream history. Never send a local .git directory to BuildKit.
FROM base AS upstream
WORKDIR /app
RUN git init -q && git fetch -q --depth=1 https://github.com/microsoft/CUAWright.git 35dbcf389ce2d9a77eb22f539c79a1274ea53559 \
    && git checkout -q --detach FETCH_HEAD && test "$(git rev-parse HEAD)" = 35dbcf389ce2d9a77eb22f539c79a1274ea53559

FROM base AS runtime
LABEL org.opencontainers.image.source="https://github.com/microsoft/CUAWright" \
      org.opencontainers.image.revision="35dbcf389ce2d9a77eb22f539c79a1274ea53559"
WORKDIR /app
COPY requirements-linux.lock requirements-research.txt /opt/baseline/
RUN python -m pip install --require-hashes --only-binary=:all: -r /opt/baseline/requirements-linux.lock \
    && python -m pip install --no-index -r /opt/baseline/requirements-research.txt
# The Playwright Node driver needs libatomic even to run install-deps.
RUN apt-get update && apt-get install -y --no-install-recommends libatomic1 \
    && python -m playwright install-deps chromium && rm -rf /var/lib/apt/lists/*
RUN python -m playwright install --only-shell chromium && chmod -R a+rX /opt/ms-playwright
# Writable ephemeral build mount keeps upstream setup.py's git inspection functional.
# Editable path /app/src is identical at build time and after the runtime bind mount.
RUN --mount=type=bind,from=upstream,source=/app,target=/app,rw \
    python -m pip install --no-build-isolation --no-index --no-deps -e . \
    && python -m pip check
COPY --from=upstream /app/src /app/src
COPY --from=upstream /app/.claude-plugin/plugin.json /app/.claude-plugin/plugin.json
COPY --from=upstream /app/.codex-plugin/plugin.json /app/.codex-plugin/plugin.json
RUN useradd --create-home --uid 10001 --shell /bin/bash agent \
    && mkdir -p /app/workspace /app/outputs /app/logs \
    && chown agent:agent /app/workspace /app/outputs /app/logs \
    && python -m pip freeze --all > /opt/baseline/freeze.txt \
    && dpkg-query -W > /opt/baseline/debian-packages.txt
USER 10001:10001
WORKDIR /app/workspace
RUN python -c "import cuawright.webwright, playwright.sync_api, sys; assert sys.version_info[:2] == (3, 12)"
CMD ["/bin/bash"]
