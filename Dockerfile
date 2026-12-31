FROM node:22-bookworm-slim AS sandbox-build
RUN apt-get update \
    && apt-get install -y --no-install-recommends gcc libc6-dev linux-libc-dev \
    && rm -rf /var/lib/apt/lists/*
COPY download-sandbox.c /src/download-sandbox.c
RUN gcc -std=c11 -O2 -Wall -Wextra -Werror /src/download-sandbox.c -o /download-sandbox

FROM node:22-bookworm-slim

# Official stable release; versions and hashes are updated together, never at runtime.
ARG YTDLP_VERSION=2026.12.12
ARG YTDLP_WHEEL_URL=https://files.pythonhosted.org/packages/c8/b0/648ddb4e9c0a03af66f85e363f8034def1ca281c48e73118238e00676299/yt_dlp-2026.12.12-py3-none-any.whl
ARG YTDLP_SHA256=76b13e5485f34841bf10807be1103bb9d8e0551c0aef9aedbfd0e8eb69d9d974
ARG YTDLP_EJS_VERSION=0.9.0
ARG YTDLP_EJS_WHEEL_URL=https://files.pythonhosted.org/packages/96/5b/283da7401a1450e3da44781dc95c6877ffb66769094e4cccf2a3f5443a66/yt_dlp_ejs-0.9.0-py3-none-any.whl
ARG YTDLP_EJS_SHA256=26645e3c6ef8cf9fe1ecd99fbbc56c4e2571ee00d0e405bf042b8ceeed55659b
ARG FFMPEG_PACKAGE_VERSION=7:5.1.9-0+deb12u1

ENV NODE_ENV=production \
    PORT=3000 \
    HOST=0.0.0.0 \
    AUTH_REQUIRED=false \
    DOWNLOAD_TMP_DIR=/tmp/downloads \
    YTDLP_PATH=/usr/local/bin/yt-dlp \
    FFMPEG_PATH=/usr/bin/ffmpeg \
    DOWNLOAD_SANDBOX_PATH=/usr/local/bin/download-sandbox \
    MAX_CONCURRENT_DOWNLOADS=1 \
    MAX_DOWNLOAD_SECONDS=600 \
    JOB_TTL_SECONDS=300 \
    MAX_OUTPUT_MB=64 \
    MAX_TEMP_MB=192

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl python3 python3-pycryptodome ffmpeg="${FFMPEG_PACKAGE_VERSION}" \
    && curl --fail --location --silent --show-error "$YTDLP_WHEEL_URL" --output /tmp/yt-dlp.whl \
    && echo "${YTDLP_SHA256}  /tmp/yt-dlp.whl" | sha256sum --check --status \
    && python3 -m zipfile -e /tmp/yt-dlp.whl /opt/yt-dlp \
    && curl --fail --location --silent --show-error "$YTDLP_EJS_WHEEL_URL" --output /tmp/yt-dlp-ejs.whl \
    && echo "${YTDLP_EJS_SHA256}  /tmp/yt-dlp-ejs.whl" | sha256sum --check --status \
    && python3 -m zipfile -e /tmp/yt-dlp-ejs.whl /opt/yt-dlp \
    && python3 -c "import sys; sys.path.insert(0, '/opt/yt-dlp'); from importlib.metadata import version; assert version('yt-dlp') == '${YTDLP_VERSION}'; import yt_dlp_ejs; from yt_dlp.extractor.youtube.jsc._builtin import vendor; assert yt_dlp_ejs.version == '${YTDLP_EJS_VERSION}' == vendor.VERSION; from yt_dlp_ejs.yt import solver; assert solver.core() and solver.lib(); from Cryptodome.Cipher import AES" \
    && rm /tmp/yt-dlp.whl /tmp/yt-dlp-ejs.whl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --chown=node:node package.json server.js network-policy.js egress-proxy.js guarded-downloader.py private-session.js media-output.js private_cookie_policy.py playlist-links.js playlist-store.js playlist-preview.js single_media_policy.py automatic-delivery.js playlist-archive.js archive-output.js archive-worker.py ./
COPY --from=sandbox-build /download-sandbox /usr/local/bin/download-sandbox
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint
COPY yt-dlp-launcher.sh /usr/local/bin/yt-dlp
RUN chmod 0755 /usr/local/bin/docker-entrypoint /usr/local/bin/yt-dlp /usr/local/bin/download-sandbox \
    && python3 -c "import ast; ast.parse(open('/app/guarded-downloader.py').read()); ast.parse(open('/app/private_cookie_policy.py').read()); ast.parse(open('/app/single_media_policy.py').read()); ast.parse(open('/app/archive-worker.py').read())" \
    && mkdir -p /tmp/downloads /tmp/yt-dlp \
    && chown node:node /tmp/downloads /tmp/yt-dlp

ENV TMPDIR=/tmp/yt-dlp \
    PYTHONDONTWRITEBYTECODE=1
USER node

EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3000)+'/healthz').then(r=>{if(!r.ok)process.exit(1);return r.json()}).then(d=>{if(d.status!=='ok')process.exit(1)}).catch(()=>process.exit(1))"
ENTRYPOINT ["/usr/local/bin/docker-entrypoint"]
CMD ["node", "server.js"]

