# Nginx Unprivileged 基础运行镜像（`ghcr.io/atengk/nginx-unprivileged`）

本目录维护面向纯静态前端 SPA 运行态的**基础运行镜像**定义与自验收脚本，基于 `nginx/nginx-unprivileged:1.30-alpine` 构建，支持 `linux/amd64` 与 `linux/arm64` 双架构。

## 核心基线

- **非特权运行与端口约定**：默认以非 root UID/GID `101:101` 运行，监听非特权端口 `8080`。
- **时区与运行时可写目录**：预安装 `tzdata` 并固化默认 `TZ=Asia/Shanghai`（支持运行时覆盖）；预创建 `/tmp/app-runtime` 与 `/tmp/nginx/{client_temp,proxy_temp,fastcgi_temp,uwsgi_temp,scgi_temp}`（归属 `101:101`），与只读根文件系统及 `/tmp` `tmpfs` 挂载配合使用。
- **权限面收敛**：全盘剥离 `SUID`/`SGID` 特权位，并补充完整的 OCI 标准元数据标签。

## 构建参数

| 构建参数（`--build-arg`） | 默认值 | 说明 |
| :--- | :--- | :--- |
| `BASE_IMAGE` | `nginx/nginx-unprivileged:1.30-alpine` | 上游非特权 Nginx 基础镜像（可切换私有代理前缀） |
| `APK_MIRROR` | `""`（官方源） | Alpine APK 镜像源域名；国内构建可设为 `mirrors.aliyun.com` |
| `TZ` | `Asia/Shanghai` | 默认系统时区，运行时可通过 `-e TZ=...` 覆盖 |
| `IMAGE_VERSION` | `1.30-alpine` | 写入 OCI `org.opencontainers.image.version` 标签 |

## 构建与基线验收

```bash
cd base-images/nginx-unprivileged
chmod +x build.sh

# 1. 使用官方源构建本地镜像并自动执行基线与只读启动验收
./build.sh --repo ghcr.io/atengk/nginx-unprivileged --tag 1.30-alpine

# 2. 国内源构建并执行 Trivy 漏洞扫描
./build.sh \
  --repo ghcr.io/atengk/nginx-unprivileged \
  --tag 1.30-alpine \
  --apk-mirror mirrors.aliyun.com \
  --scan

# 3. 仅对本地已构建镜像重跑验收断言
./build.sh --repo ghcr.io/atengk/nginx-unprivileged --tag 1.30-alpine --verify-only

# 4. 多架构构建（amd64 + arm64）并推送镜像仓库
./build.sh --repo ghcr.io/atengk/nginx-unprivileged --tag 1.30-alpine --push
```

> [!TIP]
> 国内网络环境如需直接拉取已发版底座而跳过本地编译，可使用同步至阿里云 ACR 的国内镜像源：`docker pull registry.cn-chengdu.aliyuncs.com/atengk/nginx-unprivileged:1.30-alpine`。
