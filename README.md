# dsh-docker

自用的 `@deepseek-ai/dsh` Docker 化实现（支持 `linux/amd64` 与 `linux/arm64`），镜像发布在 `ghcr.io/yukari-lily/dsh`。

## 内置环境

- Node.js `24.24.0-slim`、`tini`、`gosu`、`git`、`ripgrep`、`jq`、`bubblewrap`
- 默认时区与区域：`TZ=Asia/Tokyo`、`LANG=ja_JP.UTF-8`（同时生成 `zh_CN.UTF-8`、`en_US.UTF-8`）
- 虚拟桌面与浏览器：`Xvfb`（`DSH_BROWSER_VIRTUAL_DISPLAY=1`）+ Chrome（amd64）/ Chromium（arm64）+ Noto CJK / Emoji 字体
- 预装 `node-gyp` 与 `node-pty` 编译环境，启动时自动校验并按需重编 `node-pty`

## 快速启动

参考 [compose.yml](./compose.yml)：

```bash
docker compose up -d
```

数据卷：

- `./data:/data`：存放 `.dsh` 配置、持久化全局包（`/data/.npm-global`）与 npm 缓存（`/data/.npm-cache`）
- `./workspace:/workspace`：工作区目录

## 常用环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `PUID` / `PGID` | `1000` / `1000` | 容器内运行用户与组 ID |
| `TZ` | `Asia/Tokyo` | 时区 |
| `DSH_PUBLIC_URL` | 无 | 反代后的对外 URL，仅对 `dsh web` 注入 `--public-url` |
| `DSH_TRUSTED_HOSTS` | 无 | 可信域名，支持空格或逗号分隔，仅对 `dsh web` 注入 `--trusted-host` |
| `DSH_HOST` | 自动探测网卡 IPv4 | 覆盖 `dsh web --host` 绑定地址 |
| `DSH_CHANNEL` | `rc` | 自动更新通道：`stable`、`rc`、`beta`、`alpha`、`all` |
| `DSH_AUTO_UPDATE` | `1` | 设为 `0` 关闭启动时自动更新 |
| `NPM_REGISTRY` | npm 官方源 | 启动更新与运行期 `npm` 使用的 registry |

## 说明

- 启动时仅在卷上的 `dsh` 缺失、损坏或版本低于镜像版本时才会用镜像版本初始化/升级，避免拉取新镜像时把卷上已自动更新的高版本降级。
- 镜像内 `/usr/local/bin` 与 `/usr/local/lib/node_modules` 保持 `root` 只读，降低容器内普通进程篡改启动脚本的风险。
- 非 `web` 子命令（如 `dsh --version`）不会注入 web 专属参数。

## 测试

```bash
sh -n docker/entrypoint.sh docker/fix-node-pty.sh
node --test test/*.test.js
```
