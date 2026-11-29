# Spring Boot 3 Docker 部署载体

本目录提供 Spring Boot 3 可执行 Jar 在 Docker **部署载体**下的三级**独立等级副本**：`quickstart`、`production`、`hardened`。各等级均直接复用 [唯一参考应用](../../app/) 源码进行构建，严格坚持**单应用交付**边界，同时保证单等级目录可直接完整拷贝至自有项目使用。

## 目录结构

```text
templates/spring-boot-jar/deploy/docker/
├── README.md                  # 三级对比、构建验证指令与迁移清单
├── quickstart/                # 快速级独立副本（直连官方镜像，零前置依赖）
│   ├── Dockerfile
│   ├── .dockerignore
│   └── .env.example
├── production/                # 生产级独立副本（自建加固 JRE 底座 + entrypoint.sh）
│   ├── Dockerfile
│   ├── entrypoint.sh
│   ├── .dockerignore
│   └── .env.example
└── hardened/                  # 企业加固级独立副本（自建加固 JRE + 只读应用层 + 禁用 JDWP）
    ├── Dockerfile
    ├── entrypoint.sh
    ├── .dockerignore
    └── .env.example
```

## 三级交付等级对比

| 能力维度 | `quickstart`（快速级） | `production`（生产级） | `hardened`（企业加固级） |
| :--- | :--- | :--- | :--- |
| **适用场景** | 本地快速体验、功能原型验证 | 线上常规流量标准交付基线 | 严格安全合规、只读根文件系统与最小攻击面场景 |
| **构建阶段** | `maven:3.9.9-eclipse-temurin-21-noble`（`--platform=$BUILDPLATFORM` 原生编译） | 叠加 `dependency:go-offline`、BuildKit `.m2` 缓存及 `jarmode=tools` 分层解包 | 叠加缓存、分层解包与构建期权限收敛（目录 `0555` / 文件 `0444`） |
| **基础运行镜像** | 直连官方 `eclipse-temurin:21-jre-noble` | 继承自建 [`openjdk21-jre`](../../../../base-images/openjdk21-jre/README.md)（`21-bookworm`） | 继承自建 [`openjdk21-jre`](../../../../base-images/openjdk21-jre/README.md)（`21-bookworm`） |
| **运行用户权限** | 镜像默认用户 | 专用通用低权用户 `10001:10001`（`appuser:appgroup`） | 专用通用低权用户 `10001:10001`，代码层与入口脚本 `root:root` 全只读 |
| **入口与 JVM 治理** | 原生 `java -jar` 单命令启动 | `/usr/bin/tini` + `entrypoint.sh`（4 层 JVM 参数、只读降级、GC/OOM 日志、可选 JDWP、参数脱敏） | `/usr/bin/tini` + 加固 `entrypoint.sh`（彻底禁用 JDWP 远程调试、参数脱敏、支持 `SIGQUIT` 抓栈） |
| **端口与管理隔离** | 单端口 `8080` 同时提供业务与 Actuator | 业务 `8080` 与管理端口 `8081` 拆分隔离 | 业务 `8080` 与管理端口 `8081` 拆分隔离 |
| **容器健康检查** | `curl` 探测 `8080/actuator/health` | `curl` 探测 `8081/actuator/health/readiness` | `curl` 探测 `8081/actuator/health/readiness` |
| **只读根文件系统** | 未针对性配置 | 支持配合 `/opt/app/{tmp,logs,data}` 挂载启用 | 原生兼容 `--read-only` + `--tmpfs /opt/app/tmp` + `--cap-drop=ALL`（无写权限时 GC/OOM 日志自动降级） |
| **信号与优雅停机** | `ENTRYPOINT ["java", ...]` 原生接收 `SIGTERM` | `tini` 托管 `exec java` 作为直系子进程接收 `SIGTERM` 与 `SIGQUIT` | `tini` 托管 `exec java` 作为直系子进程接收 `SIGTERM` 与 `SIGQUIT` |

## 加速源、基础运行镜像与时区参数

三套 `Dockerfile` 的构建上下文统一指向 `templates/spring-boot-jar/`（由同目录 [`.dockerignore`](../../.dockerignore) 控制上下文体积），默认走官方上游源，同时支持以下构建参数按需覆盖：

| 构建参数 (`--build-arg`) | 默认值 | 用途说明 |
| :--- | :--- | :--- |
| `BASE_IMAGE_REGISTRY` | `docker.io` | 替换 Docker Hub 上游构建镜像（`maven`、`eclipse-temurin`）仓库前缀 |
| `BASE_JRE_IMAGE` | `ghcr.io/atengk/openjdk21-jre:21-bookworm` | 仅 `production` 与 `hardened` 使用，指定自建**基础运行镜像**坐标或私有仓库镜像 |
| `MAVEN_MIRROR_URL` | `""`（官方中央仓库） | 可选注入国内 Maven 镜像加速地址（如 `https://maven.aliyun.com/repository/public`） |
| `APP_VERSION` | `0.1.0-SNAPSHOT` | 注入至应用构建产物的版本号，在 `/api/info` 中可观测 |

`production` 与 `hardened` 继承自 [`openjdk21-jre`](../../../../base-images/openjdk21-jre/README.md)，默认固化 `TZ=Asia/Shanghai`、`zh_CN.UTF-8` 与中文字体，并支持通过 `-e TZ=UTC` 动态覆盖时区。

## 构建与黑盒验证

以下命令均在**仓库根目录**下执行，构建上下文统一指向 `templates/spring-boot-jar`：

### 1. 构建三级镜像

```bash
# 若尚未推送或需使用本地刚构建的基础运行镜像，可先执行一次：
# bash base-images/openjdk21-jre/build.sh --repo ghcr.io/atengk/openjdk21-jre --tag 21-bookworm

# 快速级（quickstart）
docker build \
  -f templates/spring-boot-jar/deploy/docker/quickstart/Dockerfile \
  --build-arg APP_VERSION=v0.1.0 \
  -t ghcr.io/atengk/spring-boot-jar:quickstart \
  templates/spring-boot-jar

# 生产级（production）
docker build \
  -f templates/spring-boot-jar/deploy/docker/production/Dockerfile \
  --build-arg APP_VERSION=v0.1.0 \
  -t ghcr.io/atengk/spring-boot-jar:production \
  templates/spring-boot-jar

# 企业加固级（hardened）
docker build \
  -f templates/spring-boot-jar/deploy/docker/hardened/Dockerfile \
  --build-arg APP_VERSION=v0.1.0 \
  -t ghcr.io/atengk/spring-boot-jar:hardened \
  templates/spring-boot-jar
```

如需在国内网络环境下启用加速源，可附加构建参数（例如）：

```bash
docker build \
  -f templates/spring-boot-jar/deploy/docker/production/Dockerfile \
  --build-arg BASE_IMAGE_REGISTRY=docker.m.daocloud.io \
  --build-arg MAVEN_MIRROR_URL=https://maven.aliyun.com/repository/public \
  --build-arg APP_VERSION=v0.1.0 \
  -t spring-boot-jar:production \
  templates/spring-boot-jar
```

### 2. 启动运行与黑盒验证

```bash
# 验证 quickstart（单端口 8080）
docker run -d --name sb-quickstart -p 8080:8080 \
  --env-file templates/spring-boot-jar/deploy/docker/quickstart/.env.example \
  ghcr.io/atengk/spring-boot-jar:quickstart
curl -fsS http://127.0.0.1:8080/api/info
curl -fsS http://127.0.0.1:8080/actuator/health
docker rm -f sb-quickstart

# 验证 production（独立管理端口 8081、非 root 10001、4 层参数入口脚本）
docker run -d --name sb-production -p 8080:8080 -p 127.0.0.1:8081:8081 \
  --memory=512m \
  --env-file templates/spring-boot-jar/deploy/docker/production/.env.example \
  ghcr.io/atengk/spring-boot-jar:production
curl -fsS http://127.0.0.1:8080/api/info
curl -fsS http://127.0.0.1:8081/actuator/health/readiness
curl -fsS http://127.0.0.1:8081/actuator/prometheus | head -n 5
docker inspect --format '{{.State.Health.Status}} uid={{.Config.User}}' sb-production
docker stop -t 25 sb-production && docker rm sb-production

# 验证 hardened（只读根文件系统 + tmpfs 挂载 + 移除全部 Capabilities + 禁止提权 + 屏蔽 JDWP）
docker run -d --name sb-hardened -p 8080:8080 -p 127.0.0.1:8081:8081 \
  --memory=512m \
  --read-only \
  --tmpfs /tmp:rw,noexec,nosuid,size=32m \
  --tmpfs /opt/app/tmp:rw,noexec,nosuid,size=64m,uid=10001,gid=10001,mode=0750 \
  --cap-drop=ALL \
  --security-opt=no-new-privileges:true \
  --env-file templates/spring-boot-jar/deploy/docker/hardened/.env.example \
  ghcr.io/atengk/spring-boot-jar:hardened
curl -fsS http://127.0.0.1:8080/api/info
curl -fsS http://127.0.0.1:8081/actuator/health/readiness
curl -fsS http://127.0.0.1:8081/actuator/prometheus | head -n 5
docker inspect --format '{{.State.Health.Status}} uid={{.Config.User}}' sb-hardened
docker stop -t 25 sb-hardened && docker rm sb-hardened
```

### 3. 静态检查与镜像安全扫描

```bash
# Dockerfile 最佳实践检查
hadolint templates/spring-boot-jar/deploy/docker/quickstart/Dockerfile
hadolint templates/spring-boot-jar/deploy/docker/production/Dockerfile
hadolint templates/spring-boot-jar/deploy/docker/hardened/Dockerfile

# 容器漏洞扫描（存在已修复版本的高危与严重漏洞报告，CRITICAL 级阻断）
trivy image --ignore-unfixed --severity CRITICAL --exit-code 1 ghcr.io/atengk/spring-boot-jar:hardened
trivy image --severity HIGH,CRITICAL ghcr.io/atengk/spring-boot-jar:hardened
```

## 迁移到自有项目改造清单

将任意一个**交付等级**目录（例如 `production/` 或 `hardened/`）内的全部文件复制到自有 Spring Boot 3 Maven 项目根目录后，按以下清单逐项核对改造：

1. **调整 `Dockerfile` 中的构建上下文路径前缀**：本仓库中 `Dockerfile` 默认从 `templates/spring-boot-jar/` 上下文读取 `app/` 与 `deploy/docker/<tier>/`；迁移至自有独立项目根目录后，请将 `COPY app/pom.xml`、`COPY app/src` 与 `COPY deploy/docker/<tier>/entrypoint.sh` 调整为 `COPY pom.xml`、`COPY src` 与 `COPY entrypoint.sh`，并删除 `.dockerignore` 中的 `deploy/*` 规则。
2. **预编译 Jar 精简构造（可选）**：若外部 CI 流水线已预先执行 `mvn package` 生成 `target/app.jar`，可移除 `builder` 阶段的 Maven 编译命令，仅保留 `FROM ${BASE_JRE_IMAGE} AS extractor` 解包分层并拷贝至最终运行阶段。
3. **对齐构建产物文件名与 Spring Boot 版本**：若自有项目 `pom.xml` 未配置 `<finalName>app</finalName>`，可将 `Dockerfile` 中的 `/build/target/app.jar` 调整为 `/build/target/*.jar`（排除 `*-plain.jar`）；`java -Djarmode=tools ... extract --layers` 要求 Spring Boot `3.3+`，若为 `3.0`–`3.2` 请改用 `jarmode=layertools`。
4. **锁定基础运行镜像坐标**：将 `BASE_JRE_IMAGE` 替换为企业私有镜像仓库内的不可变标签或 Digest，避免长期浮动拉取。
5. **保持管理端口与优雅停机配置**：确保自有项目 `application.yml` 已启用 `server.shutdown=graceful`、开启 `management.endpoint.health.probes.enabled=true`，且未写死 `management.server.port`，以便通过环境变量 `MANAGEMENT_SERVER_PORT=8081` 拆分管理端口。
6. **规划读写分离挂载与外部依赖**：`hardened` 启用 `--read-only` 时，请为 `/opt/app/tmp` 挂载 `tmpfs` 或临时卷，如需持久保留 GC 日志、OOM HeapDump 或本地数据，将可写卷挂载至 `/opt/app/logs` 与 `/opt/app/data`（属主 `10001:10001`）；外部数据库、缓存与凭据通过 `.env` 或编排系统环境变量注入，切勿硬编码进镜像。
