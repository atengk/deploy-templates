# AGENTS.md

本仓库（`atengk/deploy-templates`）是**面向多技术栈与多部署载体的可验证参考部署模板库**（目前已落地 `spring-boot-jar` 与 `vue3-pnpm`，架构按多技术栈可持续扩展设计），同时服务于两类场景：
1. **模板消费端**：外部开发者、运维人员或 AI Coding Agent 从本仓库检索、提取并改造模板配置接入自有业务项目；
2. **仓库维护端**：本仓库贡献者或 AI Agent 扩展新**技术栈**、演进**部署载体**、维护流水线与自动化门禁。

---

## 一、给模板使用者与外部 AI Agent（消费端路由）

当你受命“基于本仓库帮用户选型、提取或生成某项目所需的部署配置”时，**禁止凭猜测拼凑文件路径或漏拷跨目录依赖**，请严格按以下 4 步执行：

### 1. 强制词汇与边界共识

在生成建议或配置前，先阅读根目录 [`CONTEXT.md`](./CONTEXT.md)：
- 严格区分 **技术栈（Stack）**、**参考应用（Reference App）**、**部署载体（Deployment Target）**、**交付等级（Tier）**、**源码构建（Source Build）**、**产物构建（Artifact Build）** 与 **最小模板包（Template Bundle）**。
- 严格遵守 **单应用交付** 边界：本仓库配置只治理目标应用本身，不捆绑数据库、Redis、MQ 等有状态中间件容器；外部依赖统一通过环境变量或 `.env` / `ConfigMap` 注入。

### 2. 零幻觉检索与保真提取（唯一真相源：`catalog.json`）

仓库根目录 [`catalog.json`](./catalog.json) 收录了全仓所有**基础运行镜像**、**技术栈**、按场景路由索引与每个组合的精确文件清单（已受 CI 路径存在性门禁校验）：

```bash
# 按场景或维度检索可用模板
bash scripts/export-template.sh --scenarios
bash scripts/export-template.sh --list
bash scripts/export-template.sh --list --stack <技术栈> --target <部署载体> --tier <交付等级>

# 查看某个具体组合的最小模板包文件列表与改造提示（支持 --format json）
bash scripts/export-template.sh --show <模板ID或基础镜像ID> --format json

# 保留仓库相对路径导出最小模板包（默认 --layout repo，自动带出跨目录依赖，自动剔除参考应用源码）
bash scripts/export-template.sh --export <模板ID或基础镜像ID> --out <目标目录>

# 平整化导出至独立业务项目（--layout project：扁平输出至目标目录、自动去重并剥离 .dockerignore 中 deploy/* 规则、自动收敛 Dockerfile*/compose.yaml 相对路径，并附带 DEPLOY-README.md）
bash scripts/export-template.sh --export <模板ID或基础镜像ID> --layout project --out <目标目录>
```

### 3. 五维快速选型决策流

1. **技术栈（`stack`）**：查询 `catalog.json` 中 `stacks[]`（如 `spring-boot-jar`、`vue3-pnpm`；若尚未收录目标栈，参考下方“二、扩展新技术栈接入清单”或按相似模型适配）。
2. **部署载体（`target`）**：
   - 容器单机体验/编排：`docker` / `compose`；
   - 云原生集群：`kubernetes`（含 `kustomization.yaml` 一行覆盖镜像）；
   - 有 `root` 与 `systemd` 的 Linux 虚机：`systemd`；
   - 无 `root` 权限或无 `systemd` 的受限 Linux 宿主机：`shell`（后端常驻进程）或系统 Nginx 静态托管（纯前端 SPA）。
3. **交付等级（`tier`）**：
   - `quickstart`：本地快速体验、极简配置；
   - `production`：线上常规流量标准基线（端口隔离、健康探针、资源限额、优雅停机、发布回滚）；
   - `hardened`：高安全合规（只读根文件系统 `read_only`、`cap_drop: ALL`、禁用 JDWP、严格 CSP、`NetworkPolicy`、`ProtectSystem=strict`）。
4. **构建形态（`buildMode`，仅 `docker` / `compose`）**：
   - 若用户流水线已在外部预先打包产出构建产物（如 Jar、`dist/`），优先选用 `artifact`（**产物构建** `Dockerfile.artifact` + 同级 `Dockerfile.artifact.dockerignore`），零外部工具链、秒级装配；
   - 若需容器内从零编译，选用 `source`（**源码构建** `Dockerfile`）。
5. **镜像与网络源**：
   - 模板默认使用权威主源 `ghcr.io/atengk/*`；
   - 若用户处于国内受限网络环境，直接切换至阿里云 ACR 国内镜像源 `registry.cn-chengdu.aliyuncs.com/atengk/*`（可通过 `BASE_JRE_IMAGE` / `BASE_NGINX_IMAGE` / `APP_IMAGE` / Kustomize `images:` 一行覆盖），并按需传入 `BASE_IMAGE_REGISTRY`、`MAVEN_MIRROR_URL`、`PNPM_REGISTRY`、`APT_MIRROR`、`APK_MIRROR`。

### 4. 迁移至业务项目时的强制安全与改造检查

- 必须读取目标条目在 `catalog.json` 中的 `migrationNotes` 及对应载体 `README.md` 底部《迁移改造清单》。
- 如面向独立业务仓库根目录直接落地，优先使用 `--layout project` 导出（已自动完成路径收敛并附带 `DEPLOY-README.md` / `<target>/README.md`）；如采用 `--layout repo`，需手动收敛 `compose.yaml`（`../docker/<tier>/Dockerfile*`）与 `Dockerfile`（`app/`）相对路径。
- 跨载体与流水线集成场景（GitHub Actions / GitLab CI 接入、无外网内网离线镜像导出导入、Vue 3 纯静态 OSS/CDN 托管与二级子路径 `base` / 用户态 Nginx `nginx -p`），优先查阅 `catalog.json` `guides[]` 收录的 [`docs/guides/`](./docs/guides) 专项指南。
- **安全红线**：`hardened` 上线前必须将浮动标签替换为不可变版本标签或 `@sha256:...` Digest；严禁在 `hardened` 启用远程调试；严禁将真实 `.env`、真实凭据或未脱敏的 `secret.yaml.example` 占位秘钥提交至版本库（Kubernetes 秘钥须通过带外命令 / ExternalSecrets / SealedSecrets 注入）。

---

## 二、给仓库维护者与贡献者 AI Agent（维护端规范）

### 1. 仓库拓扑与架构边界

在修改仓库前，请对照阅读 [`docs/adr/`](./docs/adr)（[ADR-0001](./docs/adr/0001-self-contained-verifiable-templates.md) 至 [ADR-0012](./docs/adr/0012-project-layout-export-and-production-guides.md)）：

- **`base-images/<name>/`**：**基础运行镜像**（与下游应用镜像解耦，固化 OS 补丁、非 root 用户、时区、`tini` 与自验收脚本 `build.sh`）。
- **`templates/<stack>/app/`**：每个**技术栈**唯一共享的极简**参考应用**，仅用于真实构建与健康检查验证，严禁演进为复杂业务工程。
- **`templates/<stack>/deploy/<target>/<tier>/`**：**独立等级副本**，严禁跨等级隐式继承拼装（禁止引入 Helm / Overlay 黑盒）。
- **`docs/guides/`**：跨载体专项操作与消费端 CI/CD 集成指南目录，所有 `.md` 文件必须同步登记至 `catalog.json` `guides[]`。
- **`catalog.json`**：全仓结构化单一真相源，任何文件增删（含 `.example` 模板与 `docs/guides/*.md`）或新栈接入必须同步维护。
- **`scripts/`**：公共日志、Python 探测与明文凭据扫描函数统一收口在 [`scripts/lib/common.sh`](./scripts/lib/common.sh)，严禁重复复制。
- **`.github/workflows/`**：
  - `ci.yml` 与 `verify.yml`：仅执行质量与安全门禁（最小权限 `contents: read`，绝不推送镜像或创建 Release）；
  - `release.yml`：严格仅由语义化版本标签 `v*.*.*` 触发，采用“第一阶段并行（基础镜像 + 单次预构建应用产物）→ 第二阶段（基于不可变底座与 `Dockerfile.artifact` 装配双架构应用镜像）→ 非阻断同步阿里云 ACR → 合流创建 Release”流水线，并受 `verify.yml` 静态边界断言守护。

### 2. 扩展新技术栈接入清单

向本仓库新增其他**技术栈**（如 Go、Python、Rust、Node.js 等）时，请按以下清单对齐交付：

1. 在 `base-images/` 新增或复用对应的**基础运行镜像**（提供 `Dockerfile`、`build.sh` 与 `README.md`）。
2. 在 `templates/<new-stack>/` 下建立唯一极简**参考应用** `app/`（含单测与健康探针端点）及对应**部署载体**的 `quickstart` / `production` / `hardened` **独立等级副本**（容器载体须同时提供 `Dockerfile` 与 `Dockerfile.artifact`）。
3. 在 [`catalog.json`](./catalog.json) 注册 `baseImages`、`stacks`、`templates` 与 `scenarios`。
4. 同步扩展 `scripts/verify-containers.sh`、`scripts/verify-host.sh`、`scripts/verify-k8s.sh`、`scripts/package-release.sh` 与 `.github/workflows/{ci,verify,release}.yml` 中的路径过滤、门禁和发版矩阵。

### 3. 本地验证与基线红线

修改仓库任何内容后，提交前务必执行对应范围内的本地自检：

| 改动范围 | 必跑命令 |
| :--- | :--- |
| 任意文件（必跑） | `bash scripts/verify-repo.sh`（检查 LF 行尾、`100755` 脚本权限、Markdown 无 `file` 协议与本地绝对路径且无断链、零明文凭据、`CONTEXT.md` 禁用词与 `catalog.json` 覆盖完整性）及 `shellcheck` |
| 基础镜像 / Docker / Compose | `bash scripts/verify-containers.sh --stack <stack\|all>` |
| `systemd` / `shell` 宿主机脚本 | `bash scripts/verify-host.sh --stack <stack\|all>` |
| Kubernetes 清单 | `REQUIRE_ALL_TOOLS=true bash scripts/verify-k8s.sh --stack <stack\|all>` |
| 发版脚本 / 工作流 | `bash scripts/package-release.sh --version v0.0.1-dryrun` |

---

## 三、Agent 协作与领域治理技能约定

### Issue 追踪器（Issue tracker）

本仓库的 Issue 与规格文档（Spec）统一托管在 GitHub Issues（`atengk/deploy-templates`），使用 `gh` CLI 进行操作。详见 [`docs/agents/issue-tracker.md`](./docs/agents/issue-tracker.md)。

### 分诊标签（Triage labels）

使用 5 个默认标准分诊标签（`needs-triage`、`needs-info`、`ready-for-agent`、`ready-for-human`、`wontfix`）。详见 [`docs/agents/triage-labels.md`](./docs/agents/triage-labels.md)。

### 领域文档（Domain docs）

采用单上下文（single-context）布局：仓库根目录维护 [`CONTEXT.md`](./CONTEXT.md)，架构决策记录存放于 [`docs/adr/`](./docs/adr)。详见 [`docs/agents/domain.md`](./docs/agents/domain.md)。
