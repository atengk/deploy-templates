---
status: accepted
---

# 统一采用两级 GHCR 镜像坐标并升级为两阶段容器发版

在 [ADR-0004](./0004-tag-gated-release-and-artifact-split.md) 确立标签触发发版与产物分离规范、[ADR-0005](./0005-runtime-base-images-and-entrypoint-over-distroless.md) 与 [ADR-0006](./0006-shell-target-for-non-systemd-backend-hosts.md) 分别引入**基础运行镜像**和后端**Shell 脚本托管（`shell`）**载体后，继续在镜像路径中保留仓库名层级（`ghcr.io/atengk/deploy-templates/<name>`）显得冗长，且若基础运行镜像与应用镜像并行推送，下游构建容易引用到旧版本底座。我们决定全仓统一采用简洁的两级 GHCR 镜像坐标 `ghcr.io/atengk/<镜像名>`（`openjdk21-jre`、`nginx-unprivileged`、`spring-boot-jar`、`vue3-pnpm`），通过 OCI `org.opencontainers.image.source` 标签自动关联至本仓库；同时将**发版流水线**升级为 `verify → publish-base-images → publish-app-images → create-release` 两阶段顺序，先推送双架构基础运行镜像（不可变版本标签、主版本滚动标签及 `:latest`）并生成 SPDX SBOM，再将当次不可变基础镜像坐标或 Digest 注入下游应用镜像构建；GitHub Release **发版产物**同步扩展纳入 `spring-boot-jar-shell-<version>.tar.gz` 以及两套基础运行镜像的 SPDX JSON SBOM，全部计入 `SHA256SUMS.txt`。

## 备选方案（Considered Options）

- **保留三层路径 `ghcr.io/atengk/deploy-templates/<name>` 或仅精简基础镜像坐标**：路径层级偏深，或导致全仓 Compose、Kubernetes 清单与流水线并存两套不一致的命名规则。
- **不在 GitHub Release 中附带基础运行镜像 SBOM，或发版时不锁定当次基础镜像**：削弱独立复用基础运行镜像团队的供应链溯源与构建确定性。

## 影响（Consequences）

- 全仓 Docker、Compose、Kubernetes、验证脚本与发版流水线统一迁移至简洁的 `ghcr.io/atengk/<镜像名>` 坐标，每次正式发版从基础运行镜像到下游应用镜像端到端确定可复现。
- `ci.yml` 路径过滤需将 `base-images/openjdk21-jre/**` 绑定至 Spring Boot 门禁、将 `base-images/nginx-unprivileged/**` 绑定至 Vue 3 门禁，确保基础运行镜像任何改动都会触发下游应用容器与编排联调回归。
