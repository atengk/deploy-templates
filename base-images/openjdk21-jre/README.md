# OpenJDK 21 JRE 基础运行镜像（`ghcr.io/atengk/openjdk21-jre`）

本目录维护面向 Spring Boot 3 应用运行态的**基础运行镜像**定义与自验收脚本，基于 `debian:bookworm-slim` 与 `eclipse-temurin:21-jre` 构建，支持 `linux/amd64` 与 `linux/arm64` 双架构。

## 核心基线与目录契约

- **只读运行时与通用低权用户**：JDK 复制至 `/opt/jdk`（`root:root` 只读，禁止运行期篡改），默认以非 root 通用用户 `appuser:appgroup`（UID/GID `10001:10001`，`/usr/sbin/nologin`）运行。
- **读写分离目录布局**：预创建 `/opt/app`、`/opt/app/config`（`root:root` `0755` 只读），以及 `/opt/app/data`、`/opt/app/logs`、`/opt/app/tmp`（`10001:10001` `0750` 可写），天然适配 `--read-only` / `readOnlyRootFilesystem: true`。
- **信号转发与排障工具**：内置 `/usr/bin/tini` 作为通用入口 `ENTRYPOINT ["/usr/bin/tini", "--"]`（默认 `CMD ["java", "-version"]`），便于下游按需直传启动脚本或命令参数，精确转发 `SIGTERM`（优雅停机）与 `SIGQUIT`（线程抓栈）；预装 `curl` 供容器内就绪探针调用。
- **中文区域与字体支持**：默认固化 `TZ=Asia/Shanghai`、`LANG=zh_CN.UTF-8`、`LC_ALL=zh_CN.UTF-8`、`XDG_CACHE_HOME=/tmp/.cache`，内置 `fonts-dejavu-core` 与 `fonts-wqy-microhei` 并刷新 Fontconfig 缓存。
- **权限面收敛**：构建末尾全盘剥离 `SUID`/`SGID` 特权位，不在基础运行镜像中注入 `JAVA_TOOL_OPTIONS`。

## 构建参数

| 构建参数（`--build-arg`） | 默认值 | 说明 |
| :--- | :--- | :--- |
| `BASE_IMAGE` | `debian:bookworm-slim` | 底层操作系统基础镜像（可切换为私有镜像代理前缀） |
| `JRE_IMAGE` | `eclipse-temurin:21-jre` | 上游 Temurin 21 JRE 镜像 |
| `APT_MIRROR` | `deb.debian.org` | Debian APT 软件源域名；国内构建可设为 `mirrors.aliyun.com` |
| `UID` / `GID` | `10001` | 默认运行用户与用户组 ID |
| `TZ` | `Asia/Shanghai` | 默认系统时区，运行时可通过 `-e TZ=...` 覆盖 |
| `IMAGE_VERSION` | `21-bookworm` | 写入 OCI `org.opencontainers.image.version` 标签 |

## 构建与基线验收

```bash
cd base-images/openjdk21-jre
chmod +x build.sh

# 1. 使用官方源构建本地镜像并自动运行 8 项容器基线 + 只读模式验收
./build.sh --repo ghcr.io/atengk/openjdk21-jre --tag 21-bookworm

# 2. 国内加速源构建并运行 Trivy 漏洞扫描
./build.sh \
  --repo ghcr.io/atengk/openjdk21-jre \
  --tag 21-bookworm \
  --apt-mirror mirrors.aliyun.com \
  --scan

# 3. 仅对本地已构建镜像重跑验收断言
./build.sh --repo ghcr.io/atengk/openjdk21-jre --tag 21-bookworm --verify-only

# 4. 多架构构建（amd64 + arm64）并推送镜像仓库
./build.sh --repo ghcr.io/atengk/openjdk21-jre --tag 21-bookworm --push
```

> [!TIP]
> 原生 `docker build` 同样可直接执行：`DOCKER_BUILDKIT=1 docker build --build-arg IMAGE_VERSION=21-bookworm -t ghcr.io/atengk/openjdk21-jre:21-bookworm base-images/openjdk21-jre`。
>
> 国内网络环境如需直接拉取已发版底座而跳过本地编译，可使用同步至阿里云 ACR 的国内镜像源：`docker pull registry.cn-chengdu.aliyuncs.com/atengk/openjdk21-jre:21-bookworm`。
