---
status: accepted
---

# 独立维护双栈基础运行镜像，并在生产级与企业加固级统一引入容器启动入口脚本

若每个应用 `Dockerfile` 都在构建阶段重复安装系统安全补丁、时区、中文区域、字体、`tini` 并创建运行用户与目录，会导致构建冗余、配置漂移且难以统一升级底座；同时单命令 `ENTRYPOINT` 无法承接分层 JVM 参数拼装、可写目录只读降级、OOM/GC 诊断开关与启动参数脱敏回显。我们决定在仓库顶层独立维护 `base-images/` 目录，为双技术栈分别提供**基础运行镜像**（`openjdk21-jre` 与 `nginx-unprivileged`），不自建构建期镜像；下游应用 `Dockerfile` 保留容器内多阶段编译，仅将最终运行阶段切换为继承自建基础运行镜像。对于 `spring-boot-jar`，`quickstart` 继续直连官方镜像保持零前置门槛，而 `production` 与 `hardened` 统一基于自建加固 `openjdk21-jre` 配合 `tini` 与 `entrypoint.sh` 运行，取代原先 `hardened` 的无 Shell Distroless 方案。

## 备选方案（Considered Options）

- **在 `hardened` 保留无 Shell Distroless 镜像**：攻击面极小且无 Shell，但与 `entrypoint.sh`、动态分层 JVM/探针参数、中文字体渲染及现场诊断互斥，导致从 `production` 升至 `hardened` 时丢失全套运行时脚本能力。
- **将基础镜像收口在 `templates/<技术栈>/deploy/docker/base/` 并连同构建镜像一并自建**：削弱跨技术栈复用能力，且为 Maven/Node 构建工具链引入过重的镜像安全维护负担。
- **去掉下游 `Dockerfile` 的容器内编译阶段，改为宿主机预编译后拷贝**：破坏 [ADR-0001](./0001-self-contained-verifiable-templates.md) 的自包含一键构建与跨架构构建体验。

## 影响（Consequences）

- 下游应用镜像层更薄、底座升级更集中，双技术栈在 `production` 与 `hardened` 均具备完整容器启动入口脚本能力，且不再依赖 `gcr.io` 镜像源。
- `spring-boot-jar` 的 `hardened` 镜像不再具备“零 Shell”属性，需要通过剥离 SUID/SGID、只读代码层、只读根文件系统、`cap_drop: ALL`、禁用远程调试与持续 Trivy 扫描来守住安全加固基线；基础运行镜像需正式纳入 CI 验收与发版流水线。

## 后续演进与修订（Superseded Aspects）

- 参见 [ADR-0008：全三级统一基础运行镜像与双构建形态](./0008-unified-base-images-and-artifact-dockerfiles.md)：自 ADR-0008 起，两栈 `quickstart` **交付等级**已从直连官方镜像统一迁移为继承自建**基础运行镜像**；同时在保持默认 `Dockerfile`（**源码构建**）基础上，新增配套的 `Dockerfile.artifact`（**产物构建**）与 `Dockerfile.artifact.dockerignore` 以覆盖前置预构建流水线场景。
