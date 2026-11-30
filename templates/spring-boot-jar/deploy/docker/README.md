# Spring Boot 3 Docker 部署载体

本目录提供 Spring Boot 3 可执行 Jar 在 Docker **部署载体**下的三级**独立等级副本**：`quickstart`、`production`、`hardened`。全三级均统一继承自建 [`openjdk21-jre`](../../../../base-images/openjdk21-jre/README.md) **基础运行镜像**，同时每个等级目录下并存两套构建定义以覆盖不同交付链路：

- `Dockerfile`（默认，**源码构建**）：在容器构建阶段内执行 `mvn package`，适合本地零前置环境或通用 CI 一键构建。
- `Dockerfile.artifact` + `Dockerfile.artifact.dockerignore`（**产物构建**）：直接接收外部预先构建好的可执行 Jar（如 CI 前置编译产出或 Gradle 产物），`production`/`hardened` 在同一 JRE 底座内完成 `jarmode=tools` 分层解包与权限收敛，全程零 Maven 依赖、构建速度极快。

> [!NOTE]
> **首次使用、国内网络或离线/私有环境提示**：若本地与私有镜像库尚无基础运行镜像，请先在仓库根目录执行 `bash base-images/openjdk21-jre/build.sh` 预构建本地 `ghcr.io/atengk/openjdk21-jre:21-bookworm`；国内网络也可直接通过 `--build-arg BASE_JRE_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/openjdk21-jre:21-bookworm` 切换阿里云 ACR 公开底座。
>
> **一键提取最小模板包**：如需将指定等级与构建形态的完整依赖（含 `.dockerignore` 与 `entrypoint.sh`）无遗漏导出至独立目录，请在仓库根目录执行 `bash scripts/export-template.sh --export spring-boot-jar/docker/<tier>/<source|artifact> --out <目标目录>`。

## 目录结构

```text
templates/spring-boot-jar/deploy/docker/
├── README.md                              # 三级对比、双形态构建验证与迁移清单
├── quickstart/                            # 快速级独立副本（自建 JRE 底座 + 非 root 10001 + 单端口 8080）
│   ├── Dockerfile                         # 源码构建
│   ├── Dockerfile.artifact                # 产物构建（直接接收外部 Jar）
│   ├── Dockerfile.artifact.dockerignore   # 产物构建专属上下文忽略规则
│   ├── .dockerignore
│   └── .env.example
├── production/                            # 生产级独立副本（自建 JRE 底座 + 分层解包 + entrypoint.sh）
│   ├── Dockerfile
│   ├── Dockerfile.artifact
│   ├── Dockerfile.artifact.dockerignore
│   ├── entrypoint.sh
│   ├── .dockerignore
│   └── .env.example
└── hardened/                              # 企业加固级独立副本（自建 JRE 底座 + 只读应用层 + 禁用 JDWP）
    ├── Dockerfile
    ├── Dockerfile.artifact
    ├── Dockerfile.artifact.dockerignore
    ├── entrypoint.sh
    ├── .dockerignore
    └── .env.example
```

## 三级交付等级对比

| 能力维度 | `quickstart`（快速级） | `production`（生产级） | `hardened`（企业加固级） |
| :--- | :--- | :--- | :--- |
| **适用场景** | 本地快速体验、功能原型验证 | 线上常规流量标准交付基线 | 严格安全合规、只读根文件系统与最小攻击面场景 |
| **源码构建阶段** | `maven:3.9.9-eclipse-temurin-21-noble`（`--platform=$BUILDPLATFORM` 原生编译） | 叠加 `dependency:go-offline`、BuildKit `.m2` 缓存及 `jarmode=tools` 分层解包 | 叠加缓存、分层解包与构建期权限收敛（目录 `0555` / 文件 `0444`） |
| **产物构建阶段** | 单阶段直接 `COPY` 预构建 Jar（零额外工具） | 单底座双阶段：在 JRE 底座内 `jarmode=tools` 分层解包后拷贝 | 单底座双阶段：JRE 底座分层解包并收敛 `0555`/`0444` 只读权限 |
| **基础运行镜像** | 继承自建 [`openjdk21-jre`](../../../../base-images/openjdk21-jre/README.md)（`21-bookworm`） | 继承自建 [`openjdk21-jre`](../../../../base-images/openjdk21-jre/README.md)（`21-bookworm`） | 继承自建 [`openjdk21-jre`](../../../../base-images/openjdk21-jre/README.md)（`21-bookworm`） |
| **运行用户权限** | 通用低权用户 `10001:10001`（Jar 为 `root:root` `0444`） | 专用通用低权用户 `10001:10001`（`appuser:appgroup`） | 专用通用低权用户 `10001:10001`，代码层与入口脚本 `root:root` 全只读 |
| **入口与 JVM 治理** | `tini` 直接托管 `java -jar /opt/app/app.jar` | `/usr/bin/tini` + `entrypoint.sh`（4 层 JVM 参数、只读降级、GC/OOM 日志、可选 JDWP、参数脱敏） | `/usr/bin/tini` + 加固 `entrypoint.sh`（彻底禁用 JDWP 远程调试、参数脱敏、支持 `SIGQUIT` 抓栈） |
| **端口与管理隔离** | 单端口 `8080` 同时提供业务与 Actuator | 业务 `8080` 与管理端口 `8081` 拆分隔离 | 业务 `8080` 与管理端口 `8081` 拆分隔离 |
| **容器健康检查** | `curl` 探测 `8080/actuator/health` | `curl` 探测 `8081/actuator/health/readiness` | `curl` 探测 `8081/actuator/health/readiness` |
| **只读根文件系统** | 未针对性配置 | 支持配合 `/opt/app/{tmp,logs,data}` 挂载启用 | 原生兼容 `--read-only` + `--tmpfs /opt/app/tmp` + `--cap-drop=ALL`（无写权限时 GC/OOM 日志自动降级） |
| **信号与优雅停机** | `tini` 转发 `SIGTERM` 至子进程 `java` | `tini` 托管 `exec java` 作为直系子进程接收 `SIGTERM` 与 `SIGQUIT` | `tini` 托管 `exec java` 作为直系子进程接收 `SIGTERM` 与 `SIGQUIT` |

## 加速源、基础运行镜像与产物路径参数

**源码构建**与**产物构建**的上层构建上下文统一指向 `templates/spring-boot-jar/`（分别由根 [`.dockerignore`](../../.dockerignore) 与同级 `Dockerfile.artifact.dockerignore` 隔离无关文件与源码）：

| 构建参数 (`--build-arg`) | 默认值 | 适用形态与用途说明 |
| :--- | :--- | :--- |
| `BASE_IMAGE_REGISTRY` | `docker.io` | 仅**源码构建**使用，替换 Docker Hub 上游 Maven 构建镜像前缀 |
| `BASE_JRE_IMAGE` | `ghcr.io/atengk/openjdk21-jre:21-bookworm` | **全三级**共同使用，指定自建**基础运行镜像**坐标或私有仓库镜像 |
| `MAVEN_MIRROR_URL` | `""`（官方中央仓库） | 仅**源码构建**使用，可选注入国内 Maven 镜像加速地址 |
| `APP_VERSION` | `0.1.0-SNAPSHOT` | 仅**源码构建**使用，注入应用构建期版本号（**产物构建**由预编译 Jar 自带版本） |
| `JAR_PATH` | `app/target/app.jar` | 仅**产物构建**（`Dockerfile.artifact`）使用，指定待装配可执行 Jar 的相对路径（如 `build/libs/app.jar`） |

全三级均继承自 [`openjdk21-jre`](../../../../base-images/openjdk21-jre/README.md)，默认固化 `TZ=Asia/Shanghai`、`zh_CN.UTF-8` 与中文字体，支持通过 `-e TZ=UTC` 运行时覆盖。

## 构建与黑盒验证

以下命令均在**仓库根目录**下执行：

### 1. 方式 A：源码构建（默认 `Dockerfile`，零宿主机构建工具要求）

```bash
# 若尚未推送或需使用本地基础运行镜像，可先执行一次：
# bash base-images/openjdk21-jre/build.sh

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

### 2. 方式 B：产物构建（先出 Jar 再基于基础运行镜像毫秒级/秒级装配 `Dockerfile.artifact`）

```bash
# 1. 在外部或 CI 上游步骤预先打包可执行 Jar
mvn -B -ntp -f templates/spring-boot-jar/app/pom.xml -DskipTests package -Dapp.version=v0.1.0

# 2. 基于自建基础运行镜像快速装配三级镜像（自动应用 Dockerfile.artifact.dockerignore，不上传 src/）
DOCKER_BUILDKIT=1 docker build \
  -f templates/spring-boot-jar/deploy/docker/quickstart/Dockerfile.artifact \
  --build-arg JAR_PATH=app/target/app.jar \
  -t ghcr.io/atengk/spring-boot-jar:quickstart \
  templates/spring-boot-jar

DOCKER_BUILDKIT=1 docker build \
  -f templates/spring-boot-jar/deploy/docker/production/Dockerfile.artifact \
  --build-arg JAR_PATH=app/target/app.jar \
  -t ghcr.io/atengk/spring-boot-jar:production \
  templates/spring-boot-jar

DOCKER_BUILDKIT=1 docker build \
  -f templates/spring-boot-jar/deploy/docker/hardened/Dockerfile.artifact \
  --build-arg JAR_PATH=app/target/app.jar \
  -t ghcr.io/atengk/spring-boot-jar:hardened \
  templates/spring-boot-jar
```

如需在国内网络环境下启用加速源或切换阿里云 ACR 国内底座，可附加构建参数（例如）：

```bash
docker build \
  -f templates/spring-boot-jar/deploy/docker/production/Dockerfile \
  --build-arg BASE_IMAGE_REGISTRY=docker.m.daocloud.io \
  --build-arg BASE_JRE_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/openjdk21-jre:21-bookworm \
  --build-arg MAVEN_MIRROR_URL=https://maven.aliyun.com/repository/public \
  --build-arg APP_VERSION=v0.1.0 \
  -t spring-boot-jar:production \
  templates/spring-boot-jar
```

如无需本地构建，亦可直接拉取同步至阿里云 ACR 的参考镜像：`docker pull registry.cn-chengdu.aliyuncs.com/atengk/spring-boot-jar:production`。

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
# Dockerfile 最佳实践检查（覆盖源码构建与产物构建全部 6 份）
hadolint \
  templates/spring-boot-jar/deploy/docker/quickstart/Dockerfile \
  templates/spring-boot-jar/deploy/docker/production/Dockerfile \
  templates/spring-boot-jar/deploy/docker/hardened/Dockerfile \
  templates/spring-boot-jar/deploy/docker/quickstart/Dockerfile.artifact \
  templates/spring-boot-jar/deploy/docker/production/Dockerfile.artifact \
  templates/spring-boot-jar/deploy/docker/hardened/Dockerfile.artifact

# 容器漏洞扫描（存在已修复版本的高危与严重漏洞报告，CRITICAL 级阻断）
trivy image --ignore-unfixed --severity CRITICAL --exit-code 1 ghcr.io/atengk/spring-boot-jar:hardened
trivy image --severity HIGH,CRITICAL ghcr.io/atengk/spring-boot-jar:hardened
```

## 迁移到自有项目改造清单

将任意一个**交付等级**目录（例如 `production/` 或 `hardened/`）内的全部文件复制到自有 Spring Boot 3 Maven 项目根目录后，按以下清单逐项核对改造：

1. **按需选择源码构建或产物构建**：若流水线已在外部预先完成 `mvn package` 或 Gradle `./gradlew bootJar` 编译，可直接选用 `Dockerfile.artifact` 与 `Dockerfile.artifact.dockerignore`（Gradle 工程请配置 `bootJar { archiveFileName = 'app.jar' }` 或传入 `--build-arg JAR_PATH=build/libs/app.jar`）；若需 Maven 容器内**源码构建**，直接沿用 `Dockerfile`。
2. **调整 `Dockerfile*` 中的构建上下文路径前缀（或直接使用 `--layout project` 导出）**：本仓库中构建文件默认从 `templates/spring-boot-jar/` 上下文读取 `app/` 与 `deploy/docker/<tier>/`；推荐直接执行 `bash scripts/export-template.sh --export spring-boot-jar/docker/<tier>/artifact --layout project --out <目标目录>` 自动收敛路径并生成 `DEPLOY-README.md`，或手动将 `app/pom.xml`、`app/src`、`app/target/app.jar` 与 `deploy/docker/<tier>/entrypoint.sh` 调整为 `pom.xml`、`src`、`target/app.jar` 与 `entrypoint.sh`，并删除 `.dockerignore` 中的 `deploy/*` 规则。
3. **对齐构建产物文件名与 Spring Boot 版本**：若自有项目 `pom.xml` 未配置 `<finalName>app</finalName>`，可将 `Dockerfile` / `JAR_PATH` 调整为具体文件名；`java -Djarmode=tools ... extract --layers` 要求 Spring Boot `3.3+`，若为 `3.0`–`3.2` 请改用 `jarmode=layertools`。
4. **锁定基础运行镜像坐标**：将 `BASE_JRE_IMAGE` 替换为企业私有镜像仓库内的不可变标签或 Digest，避免长期浮动拉取。
5. **保持管理端口与优雅停机配置**：确保自有项目 `application.yml` 已启用 `server.shutdown=graceful`、开启 `management.endpoint.health.probes.enabled=true`，且未写死 `management.server.port`，以便通过环境变量 `MANAGEMENT_SERVER_PORT=8081` 拆分管理端口。
6. **规划读写分离挂载与外部配置**：`hardened` 启用 `--read-only` 时，请为 `/opt/app/tmp` 挂载 `tmpfs` 或临时卷，如需持久保留 GC 日志、OOM HeapDump 或本地数据，将可写卷挂载至 `/opt/app/logs` 与 `/opt/app/data`（属主 `10001:10001`）；如需外置覆盖 Spring 配置，可只读挂载 `-v ./config:/opt/app/config:ro` 并设置 `-e SPRING_PROFILES_ACTIVE=prod`（Spring Boot 自动识别工作目录 `/opt/app/config/` 下的配置文件）；外部数据库、缓存与凭据通过 `.env` 或编排系统环境变量注入，切勿硬编码进镜像。

## 进阶场景指南

- GitHub Actions / GitLab CI 消费端自动化构建接入示例：[GitHub Actions 接入指南](../../../../docs/guides/ci-cd-github-actions.md)、[GitLab CI 接入指南](../../../../docs/guides/ci-cd-gitlab-ci.md)
- 无外网内网机器双架构镜像导出与导入流程：[内网离线镜像导出导入指南](../../../../docs/guides/airgapped-offline-images.md)
