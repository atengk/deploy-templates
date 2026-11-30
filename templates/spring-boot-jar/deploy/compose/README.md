# Spring Boot 3 Docker Compose 部署载体说明

本目录提供 **JDK 21 + Maven + Spring Boot 3** **技术栈**在 Docker Compose **部署载体**下的三级**独立等级副本**（`quickstart`、`production`、`hardened`）。各等级目录相互独立、互不继承，均严格遵循**单应用交付**边界（不捆绑数据库、缓存或消息队列等有状态中间件），并同时声明本地构建入口（复用同等级 [`../docker/`](../docker/README.md) 中的 `Dockerfile` 与技术栈根目录构建上下文）与 GHCR 容器镜像坐标。

> [!TIP]
> 因 `compose.yaml` 跨目录复用了同等级 `../docker/<tier>/` 构建定义，如需一次性带走完整**最小模板包**，请在仓库根目录执行 `bash scripts/export-template.sh --export spring-boot-jar/compose/<tier>/<source|artifact> --out <目标目录>`。

## 目录拓扑

```text
deploy/compose/
├── README.md                     # 本说明文档
├── quickstart/                   # 快速级：极简单端口 8080 启动配置
│   ├── .env.example
│   └── compose.yaml
├── production/                   # 生产级：自建加固 JRE、非 root（10001）、entrypoint.sh、8081 管理端口隔离与资源限额
│   ├── .env.example
│   └── compose.yaml
└── hardened/                     # 企业加固级：只读根文件系统、读写分离卷、全量移除 Capabilities 与禁用远程调试
    ├── .env.example
    └── compose.yaml
```

## 三级加固差异对比

| 能力维度 | [`quickstart`](./quickstart/compose.yaml)（快速级） | [`production`](./production/compose.yaml)（生产级） | [`hardened`](./hardened/compose.yaml)（企业加固级） |
| :--- | :--- | :--- | :--- |
| **镜像坐标与构建复用** | `ghcr.io/atengk/spring-boot-jar:quickstart`<br>上下文 `../../..`，支持 `DOCKERFILE` 切换 `Dockerfile` / `Dockerfile.artifact` | `ghcr.io/atengk/spring-boot-jar:production`<br>上下文 `../../..`，支持 `DOCKERFILE` 切换 `Dockerfile` / `Dockerfile.artifact` | `ghcr.io/atengk/spring-boot-jar:hardened`<br>上下文 `../../..`，支持 `DOCKERFILE` 切换 `Dockerfile` / `Dockerfile.artifact` |
| **基础运行镜像** | `ghcr.io/atengk/openjdk21-jre:21-bookworm`（可通过 `BASE_JRE_IMAGE` 覆盖） | `ghcr.io/atengk/openjdk21-jre:21-bookworm`（可通过 `BASE_JRE_IMAGE` 覆盖） | `ghcr.io/atengk/openjdk21-jre:21-bookworm`（可通过 `BASE_JRE_IMAGE` 覆盖） |
| **运行用户权限** | 通用低权用户 `10001:10001` | 显式声明 `user: "10001:10001"`（通用低权限用户） | 显式声明 `user: "10001:10001"`（通用低权限用户 + 全只读应用层） |
| **端口映射与管理隔离** | 单端口映射 `${APP_PORT:-8080}:${SERVER_PORT:-8080}`，业务与 Actuator 共用 `8080` | 仅对外映射业务端口 `8080`，管理端口 `8081` 隔离在容器内部不暴露至宿主机公网 | 仅对外映射业务端口 `8080`，管理端口 `8081` 隔离在容器内部不暴露至宿主机公网 |
| **入口与容器健康检查** | `tini` 启动 `java -jar`，`curl` 探测 `8080/actuator/health` | `tini` + `entrypoint.sh`（支持 `DEBUG_ENABLED`），`curl` 探测 `8081/actuator/health/readiness` | `tini` + 加固 `entrypoint.sh`（强制禁用 JDWP），`curl` 探测 `8081/actuator/health/readiness` |
| **重启与优雅停机** | 不配置自动重启与额外停机宽限 | `restart: unless-stopped`、`stop_grace_period: 30s`（覆盖应用 20 秒优雅关闭期） | `restart: unless-stopped`、`stop_grace_period: 30s`（覆盖应用 20 秒优雅关闭期） |
| **资源限额与日志滚动** | 不限制资源与日志体积 | `mem_limit: 512m`、`cpus: 1.0`、`pids_limit: 256`；`json-file` 日志 `10m × 5` | `mem_limit: 512m`、`cpus: 1.0`、`pids_limit: 256`；`json-file` 日志 `10m × 5` |
| **只读与读写分离挂载** | 默认可写根文件系统 | 延续非 root 与 `/opt/app/tmp/tomcat` 临时目录约定 | `read_only: true`、`/tmp` 与 `/opt/app/tmp` `tmpfs`、`/opt/app/{logs,data}` 具名卷（附宿主机绑定注释）、`cap_drop: ALL`、`no-new-privileges:true` |

## 本地构建与拉取 GHCR 命令

进入目标交付等级目录（`quickstart`、`production` 或 `hardened`）后，既可直接复用同等级 `Dockerfile`（**源码构建**）或切换 `DOCKERFILE=Dockerfile.artifact`（**产物构建**）启动，也可直接拉取 GHCR 已发布镜像运行；若本地尚无自建基础镜像，请先在仓库根目录执行 `bash base-images/openjdk21-jre/build.sh`。

### 1. 配置语法校验与本地构建启动（含源码构建与产物构建切换）

```bash
cd templates/spring-boot-jar/deploy/compose/production

# 校验 Compose 编排语法与环境变量插值结果
docker compose --env-file .env.example config

# 默认源码构建并后台启动（含等待健康检查变绿）
docker compose --env-file .env.example up -d --build --wait

# 产物构建一键切换（前置已在 app/target/app.jar 打包好 Jar，秒级装配）
DOCKERFILE=Dockerfile.artifact docker compose --env-file .env.example up -d --build --wait
# 若 Jar 位于其他路径（如 target/my.jar）：
# DOCKERFILE=Dockerfile.artifact JAR_PATH=target/my.jar docker compose --env-file .env.example up -d --build --wait

# 国内网络环境下通过参数切换构建代理、阿里云 ACR 基础底座与 Maven 镜像加速源
BASE_IMAGE_REGISTRY=docker.m.daocloud.io \
BASE_JRE_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/openjdk21-jre:21-bookworm \
MAVEN_MIRROR_URL=https://maven.aliyun.com/repository/public \
APP_VERSION=v0.1.0 \
  docker compose --env-file .env.example up -d --build --wait
```

### 2. 直接拉取 GHCR 或阿里云 ACR 镜像启动与停止

```bash
cd templates/spring-boot-jar/deploy/compose/production

# 拉取对应交付等级已发布镜像（不触发本地构建；国内可指定 APP_IMAGE 切换阿里云 ACR）
docker compose pull
docker compose --env-file .env.example up -d --no-build --wait

# 国内网络免改 compose.yaml 直接拉取阿里云 ACR 镜像源启动示例
APP_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/spring-boot-jar:production \
  docker compose --env-file .env.example pull
APP_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/spring-boot-jar:production \
  docker compose --env-file .env.example up -d --no-build --wait

# 触发 SIGTERM 优雅停机（最长等待 stop_grace_period: 30s）并清理容器
docker compose down
```

### 3. 三级快速启停参考

```bash
# 快速级（单端口 8080；可通过 APP_PORT 避免宿主机端口冲突）
cd templates/spring-boot-jar/deploy/compose/quickstart
APP_PORT=18080 docker compose --env-file .env.example up -d --build --wait
curl -fsS http://127.0.0.1:18080/api/info
curl -fsS http://127.0.0.1:18080/actuator/health
docker compose down

# 企业加固级（read_only + cap_drop: ALL + 读写分离卷 + 禁用 JDWP）
cd ../hardened
docker compose --env-file .env.example up -d --build --wait
docker compose ps
docker compose down -v
```

## 端口隔离与安全加固验证说明

以下验证步骤适用于 `production` 与 `hardened`（以 `hardened` 为例），用于确认业务端口可达、管理端口 `8081` 未暴露至宿主机公网、非 root 与只读根文件系统协同正常，以及容器内置脱敏日志与读写分离挂载工作正常：

```bash
cd templates/spring-boot-jar/deploy/compose/hardened

# 1. 启动服务并等待健康检查就绪
docker compose --env-file .env.example up -d --build --wait

# 2. 验证业务端口 8080 正常响应，且 OTLP 默认关闭（otlpEnabled=false，无连接报错日志）
curl -fsS http://127.0.0.1:8080/
curl -fsS http://127.0.0.1:8080/api/info
docker compose logs --tail=50 app

# 3. 验证端口隔离：业务端口访问 Actuator 返回 404，且宿主机 8081 未对外开放监听
curl -sS -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8080/actuator/health
curl -sS -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8080/actuator/prometheus
# 预期上述两次请求均输出 404；宿主机访问 http://127.0.0.1:8081 将提示连接拒绝

# 4. 验证运行用户 10001、只读根文件系统及只读应用层不可篡改
docker compose ps
CONTAINER_ID="$(docker compose ps -q app)"
docker inspect --format 'status={{.State.Health.Status}} user={{.Config.User}} readOnly={{.HostConfig.ReadonlyRootfs}}' "${CONTAINER_ID}"
docker compose exec app sh -c "id -u && test ! -w /opt/app/app.jar && test -w /opt/app/logs"

# 5. 验证在容器内部探测管理端口 8081 就绪状态
docker compose exec app curl -fsS http://127.0.0.1:8081/actuator/health/readiness

# 6. 验证优雅停机与清理
docker compose stop
docker compose logs --tail=20 app
docker compose down -v
```

> [!NOTE]
> `production` 与 `hardened` 的 `compose.yaml` 默认仅发布 `${APP_PORT:-8080}` 业务端口。如需在受控内网采集 Prometheus 指标，建议将管理服务与 Prometheus 部署于同一隔离 Compose 网络并直接访问服务名 `http://app:8081/actuator/prometheus`，切勿在公网宿主机映射 `8081:8081`。

## 迁移自有项目改造清单

将本模板引入自有 Spring Boot 3 项目时，请按以下清单逐项核对改造：

1. **拷贝目标交付等级目录及构建文件（推荐使用 `--layout project`）**：可执行 `bash scripts/export-template.sh --export spring-boot-jar/compose/<tier>/artifact --layout project --out <目标目录>` 一键导出平整化的最小模板包；若手动拷贝，请将该等级的 `compose.yaml`、`.env.example` 与同等级 [`../docker/`](../docker/README.md) 目录下的 `Dockerfile`（或 `Dockerfile.artifact` / `Dockerfile.artifact.dockerignore`）、`.dockerignore` 与 `entrypoint.sh` 一并拷贝至自有项目，Gradle 外部构建可在 `.env` 中指定 `JAR_PATH=build/libs/app.jar`。
2. **调整 `build.context` 与 `build.dockerfile` 路径**：本仓库中 `compose.yaml` 的 `build.context` 指向 `../../..`（`templates/spring-boot-jar/`），`build.dockerfile` 指向 `deploy/docker/<tier>/${DOCKERFILE:-Dockerfile}`。迁移至自有独立项目根目录后（`--layout project` 已自动转换），请调整为 `context: .` 与 `dockerfile: ${DOCKERFILE:-Dockerfile}`（并同步移除 `Dockerfile*` 中 `app/` 与 `deploy/docker/<tier>/` 前缀）。
3. **对齐 Actuator 与管理端口契约**：确保 `application.yml` 启用了 `management.endpoint.health.probes.enabled=true`、`server.shutdown=graceful` 且未写死 `management.server.port`，`TOMCAT_BASEDIR` 指向 `/opt/app/tmp/tomcat`。
4. **替换私有镜像仓库与锁定不可变标识**：将 `compose.yaml` 中的 `image:` 与 `BASE_JRE_IMAGE` 替换为企业私有镜像仓库地址；在 `hardened` 正式上线前，务必将浮动标签 `:hardened` 替换为不可变版本号标签（如 `:1.0.0-hardened`）或镜像 Digest（`@sha256:...`）。
5. **规划持久化卷、外置配置与多实例反代**：遵循**单应用交付**原则，通过 `.env` 注入 `SPRING_PROFILES_ACTIVE` 与外部数据库/缓存凭据，或按 `compose.yaml` 注释只读挂载 `./config:/opt/app/config:ro`（宿主机文件权限 `0644`）；开启 `OOM_DUMP_ENABLED=true` 时须确认 `/opt/app/data` 容量大于最大堆内存且做好定期清理；若前置 Nginx/Caddy/Traefik 终结 TLS 或启用 `docker compose up -d --scale app=2`，请移除 `compose.yaml` 中固定的宿主机 `ports:` 绑定以避免端口冲突。
6. **按负载调优资源限额与停机宽限**：结合压测结果与 JVM 堆外内存占用调整 `mem_limit`、`cpus`、`pids_limit` 及 `JAVA_OPTS`，并确保 `stop_grace_period` 大于 Spring Boot `spring.lifecycle.timeout-per-shutdown-phase`。

## 进阶场景指南

- 流水线接入示例：[GitHub Actions 接入指南](../../../../docs/guides/ci-cd-github-actions.md)、[GitLab CI 接入指南](../../../../docs/guides/ci-cd-gitlab-ci.md)
- 无外网机器离线导入：[内网离线镜像导出导入指南](../../../../docs/guides/airgapped-offline-images.md)
