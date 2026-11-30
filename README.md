# Deploy Templates

`deploy-templates` 是面向多**技术栈**与多**部署载体**的可验证中文参考部署模板库，提供清晰的成熟度分级与开箱可参考的工程交付基线。

## 30 秒按场景选型与快速导出

> [!TIP]
> **给人类开发者/运维人员与 AI Agent 的最快入口**：无需通读全文，先按你当前的目标**部署载体**与约束条件从下表直达目标目录，或使用结构化清单 [`catalog.json`](./catalog.json) 与导出脚本 [`scripts/export-template.sh`](./scripts/export-template.sh)（Agent 协作用法见 [`AGENTS.md`](./AGENTS.md)）一键导出**最小模板包**（附加 `--layout project` 可自动平整目录并收敛 Docker/Compose 相对路径，直接适配独立业务仓库根目录）。

| 你的当前场景与约束 | 推荐模板组合（技术栈 / 载体 / 等级） | 直达入口与一键提取命令 |
| :--- | :--- | :--- |
| **本地 1 分钟快速体验启动** | `quickstart` + Docker Compose | [Spring Boot Compose](./templates/spring-boot-jar/deploy/compose/quickstart/compose.yaml) / [Vue 3 Compose](./templates/vue3-pnpm/deploy/compose/quickstart/compose.yaml)<br>`bash scripts/export-template.sh --export spring-boot-jar/compose/quickstart/source --layout project --out ./out` |
| **CI 已先编出 Jar / `dist/`，免工具链秒级封镜** | `production` / `hardened` + **产物构建**（`Dockerfile.artifact`） | [Spring Boot Docker](./templates/spring-boot-jar/deploy/docker/README.md) / [Vue 3 Docker](./templates/vue3-pnpm/deploy/docker/README.md)<br>`bash scripts/export-template.sh --export spring-boot-jar/docker/hardened/artifact --layout project --out ./out` |
| **传统 Linux 虚机（有 `root` 与 `systemd`，不上容器）** | `systemd` 托管（`production` / `hardened`） | [Spring Boot `systemd`](./templates/spring-boot-jar/deploy/systemd/README.md) / [Vue 3 `systemd`](./templates/vue3-pnpm/deploy/systemd/README.md)<br>`bash scripts/export-template.sh --export spring-boot-jar/systemd/production --layout project --out ./out` |
| **受限 Linux 主机（无 `root` 且无 `systemd`）** | `shell` 脚本托管（单根目录 `app.sh`） | [Spring Boot `shell`](./templates/spring-boot-jar/deploy/shell/README.md)<br>`bash scripts/export-template.sh --export spring-boot-jar/shell/production --layout project --out ./out` |
| **高安全合规 Kubernetes 线上部署** | `kubernetes` + `hardened`（只读 / 网络隔离） | [Spring Boot K8s](./templates/spring-boot-jar/deploy/kubernetes/README.md) / [Vue 3 K8s](./templates/vue3-pnpm/deploy/kubernetes/README.md)<br>`bash scripts/export-template.sh --export spring-boot-jar/kubernetes/hardened --layout project --out ./out` |
| **自有业务仓库接入 CI/CD 流水线** | 消费端外部编译 + `Dockerfile.artifact` 推送与更新 | [`ci-cd-github-actions.md`](./docs/guides/ci-cd-github-actions.md) / [`ci-cd-gitlab-ci.md`](./docs/guides/ci-cd-gitlab-ci.md) |
| **纯静态 Vue 3 托管 OSS/CDN 或二级子路径** | `dist/` 直传对象存储、`base` 前缀与用户态 `nginx -p` | [`static-oss-cdn-and-subpath.md`](./docs/guides/static-oss-cdn-and-subpath.md) |
| **无外网内网机器离线迁移镜像** | 双架构基础镜像与参考镜像 `save/load` 与私有仓导入 | [`airgapped-offline-images.md`](./docs/guides/airgapped-offline-images.md) |
| **国内服务器拉取镜像或构建受限** | 阿里云 ACR 国内镜像源 + 加速构建参数 | 见下方 [阿里云 ACR 国内镜像源](#2-阿里云-acr-国内镜像源国内加速拉取) 与 `APP_IMAGE` / `BASE_*_IMAGE` 覆盖 |
| **自建或复用统一企业基础运行镜像底座** | `openjdk21-jre` / `nginx-unprivileged` | [`base-images/openjdk21-jre`](./base-images/openjdk21-jre/README.md) / [`base-images/nginx-unprivileged`](./base-images/nginx-unprivileged/README.md)<br>`bash scripts/export-template.sh --export openjdk21-jre --layout project --out ./out` |

```bash
# 查看全仓按场景选型列表或过滤检索所有组合
bash scripts/export-template.sh --scenarios
bash scripts/export-template.sh --list --target compose --tier hardened
```

## 核心设计原则

- **自包含可验证**：每个**技术栈**维护唯一一份极简可运行的**参考应用**（详见 [ADR-0001](./docs/adr/0001-self-contained-verifiable-templates.md)），保障全部部署配置均可真实构建、启动并通过健康检查验证，同时保持配置与应用源码解耦。
- **单应用交付**：所有模板严格遵守**单应用交付**边界（详见 [ADR-0002](./docs/adr/0002-app-only-delivery-boundary.md)），仅负责应用自身的构建、运行与治理，不捆绑数据库、缓存或消息队列等有状态中间件容器，外部依赖统一通过环境变量注入。
- **基础运行镜像分层与双构建形态**：在仓库顶层独立维护双栈**基础运行镜像**（[`openjdk21-jre`](./base-images/openjdk21-jre/README.md) 与 [`nginx-unprivileged`](./base-images/nginx-unprivileged/README.md)，详见 [ADR-0005](./docs/adr/0005-runtime-base-images-and-entrypoint-over-distroless.md) 与 [ADR-0008](./docs/adr/0008-unified-base-images-and-artifact-dockerfiles.md)），统一固化 OS 安全补丁、时区、中文区域、字体、非 root 读写分离目录与 `tini`；双技术栈全三级均统一继承自建基础镜像，并同时提供默认 **源码构建**（`Dockerfile`）与接收预构建产物的 **产物构建**（`Dockerfile.artifact`）双形态。
- **独立等级副本**：同一**部署载体**下的三个**交付等级**各自维护完整、独立可读的配置集合（详见 [ADR-0003](./docs/adr/0003-topology-and-independent-tiers.md)），不依赖跨等级隐式继承拼装，便于按需直接单目录拷贝复用。
- **一次构建，运行时注入**：前端纯静态**参考应用**在构建阶段不固化环境差异配置，而在启动或部署阶段通过外部环境变量动态生成运行时配置脚本。
- **国内网络与时区友好**：容器与**基础运行镜像**构建默认走官方上游源以保证通用性，同时暴露镜像仓库前缀、`APT_MIRROR`、`APK_MIRROR`、`MAVEN_MIRROR_URL` 与 `PNPM_REGISTRY` 覆盖参数；运行镜像默认配置 `Asia/Shanghai` 时区并支持 `TZ` 环境变量覆盖。
- **双流水线严格隔离**：[日常验证流水线](./.github/workflows/ci.yml) 仅负责按路径过滤的分层质量与安全门禁（绝不推送镜像或发布附件）；[发版流水线](./.github/workflows/release.yml) 严格仅由语义化发布标签（`v*.*.*`）触发，按“先基础运行镜像、后应用镜像、再离线归档”两阶段执行（详见 [ADR-0004](./docs/adr/0004-tag-gated-release-and-artifact-split.md) 与 [ADR-0007](./docs/adr/0007-flat-ghcr-coordinates-and-two-stage-release.md)）。

## 交付等级划分

| 交付等级 | 中文名称 | 核心定位与适用场景 |
| :--- | :--- | :--- |
| `quickstart` | 快速级 | 极简配置与最短上手路径（统一继承自建基础运行镜像与非 root 运行），面向本地体验与快速验证 |
| `production` | 生产级 | 面向线上真实流量的最小安全与稳定性基线（入口脚本、优雅停机、管理端口或静态缓存治理、健康探针、资源限额与弹性治理） |
| `hardened` | 企业加固级 | 在生产级基线之上强化安全合规、只读根文件系统、禁用远程调试、移除全部 Capabilities、网络隔离、CSP 与审计阻断及自动回滚 |

## 基础运行镜像导航（`base-images/`）

> [!NOTE]
> **首次使用、国内网络或离线/私有环境提示**：双技术栈全部三个**交付等级**的 `Dockerfile` 与 `Dockerfile.artifact` 默认均继承以下两份自建**基础运行镜像**。国内网络环境拉取 `ghcr.io` 受限时，可直接替换为同步至阿里云 ACR 的国内镜像源（`registry.cn-chengdu.aliyuncs.com/atengk/...`）；若在无外网或离线环境中构建，请先执行一次基础运行镜像构建脚本预置本地基础镜像：
>
> ```bash
> bash base-images/openjdk21-jre/build.sh
> bash base-images/nginx-unprivileged/build.sh
> ```

| 基础运行镜像 | GHCR 主源坐标 | 阿里云 ACR 国内镜像源 | 适用技术栈 | 核心基线 |
| :--- | :--- | :--- | :--- | :--- |
| [`openjdk21-jre`](./base-images/openjdk21-jre/README.md) | `ghcr.io/atengk/openjdk21-jre:21-bookworm` | `registry.cn-chengdu.aliyuncs.com/atengk/openjdk21-jre:21-bookworm` | `spring-boot-jar`（全部三级） | Debian Bookworm Slim + Temurin 21 JRE（只读 `/opt/jdk`）、`10001:10001`、`/opt/app/{config,data,logs,tmp}`、`tini`、`curl`、`zh_CN.UTF-8`、中文字体与剥离 SUID/SGID |
| [`nginx-unprivileged`](./base-images/nginx-unprivileged/README.md) | `ghcr.io/atengk/nginx-unprivileged:1.30-alpine` | `registry.cn-chengdu.aliyuncs.com/atengk/nginx-unprivileged:1.30-alpine` | `vue3-pnpm`（全部三级） | `nginx/nginx-unprivileged:1.30-alpine`（`101:101`、端口 `8080`）、`tzdata`、`Asia/Shanghai`、预建 `/tmp/app-runtime` 与 `/tmp/nginx/*` 及剥离 SUID/SGID |

## 技术栈与部署载体导航矩阵

首期覆盖 **Spring Boot 3（JDK 21 + Maven 可执行 Jar）** 与 **Vue 3（Node.js 22 + pnpm + Vite 纯静态 SPA）** 两大**技术栈**，以及 **Docker**、**Docker Compose**、**`systemd` 托管（`systemd`）**、**Shell 脚本托管（`shell`）** 与 **Kubernetes** 五类**部署载体**：

| 技术栈 | 参考应用入口 | Docker | Docker Compose | `systemd` 托管（`systemd`） | Shell 脚本托管（`shell`） | Kubernetes |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Spring Boot 3** | [技术栈总览](./templates/spring-boot-jar/README.md)<br>[Maven 工程](./templates/spring-boot-jar/app/pom.xml) | [说明](./templates/spring-boot-jar/deploy/docker/README.md)<br>[`quickstart`](./templates/spring-boot-jar/deploy/docker/quickstart/Dockerfile) / [`production`](./templates/spring-boot-jar/deploy/docker/production/Dockerfile) / [`hardened`](./templates/spring-boot-jar/deploy/docker/hardened/Dockerfile) | [说明](./templates/spring-boot-jar/deploy/compose/README.md)<br>[`quickstart`](./templates/spring-boot-jar/deploy/compose/quickstart/compose.yaml) / [`production`](./templates/spring-boot-jar/deploy/compose/production/compose.yaml) / [`hardened`](./templates/spring-boot-jar/deploy/compose/hardened/compose.yaml) | [说明](./templates/spring-boot-jar/deploy/systemd/README.md)<br>[`quickstart`](./templates/spring-boot-jar/deploy/systemd/quickstart/spring-boot-jar.service) / [`production`](./templates/spring-boot-jar/deploy/systemd/production/spring-boot-jar.service) / [`hardened`](./templates/spring-boot-jar/deploy/systemd/hardened/spring-boot-jar.service) | [说明](./templates/spring-boot-jar/deploy/shell/README.md)<br>[`quickstart`](./templates/spring-boot-jar/deploy/shell/quickstart/app.sh) / [`production`](./templates/spring-boot-jar/deploy/shell/production/app.sh) / [`hardened`](./templates/spring-boot-jar/deploy/shell/hardened/app.sh) | [说明](./templates/spring-boot-jar/deploy/kubernetes/README.md)<br>[`quickstart`](./templates/spring-boot-jar/deploy/kubernetes/quickstart/kustomization.yaml) / [`production`](./templates/spring-boot-jar/deploy/kubernetes/production/kustomization.yaml) / [`hardened`](./templates/spring-boot-jar/deploy/kubernetes/hardened/kustomization.yaml) |
| **Vue 3** | [技术栈总览](./templates/vue3-pnpm/README.md)<br>[前端工程](./templates/vue3-pnpm/app/package.json) | [说明](./templates/vue3-pnpm/deploy/docker/README.md)<br>[`quickstart`](./templates/vue3-pnpm/deploy/docker/quickstart/Dockerfile) / [`production`](./templates/vue3-pnpm/deploy/docker/production/Dockerfile) / [`hardened`](./templates/vue3-pnpm/deploy/docker/hardened/Dockerfile) | [说明](./templates/vue3-pnpm/deploy/compose/README.md)<br>[`quickstart`](./templates/vue3-pnpm/deploy/compose/quickstart/compose.yaml) / [`production`](./templates/vue3-pnpm/deploy/compose/production/compose.yaml) / [`hardened`](./templates/vue3-pnpm/deploy/compose/hardened/compose.yaml) | [说明](./templates/vue3-pnpm/deploy/systemd/README.md)<br>[`quickstart`](./templates/vue3-pnpm/deploy/systemd/quickstart/nginx.conf) / [`production`](./templates/vue3-pnpm/deploy/systemd/production/nginx.conf) / [`hardened`](./templates/vue3-pnpm/deploy/systemd/hardened/nginx.conf) | —（纯静态无常驻进程，沿用 `systemd` / Nginx 静态发布载体） | [说明](./templates/vue3-pnpm/deploy/kubernetes/README.md)<br>[`quickstart`](./templates/vue3-pnpm/deploy/kubernetes/quickstart/kustomization.yaml) / [`production`](./templates/vue3-pnpm/deploy/kubernetes/production/kustomization.yaml) / [`hardened`](./templates/vue3-pnpm/deploy/kubernetes/hardened/kustomization.yaml) |

## 全维度能力对比矩阵

### 1. 三级交付等级演进对照

| 能力维度 | `quickstart`（快速级） | `production`（生产级） | `hardened`（企业加固级） |
| :--- | :--- | :--- | :--- |
| **基础镜像与构建优化** | 继承自建基础运行镜像，支持默认**源码构建**与**产物构建**（`Dockerfile.artifact`） | BuildKit 缓存挂载、Spring Boot 分层解包 / pnpm `--frozen-lockfile`，继承自建基础运行镜像并支持**产物构建** | 继承自建加固基础运行镜像、构建期权限收敛为全只读代码层（后端 `0555`/`0444`，前端 `0755`/`0644`），支持**产物构建** |
| **运行权限与系统沙箱** | 容器继承非 root UID（后端 `10001`、前端 `101`）与可写运行目录 | 专用低权非 root UID（后端 `10001`，前端 `101`）；`systemd` 低权系统用户与 `MemoryMax`；Shell 免 `root` 单根目录 | 容器 `read_only` + `/opt/app/tmp` `tmpfs`、`cap_drop: ALL`、`no-new-privileges`；`systemd` `ProtectSystem=strict`；Shell **严禁 `root` 运行**与只读 `0440` |
| **端口隔离与流量策略** | 单端口暴露（后端 `8080`、前端 Nginx 非特权 `8080`） | 后端管理端口拆至 `8081` 且反代屏蔽 `/actuator`；前端监听 `8080`、`assets/` 一年不可变缓存 | 后端宿主机默认绑定 `127.0.0.1`、K8s 默认拒绝加最小放行 `NetworkPolicy`；前端严格 CSP 与非只读 HTTP 方法 `405` 拦截 |
| **入口脚本与健康生命周期** | 后端 `tini` 直接启动 + `/actuator/health`；前端 `/healthz` | 4 层启动参数、GC/OOM 开关、可选 JDWP、`tini` 托管 `exec java`、`SIGTERM` 优雅停机、HPA 与 PDB | 入口脚本**彻底禁用 JDWP**、敏感参数脱敏回显、`curl` readiness 探针、宿主机探针失败自动回滚 |
| **运行时配置注入** | 使用应用默认或构建期环境变量 | 后端支持 `optional:file:/opt/app/config/`；前端入口安全转义生成 `/config.js` 附加 `no-store` | 前端启动前置 `nginx -t` 自检与脱敏摘要输出，全量临时文件收口 `/tmp` 挂载 |
| **可观测性与审计记录** | 标准流 `stdout`/`stderr` 与 `console.log` | 独立管理端口暴露 `/actuator/prometheus`、容器日志滚动限额（`10m × 5`）、Shell `dump` 抓栈 | Pod 标准 Prometheus 采集注解、可选 `ServiceMonitor` 参考、可选 OTLP 开关、宿主机 `deploy-history.log` 审计日志 |

### 2. 五类部署载体核心设计要点

| 部署载体 | Spring Boot 3（可执行 Jar） | Vue 3（纯静态 SPA） |
| :--- | :--- | :--- |
| **Docker** | 构建上下文 `templates/spring-boot-jar`；全三级基于 `ghcr.io/atengk/openjdk21-jre` 并同时提供 `Dockerfile`（**源码构建**）与 `Dockerfile.artifact`（**产物构建**）；支持 `BASE_IMAGE_REGISTRY`、`BASE_JRE_IMAGE`、`MAVEN_MIRROR_URL`、`JAR_PATH` | 构建上下文 `templates/vue3-pnpm`；全三级基于 `ghcr.io/atengk/nginx-unprivileged`（端口 `8080`）并同时提供 `Dockerfile`（**源码构建**）与 `Dockerfile.artifact`（**产物构建**）；支持 `BASE_IMAGE_REGISTRY`、`BASE_NGINX_IMAGE`、`PNPM_REGISTRY`、`DIST_DIR` |
| **Docker Compose** | 独立 `compose.yaml` + `.env.example`；支持 `DOCKERFILE=Dockerfile.artifact` 无缝切换**产物构建**；`hardened` 使用具名卷挂载 `/opt/app/{logs,data}` 与 `tmpfs` `/opt/app/tmp` | 独立 `compose.yaml` + `.env.example`；支持 `DOCKERFILE=Dockerfile.artifact` 无缝切换**产物构建**，并支持不重建镜像动态刷新 `/config.js` |
| **`systemd` 托管（`systemd`）** | 原生 `spring-boot-jar.service` 托管 JVM、`releases/<version>` + `current` 软链原子发布、一键回滚与前置 Nginx 站点配置 | 严格由系统 `nginx.service` 托管静态产物与 SPA History 回退（不编造 Node.js 常驻服务），原子目录切换并随版本同步生成 `config.js` |
| **Shell 脚本托管（`shell`）** | 免 `root`、无 `systemd` 单根目录 `${HOME}/apps/spring-boot-jar`，`app.sh <start\|stop\|restart\|status\|dump>` + 原子发布回滚，与容器共享 4 层 JVM 契约 | 不单独复制目录（参见 [ADR-0006](./docs/adr/0006-shell-target-for-non-systemd-backend-hosts.md)） |
| **Kubernetes** | 原生清单 + 同目录 `kustomization.yaml`（两级 GHCR 坐标与一行 `images:` 覆盖）；`hardened` 对齐 `10001:10001` 与读写分离 `emptyDir`、`preStop` 摘流、`NetworkPolicy` 及可选 `ServiceMonitor` | 原生清单 + `ConfigMap` 注入 `APP_*` 变量、`Ingress`（v1）、HPA、PDB 与精确放行 `ingress-nginx` 的 `NetworkPolicy` |

## 本地构建与自动化验证

### 1. 运行参考应用单测与打包

```bash
# Spring Boot 3 参考应用测试与可执行 Jar 打包
mvn -B -ntp -f templates/spring-boot-jar/app/pom.xml test
mvn -B -ntp -f templates/spring-boot-jar/app/pom.xml -DskipTests package -Dapp.version=0.1.0

# Vue 3 参考应用严格锁文件安装、Vitest 单测与 Vite 构建
pnpm --dir templates/vue3-pnpm/app install --frozen-lockfile
pnpm --dir templates/vue3-pnpm/app test
pnpm --dir templates/vue3-pnpm/app build
```

### 2. 使用统一验证与打包脚本本地自检

仓库在 [`scripts/`](./scripts/) 下提供统一验证与发版打包脚本（公共日志、Python 探测与明文凭据扫描函数统一收口在 [`scripts/lib/common.sh`](./scripts/lib/common.sh)），同时在 `base-images/*/` 下提供独立的 `build.sh` 自验收脚本：

| 脚本入口 | 核心覆盖范围 | 常用运行命令 |
| :--- | :--- | :--- |
| [`scripts/verify-repo.sh`](./scripts/verify-repo.sh) | LF 行尾、`.sh` 权限、Markdown 无本地绝对路径或 `file` 协议路径与断链检查、明文凭据、禁用词及 `catalog.json` 覆盖完整性校验 | `bash scripts/verify-repo.sh` |
| [`scripts/export-template.sh`](./scripts/export-template.sh) | 基于 `catalog.json` 按场景或维度检索清单，并原样保真导出不含参考应用源码的**最小模板包**（附定制迁移提示） | `bash scripts/export-template.sh --list` |
| [`base-images/openjdk21-jre/build.sh`](./base-images/openjdk21-jre/build.sh) / [`base-images/nginx-unprivileged/build.sh`](./base-images/nginx-unprivileged/build.sh) | 独立构建并执行基础运行镜像基线断言（非 root、只读代码层、去 SUID/SGID、时区/字体、只读启动与 Trivy 扫描） | `bash base-images/openjdk21-jre/build.sh` |
| [`scripts/verify-containers.sh`](./scripts/verify-containers.sh) | 先构建验收双栈基础运行镜像，再拉起两栈全部 6 个 Docker 容器与 6 个 Compose 编排，黑盒实测 HTTP 契约、脱敏、端口隔离与只读运行 | `bash scripts/verify-containers.sh --stack all` |
| [`scripts/verify-host.sh`](./scripts/verify-host.sh) | 在隔离临时目录中演练两栈三级 `systemd` 托管与后端三级 `shell` 托管的启停、防双启、抓栈、发布、回滚、自动回滚与健康检查 | `bash scripts/verify-host.sh --stack all` |
| [`scripts/verify-k8s.sh`](./scripts/verify-k8s.sh) | 使用 `kubectl kustomize` 渲染全部 6 套清单，按工具链可用性执行 `kubeconform -strict` 与 `trivy config` 审计 | `bash scripts/verify-k8s.sh --stack all` |
| [`scripts/package-release.sh`](./scripts/package-release.sh) | 以传入版本号为唯一真相源构建双技术栈离线交付件、`systemd` 与 `shell` 部署归档及 `SHA256SUMS.txt` 校验清单 | `bash scripts/package-release.sh --version v0.0.1-dryrun` |

> [!TIP]
> 在具备完整容器与 Kubernetes 安全工具链的节点上，可通过 `REQUIRE_ALL_TOOLS=true bash scripts/verify-k8s.sh --stack all` 强制开启 `kubeconform -strict` 与 `trivy config` 检查；受限网络构建时可通过 `BASE_IMAGE_REGISTRY`、`APT_MIRROR`、`APK_MIRROR`、`MAVEN_MIRROR_URL` 与 `PNPM_REGISTRY` 切换加速源。
>
> 本地全量验证常见环境提示：`verify-containers.sh` 本地回环探针已自动忽略代理环境变量，低配或慢速节点可设置 `CONTAINER_WAIT_TIMEOUT=120` 覆盖容器就绪等待超时；`package-release.sh`（及缺失预构建 Jar 时的 `verify-containers.sh`）要求 Maven 绑定 JDK 21+，多 JDK 节点请先通过 `JAVA_HOME` 指定 JDK 21；`verify-host.sh` 需以非 `root` 普通用户执行（`spring-boot-jar/shell/hardened` 严禁 UID 0 运行）。

## 日常验证流水线（CI 门禁）

[`.github/workflows/ci.yml`](./.github/workflows/ci.yml) 在 `pull_request`、推送 `main` 与手动 `workflow_dispatch` 时运行，声明最小只读权限 `permissions: contents: read` 并通过可复用校验工作流 [`.github/workflows/verify.yml`](./.github/workflows/verify.yml) 执行以下分层门禁：

- **智能路径分流**：纯文档改动仅运行 `verify-repo.sh` 与 `shellcheck`；单技术栈或对应基础运行镜像变更自动联动触发对应应用门禁；公共脚本或工作流变更及 `workflow_dispatch` 触发全量验证。
- **应用与容器门禁**：执行参考应用测试与构建、`hadolint` 静态扫描全部 2 个基础运行镜像与 12 个应用 `Dockerfile*`、先构建基础镜像再联调实测 `verify-containers.sh`（覆盖源码构建、产物构建与 Compose `DOCKERFILE` 切换），以及全量 `trivy image` 漏洞扫描。
- **宿主机与 Kubernetes 门禁**：在 Ubuntu Runner 上运行 `shellcheck`、`systemd-analyze verify`、`nginx -t`（覆盖 `systemd` 与 `shell` 全部配置）、`verify-host.sh` 与开启 `REQUIRE_ALL_TOOLS=true` 的 `verify-k8s.sh`。
- **发版干跑与边界校验**：运行 `package-release.sh` 离线验证产物完整性，并通过 PyYAML 与 `bash -n` 静态校验两阶段流水线边界与内嵌脚本语法。

## 容器镜像与发版产物使用说明

正式发版严格仅由语义化发布标签（`v*.*.*`）触发 [`.github/workflows/release.yml`](./.github/workflows/release.yml)，先调用 [`.github/workflows/verify.yml`](./.github/workflows/verify.yml) 完成全量前置质量与安全门禁，随后依次执行：

1. **`publish-base-images`**：跨架构构建推送 `linux/amd64` + `linux/arm64` 双栈**基础运行镜像**并生成 SPDX SBOM；
2. **`build-app-artifacts`（第一阶段并行）**：利用 Runner Maven / pnpm 缓存一次性执行 [`scripts/package-release.sh`](./scripts/package-release.sh) 编译注入精确版本的应用产物（`app.jar`、`dist/`）与离线归档；
3. **`publish-app-images`**：锁定当次不可变基础镜像 Digest 与第一阶段预构建产物，全量走**产物构建**（`Dockerfile.artifact`）零重复编译装配并推送 6 份双架构应用参考镜像与 `hardened` SBOM；
4. **`mirror-acr-images`（可选非阻断）**：当仓库配置了阿里云 ACR Variables / Secrets 时，零重编跨仓复制上述全部 4 个双架构镜像至阿里云 ACR 国内镜像源，异常仅告警、不阻塞主发版与 Release；
5. **`create-release`**：合流 4 份 SBOM 与第一阶段打包的 5 份离线归档（共 10 个附件）生成 `SHA256SUMS.txt` 并上传至 GitHub Release。

### 1. 两级 GHCR 容器镜像坐标

- **基础运行镜像**：`ghcr.io/atengk/openjdk21-jre`（`:<semver>`、`:21-bookworm`、`:latest`）与 `ghcr.io/atengk/nginx-unprivileged`（`:<semver>`、`:1.30-alpine`、`:latest`）。
- **应用参考镜像**：`ghcr.io/atengk/<stack>:<tier>`（同时推送不可变版本标签 `:<semver>-<tier>`，其中 `:latest` 指向 `production`）。
- **架构支持**：全量 `linux/amd64` 与 `linux/arm64` 双架构清单。
- **使用建议**：生产与企业加固场景部署前，务必在 `compose.yaml` 或 `kustomization.yaml` 中锁定不可变版本标签（如 `1.0.0-hardened`）或镜像 Digest（`@sha256:...`）。

```bash
# 拉取并快速验证 Spring Boot 3 生产级镜像
docker pull ghcr.io/atengk/spring-boot-jar:production
docker run --rm -p 8080:8080 -e MANAGEMENT_SERVER_PORT=8081 \
  ghcr.io/atengk/spring-boot-jar:production

# 拉取并验证 Vue 3 企业加固级镜像（支持只读根文件系统与运行时配置注入）
docker pull ghcr.io/atengk/vue3-pnpm:hardened
docker run --rm -p 8080:8080 --read-only --cap-drop=ALL --tmpfs /tmp:rw,noexec,nosuid,nodev \
  -e APP_TITLE="生产门户" -e APP_API_BASE_URL="https://api.example.com" \
  ghcr.io/atengk/vue3-pnpm:hardened
```

### 2. 阿里云 ACR 国内镜像源（国内加速拉取）

面向国内网络拉取 `ghcr.io` 受限的场景，每次正式发版都会通过 `mirror-acr-images` 作业非阻断地将全部 4 个双架构镜像按同 Digest 复制至阿里云 ACR 成都公开命名空间（`registry.cn-chengdu.aliyuncs.com/atengk/<镜像名>`），标签命名规则与 GHCR 完全一致：

| 镜像类型 | 阿里云 ACR 国内坐标 | 可用标签与一键切换变量 |
| :--- | :--- | :--- |
| Spring Boot 基础底座 | `registry.cn-chengdu.aliyuncs.com/atengk/openjdk21-jre` | `:21-bookworm`、`:<semver>`、`:latest`（构建覆盖 `BASE_JRE_IMAGE`） |
| Vue 3 基础底座 | `registry.cn-chengdu.aliyuncs.com/atengk/nginx-unprivileged` | `:1.30-alpine`、`:<semver>`、`:latest`（构建覆盖 `BASE_NGINX_IMAGE`） |
| Spring Boot 参考应用 | `registry.cn-chengdu.aliyuncs.com/atengk/spring-boot-jar` | `:quickstart`、`:production`、`:hardened`、`:<semver>-<tier>`、`:latest`（Compose 覆盖 `APP_IMAGE`） |
| Vue 3 参考应用 | `registry.cn-chengdu.aliyuncs.com/atengk/vue3-pnpm` | `:quickstart`、`:production`、`:hardened`、`:<semver>-<tier>`、`:latest`（Compose 覆盖 `APP_IMAGE`） |

```bash
# 国内直拉应用参考镜像示例
docker pull registry.cn-chengdu.aliyuncs.com/atengk/spring-boot-jar:production
docker pull registry.cn-chengdu.aliyuncs.com/atengk/vue3-pnpm:hardened

# 国内构建或编排时免改文件一键切换基础底座与应用坐标
BASE_JRE_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/openjdk21-jre:21-bookworm \
APP_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/spring-boot-jar:production \
  docker compose -f templates/spring-boot-jar/deploy/compose/production/compose.yaml pull
```

> [!TIP]
> 若你 Fork 本仓库并同步至自建阿里云 ACR，只需在仓库 Settings 中配置 Variables（`ACR_REGISTRY`、`ACR_NAMESPACE`）与 Secrets（`ACR_USERNAME`、`ACR_PASSWORD`），并提前在 ACR 控制台确保目标命名空间或 4 个仓库为**公开**属性即可。

### 3. GitHub Release 离线交付件清单

每次正式发布在 GitHub Release 页面提供以下离线**发版产物**及校验清单（不附加臃肿的容器镜像 `.tar` 导出包）：

| 文件名格式 | 适用载体 | 内容说明 |
| :--- | :--- | :--- |
| `spring-boot-jar-<version>.jar` | 通用 Java / 宿主机 | 已注入发布版本号的 Spring Boot 3 可执行 Jar |
| `vue3-pnpm-dist-<version>.tar.gz` | 通用静态托管 / CDN | Vue 3 参考应用编译输出纯静态资源包（`dist/`） |
| `spring-boot-jar-systemd-<version>.tar.gz` | Linux 宿主机（`systemd`） | 包含可执行 Jar 与三级 `deploy/systemd/` 脚本、单元与示例配置 |
| `spring-boot-jar-shell-<version>.tar.gz` | Linux 宿主机（`shell`） | 包含可执行 Jar 与三级 `deploy/shell/` 免 `root` 单根目录脚本与配置 |
| `vue3-pnpm-systemd-<version>.tar.gz` | Linux 宿主机（`systemd`） | 包含 `dist/` 静态产物与三级 `deploy/systemd/` 脚本及 Nginx 站点配置 |
| `openjdk21-jre-<version>.spdx.json` | 基础镜像安全合规审计 | OpenJDK 21 JRE 基础运行镜像的 SPDX JSON 软件物料清单（SBOM） |
| `nginx-unprivileged-<version>.spdx.json` | 基础镜像安全合规审计 | Nginx Unprivileged 基础运行镜像的 SPDX JSON 软件物料清单（SBOM） |
| `<stack>-<version>-hardened.spdx.json` | 应用镜像安全合规审计 | 对应技术栈 `hardened` 应用容器镜像的 SPDX JSON 软件物料清单（SBOM） |
| `SHA256SUMS.txt` | 完整性校验 | 覆盖以上全部 9 个发布附件的 SHA-256 校验和文件 |

下载后可执行以下命令校验交付件完整性：

```bash
sha256sum -c SHA256SUMS.txt --ignore-missing
```

## 仓库目录拓扑与领域文档索引

```text
.
├── AGENTS.md                        # 模板消费端与仓库维护端双轨 AI Agent 规范入口
├── CONTEXT.md                       # 领域词汇表与禁用术语约束
├── catalog.json                     # 全仓人机可读结构化清单（最小模板包与场景索引）
├── LICENSE                          # MIT 开源协议
├── README.md                        # 仓库中文总览与导航入口
├── .editorconfig                    # 跨操作系统编辑器缩进与 UTF-8 基线
├── .gitattributes                   # 跨操作系统 LF 行尾强制约束
├── .gitignore                       # 构建产物、本地 .env* 与临时文件忽略规则
├── .trivyignore                     # 已评审的 Trivy 无补丁/未触发 CVE 豁免清单
├── .github/
│   └── workflows/
│       ├── ci.yml                   # 多载体分层日常验证入口流水线
│       ├── verify.yml               # 可复用多载体质量与安全门禁工作流
│       └── release.yml              # 仅由 v*.*.* 标签触发的两阶段发版流水线
├── base-images/
│   ├── openjdk21-jre/               # Spring Boot 3 加固 JRE 基础运行镜像与自验收脚本
│   └── nginx-unprivileged/          # Vue 3 非特权 Nginx 基础运行镜像与自验收脚本
├── docs/
│   ├── adr/                         # 架构决策记录（ADR-0001 至 ADR-0012）
│   ├── agents/                      # 领域建模与 Issue 分诊协作规范
│   └── guides/                      # 消费端 CI/CD 接入、离线镜像迁移与 OSS/子路径专项指南
├── scripts/
│   ├── lib/
│   │   └── common.sh                # 公共日志、Python 探测与明文凭据扫描函数库
│   ├── export-template.sh           # 基于 catalog.json 的模板检索与最小模板包保真导出脚本
│   ├── verify-repo.sh               # 仓库基线与 catalog.json 完整性静态检查脚本
│   ├── verify-containers.sh         # 基础运行镜像、Docker 与 Compose 契约黑盒验证脚本
│   ├── verify-host.sh               # systemd 与 shell 宿主机全链路隔离演练脚本
│   ├── verify-k8s.sh                # Kubernetes Kustomize 与安全审计脚本
│   └── package-release.sh           # 发版产物统一构建打包与校验清单生成脚本
└── templates/
    ├── spring-boot-jar/             # Spring Boot 3 技术栈参考应用与五载体三级副本
    └── vue3-pnpm/                   # Vue 3 技术栈参考应用与四载体三级副本
```

- **领域与工程规范索引**：
  - 领域词汇表：[`CONTEXT.md`](./CONTEXT.md)
  - 架构决策记录：
    - [ADR-0001：自包含可验证模板形态](./docs/adr/0001-self-contained-verifiable-templates.md)
    - [ADR-0002：单应用交付边界](./docs/adr/0002-app-only-delivery-boundary.md)
    - [ADR-0003：按载体分组与独立等级副本拓扑](./docs/adr/0003-topology-and-independent-tiers.md)
    - [ADR-0004：标签触发发版与产物分离规范](./docs/adr/0004-tag-gated-release-and-artifact-split.md)
    - [ADR-0005：独立双栈基础运行镜像与入口脚本](./docs/adr/0005-runtime-base-images-and-entrypoint-over-distroless.md)
    - [ADR-0006：仅后端引入 Shell 脚本托管部署载体](./docs/adr/0006-shell-target-for-non-systemd-backend-hosts.md)
    - [ADR-0007：两级 GHCR 坐标与两阶段发版](./docs/adr/0007-flat-ghcr-coordinates-and-two-stage-release.md)
    - [ADR-0008：全三级统一基础运行镜像与双构建形态](./docs/adr/0008-unified-base-images-and-artifact-dockerfiles.md)
    - [ADR-0009：以 GHCR 为主源并接入阿里云 ACR 非阻断国内镜像源](./docs/adr/0009-aliyun-acr-non-blocking-domestic-mirror.md)
    - [ADR-0010：发版流水线单次预构建与产物装配](./docs/adr/0010-single-build-artifact-assembly-in-release.md)
    - [ADR-0011：引入根目录 catalog.json 与保真导出脚本提升人机可发现性](./docs/adr/0011-catalog-and-bundle-discoverability.md)
    - [ADR-0012：导出脚本新增独立项目布局与专项实战指南体系](./docs/adr/0012-project-layout-export-and-production-guides.md)
  - 进阶专项指南：
    - [消费端 GitHub Actions 接入指南](./docs/guides/ci-cd-github-actions.md)
    - [消费端 GitLab CI 接入指南](./docs/guides/ci-cd-gitlab-ci.md)
    - [内网离线镜像导出导入指南](./docs/guides/airgapped-offline-images.md)
    - [对象存储 OSS/CDN 与二级子路径指南](./docs/guides/static-oss-cdn-and-subpath.md)
  - 代理协作指南：[`AGENTS.md`](./AGENTS.md)、[`domain.md`](./docs/agents/domain.md)、[`issue-tracker.md`](./docs/agents/issue-tracker.md)、[`triage-labels.md`](./docs/agents/triage-labels.md)
  - 工程基线文件：[`.gitattributes`](./.gitattributes)、[`.editorconfig`](./.editorconfig)、[`.gitignore`](./.gitignore)

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
