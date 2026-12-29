#!/bin/sh
set -eu

log() { printf '[dsh] %s\n' "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }

DSH_HOME="${DSH_HOME:-/data/.dsh}"
DSH_WORKSPACE="${DSH_WORKSPACE:-/workspace}"
PUID="${PUID:-1000}"
PGID="${PGID:-1000}"
export HOME="${HOME:-/data}" DSH_HOME

IMAGE_DSH=/usr/local/lib/node_modules/@deepseek-ai/dsh
NPM_PREFIX="${NPM_CONFIG_PREFIX:-/data/.npm-global}"
NPM_CACHE="${npm_config_cache:-/data/.npm-cache}"
PERSIST_DSH="$NPM_PREFIX/lib/node_modules/@deepseek-ai/dsh"

export NPM_CONFIG_PREFIX="$NPM_PREFIX"
export npm_config_cache="$NPM_CACHE"
export PATH="$NPM_PREFIX/bin:$PATH"
if [ -n "${NPM_REGISTRY:-}" ]; then
  export npm_config_registry="$NPM_REGISTRY"
fi

version_at() {
  node -e 'try{process.stdout.write(require(process.argv[1]).version)}catch{}' \
    "$1/package.json" 2>/dev/null || true
}

semver_gt() {
  [ -n "$1" ] && [ -n "$2" ] && node /usr/local/bin/newest-version.js --compare "$1" "$2" >/dev/null 2>&1
}

dsh_tree_ok() {
  [ -f "$1/lib/bin.js" ] || return 1
  report="$(node /usr/local/bin/check-dsh-tree.js "$1" 2>&1)" && return 0
  printf '%s\n' "$report" | head -n 5 | while IFS= read -r line; do log "  $line"; done
  return 1
}

dsh_entry() {
  if dsh_tree_ok "$PERSIST_DSH"; then
    printf '%s\n' "$PERSIST_DSH/lib/bin.js"
    return 0
  fi
  [ -d "$PERSIST_DSH" ] && log "卷上的 dsh 不完整，使用镜像默认版本 $(version_at "$IMAGE_DSH")"
  if [ -f "$IMAGE_DSH/lib/bin.js" ]; then
    printf '%s\n' "$IMAGE_DSH/lib/bin.js"
    return 0
  fi
  command -v dsh 2>/dev/null || true
}

link_dsh_bin() {
  mkdir -p "$NPM_PREFIX/bin"
  ln -sfn ../lib/node_modules/@deepseek-ai/dsh/lib/bin.js "$NPM_PREFIX/bin/dsh"
}

swap_in() {
  rm -rf "$PERSIST_DSH.old"
  had_old=0
  if [ -d "$PERSIST_DSH" ]; then
    mv "$PERSIST_DSH" "$PERSIST_DSH.old"
    had_old=1
  fi
  if ! mv "$1" "$PERSIST_DSH"; then
    if [ "$had_old" = "1" ]; then
      mv "$PERSIST_DSH.old" "$PERSIST_DSH" || true
    fi
    return 1
  fi
  rm -rf "$PERSIST_DSH.old"
  link_dsh_bin
}

copy_image_to_persist() {
  image_version="$(version_at "$IMAGE_DSH")"
  [ -n "$image_version" ] || return 1
  log "持久化 dsh：用镜像里的 ${image_version} 初始化 $NPM_PREFIX"
  mkdir -p "$NPM_PREFIX/lib/node_modules/@deepseek-ai"
  rm -rf "$PERSIST_DSH.tmp"
  if cp -a "$IMAGE_DSH" "$PERSIST_DSH.tmp" && swap_in "$PERSIST_DSH.tmp"; then
    return 0
  fi
  rm -rf "$PERSIST_DSH.tmp"
  log "持久化 dsh 失败，继续用镜像里的版本"
  return 1
}

install_dsh() {
  stage="$NPM_PREFIX/.staging"
  rm -rf "$stage"
  if ! npm install -g --prefix "$stage" "@deepseek-ai/dsh@$1" \
    --no-fund --no-audit --loglevel=error \
    --fetch-retries=1 --fetch-retry-mintimeout=2000 --fetch-retry-maxtimeout=5000 --fetch-timeout=15000; then
    rm -rf "$stage"
    return 1
  fi
  if ! dsh_tree_ok "$stage/lib/node_modules/@deepseek-ai/dsh"; then
    log "新装的 $1 不完整，丢弃"
    rm -rf "$stage"
    return 1
  fi
  if ! swap_in "$stage/lib/node_modules/@deepseek-ai/dsh"; then
    rm -rf "$stage"
    return 1
  fi
  rm -rf "$stage"
}

newest_version() {
  npm view @deepseek-ai/dsh versions --json --silent \
    --fetch-retries=1 --fetch-retry-mintimeout=2000 --fetch-retry-maxtimeout=5000 --fetch-timeout=10000 2>/dev/null \
    | node /usr/local/bin/newest-version.js "${DSH_CHANNEL:-rc}" || true
}

maybe_auto_update() {
  current="$1"
  if [ "${DSH_AUTO_UPDATE:-1}" = "0" ]; then
    log "auto-update: 已关闭"
    return 1
  fi
  log "auto-update: 检查更新 (通道: ${DSH_CHANNEL:-rc})"
  latest="$(newest_version | tail -n1 | tr -d '[:space:]')"
  if [ -z "$latest" ]; then
    log "auto-update: 未获取到可用版本，继续用 ${current:-未知版本}"
    return 1
  fi
  if [ "$latest" = "$current" ] && [ "${persist_ok:-0}" = "1" ]; then
    log "auto-update: 已是最新 ${current}"
    return 1
  fi
  log "auto-update: ${current:-未知} -> ${latest}"
  if install_dsh "$latest"; then
    log "auto-update: 完成，当前 $(version_at "$PERSIST_DSH")"
    return 0
  fi
  log "auto-update: 安装失败，继续用 ${current:-当前版本}"
  return 1
}

ensure_owner() {
  target="$1"
  mkdir -p "$target"
  if [ "$(stat -c '%u:%g' "$target")" != "${PUID}:${PGID}" ]; then
    log "修正属主 $target -> ${PUID}:${PGID}"
    chown -R "${PUID}:${PGID}" "$target"
  fi
}

detect_host_addr() {
  node -e '
    const ifs = require("os").networkInterfaces();
    const score = (name) => /^(eth|en)/.test(name) ? 0 : /^(docker|br-|veth|virbr|cni|flannel|tun|tap|tailscale|wg)/.test(name) ? 2 : 1;
    const found = [];
    for (const [name, list] of Object.entries(ifs)) {
      if (name === "lo") continue;
      for (const a of list || []) {
        if ((a.family === "IPv4" || a.family === 4) && !a.internal) found.push([score(name), a.address]);
      }
    }
    found.sort((a, b) => a[0] - b[0]);
    if (found.length) console.log(found[0][1]);
  '
}

# 阶段 1：root
if [ "$(id -u)" = "0" ]; then
  for d in "$HOME" "$DSH_HOME" "$DSH_WORKSPACE" "$NPM_CACHE"; do
    ensure_owner "$d"
  done

  if [ ! -d "$PERSIST_DSH" ] && [ -d "$PERSIST_DSH.old" ] && dsh_tree_ok "$PERSIST_DSH.old"; then
    log "检测到上次中断残留，恢复 $PERSIST_DSH.old"
    mv "$PERSIST_DSH.old" "$PERSIST_DSH"
    link_dsh_bin
  fi
  rm -rf "$NPM_PREFIX/.staging" "$PERSIST_DSH.tmp" "$PERSIST_DSH.old"

  persist_ok=0
  if [ -d "$PERSIST_DSH" ] && dsh_tree_ok "$PERSIST_DSH"; then
    persist_ok=1
  fi

  image_version="$(version_at "$IMAGE_DSH")"
  persist_version=""
  [ "$persist_ok" = "1" ] && persist_version="$(version_at "$PERSIST_DSH")"

  if [ "$persist_ok" = "0" ]; then
    [ -d "$PERSIST_DSH" ] && log "卷上的 dsh 不完整，用镜像重新初始化"
    if copy_image_to_persist; then
      persist_ok=1
      persist_version="$image_version"
    fi
  elif semver_gt "$image_version" "$persist_version"; then
    log "镜像版本 (${image_version}) 高于卷上版本 (${persist_version})，执行升级"
    if copy_image_to_persist; then
      persist_version="$image_version"
    fi
  fi

  if [ "$persist_ok" = "1" ]; then
    current_version="$persist_version"
  else
    current_version="$image_version"
  fi
  if maybe_auto_update "$current_version"; then
    persist_ok=1
  fi

  if [ "$persist_ok" = "1" ]; then
    /usr/local/bin/fix-node-pty.sh "$PERSIST_DSH" || log "node-pty 检查异常"
    export _DSH_ENTRY_OK=persist
  else
    /usr/local/bin/fix-node-pty.sh "$IMAGE_DSH" || log "node-pty 检查异常"
    export _DSH_ENTRY_OK=image
  fi

  for d in "$NPM_PREFIX" "$NPM_CACHE"; do
    if [ -d "$d" ] && [ -n "$(find "$d" \( ! -user "$PUID" -o ! -group "$PGID" \) -print -quit 2>/dev/null)" ]; then
      log "修正 $d 属主 -> ${PUID}:${PGID}"
      chown -R "${PUID}:${PGID}" "$d"
    fi
  done

  exec gosu "${PUID}:${PGID}" "$0" "$@"
fi

# 阶段 2：非特权
if [ "${_DSH_ENTRY_OK:-}" = "persist" ] && [ -f "$PERSIST_DSH/lib/bin.js" ]; then
  dsh_bin="$PERSIST_DSH/lib/bin.js"
elif [ "${_DSH_ENTRY_OK:-}" = "image" ] && [ -f "$IMAGE_DSH/lib/bin.js" ]; then
  dsh_bin="$IMAGE_DSH/lib/bin.js"
else
  dsh_bin="$(dsh_entry)"
fi
unset _DSH_ENTRY_OK

[ -n "$dsh_bin" ] || die "找不到 dsh，镜像构建异常"
[ -w "$DSH_HOME" ] || die "DSH_HOME=$DSH_HOME 对 uid $(id -u) 不可写"
mkdir -p "$DSH_WORKSPACE"

case "${1:-}" in
  dsh|*/dsh)
    shift
    log "dsh $(version_at "${dsh_bin%/lib/bin.js}") <- $dsh_bin"
    if [ "${1:-}" = "web" ]; then
      shift
      has_host=0
      for arg in "$@"; do
        case "$arg" in
          --host|--host=*) has_host=1; break ;;
        esac
      done
      set -- web --patch /etc/dsh/dsh.patch.yml "$@"
      if [ -n "${DSH_TRUSTED_HOSTS:-}" ]; then
        set -f
        old_ifs="$IFS"
        IFS="$(printf ',\t\n ')"
        for h in $DSH_TRUSTED_HOSTS; do
          [ -n "$h" ] && set -- "$@" --trusted-host "$h"
        done
        IFS="$old_ifs"
        set +f
      fi
      [ -n "${DSH_PUBLIC_URL:-}" ] && set -- "$@" --public-url "$DSH_PUBLIC_URL"
      if [ "$has_host" = "0" ]; then
        host_addr="${DSH_HOST:-$(detect_host_addr)}"
        [ -n "$host_addr" ] || die "拿不到容器 IPv4 地址（可设置 DSH_HOST）"
        set -- "$@" --host "$host_addr"
      fi
    fi
    set -- node --expose-internals "$dsh_bin" "$@"
    ;;
esac

log "启动: $*"
exec "$@"
