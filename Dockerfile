# syntax=docker/dockerfile:1
FROM node:24.24.0-slim

ARG DSH_VERSION=latest
ARG NPM_REGISTRY=https://registry.npmjs.org/
ARG GYP_DEVDIR=/usr/local/share/node-gyp
ARG TARGETARCH

ENV HOME=/data \
    DSH_HOME=/data/.dsh \
    COREPACK_ENABLE_DOWNLOAD_PROMPT=0 \
    TZ=Asia/Tokyo \
    LANG=ja_JP.UTF-8 \
    LC_ALL=ja_JP.UTF-8 \
    DSH_BROWSER_VIRTUAL_DISPLAY=1

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        tini gosu git ripgrep jq curl ca-certificates tzdata \
        openssh-client bubblewrap python3 make g++ \
        xvfb xauth locales fonts-liberation fonts-noto-cjk fonts-noto-color-emoji; \
    sed -i 's/^# *ja_JP.UTF-8 UTF-8/ja_JP.UTF-8 UTF-8/; s/^# *zh_CN.UTF-8 UTF-8/zh_CN.UTF-8 UTF-8/; s/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen; \
    locale-gen; \
    mkdir -p /tmp/.X11-unix && chmod 1777 /tmp/.X11-unix; \
    arch="${TARGETARCH:-$(dpkg --print-architecture)}"; \
    if [ "${arch}" = "amd64" ]; then \
        curl -fsSL https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb -o /tmp/chrome.deb; \
        apt-get install -y --no-install-recommends /tmp/chrome.deb; \
        rm -f /tmp/chrome.deb; \
    else \
        apt-get install -y --no-install-recommends chromium; \
    fi; \
    corepack enable; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/*

RUN set -eux; \
    export npm_config_cache=/tmp/npm-cache; \
    npm install -g node-gyp "@deepseek-ai/dsh@${DSH_VERSION}" \
        --registry="${NPM_REGISTRY}" --no-fund --no-audit --loglevel=error; \
    npm_config_devdir="${GYP_DEVDIR}" node-gyp install; \
    rm -rf /tmp/npm-cache /root/.npm

COPY docker/fix-node-pty.sh   /usr/local/bin/
COPY docker/entrypoint.sh     /usr/local/bin/
COPY docker/newest-version.js /usr/local/bin/
COPY docker/check-dsh-tree.js /usr/local/bin/
COPY docker/dsh.patch.yml     /etc/dsh/dsh.patch.yml
RUN chmod 755 /usr/local/bin/fix-node-pty.sh /usr/local/bin/entrypoint.sh \
        /usr/local/bin/newest-version.js /usr/local/bin/check-dsh-tree.js

RUN GYP_DEVDIR="${GYP_DEVDIR}" /usr/local/bin/fix-node-pty.sh /usr/local/lib/node_modules/@deepseek-ai/dsh

ENV NPM_CONFIG_PREFIX=/data/.npm-global \
    npm_config_cache=/data/.npm-cache \
    PATH=/data/.npm-global/bin:$PATH

WORKDIR /workspace
EXPOSE 3080
VOLUME ["/data", "/workspace"]

ENTRYPOINT ["tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["dsh", "web", "--no-open"]
