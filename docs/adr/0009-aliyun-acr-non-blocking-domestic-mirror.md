---
status: accepted
---

# 以 GHCR 为权威主源并接入阿里云 ACR 非阻断国内镜像源

在 [ADR-0007](./0007-flat-ghcr-coordinates-and-two-stage-release.md) 确立两级 GHCR 坐标与两阶段发版，以及 [ADR-0008](./0008-unified-base-images-and-artifact-dockerfiles.md) 将双技术栈全三级统一继承自建**基础运行镜像**后，国内用户直接拉取 `ghcr.io` 镜像仍可能受跨境网络限制。我们决定保持 `ghcr.io/atengk/<镜像名>` 作为全仓模板默认坐标与唯一权威主源（SSOT），同时在**发版流水线**中新增独立、配置驱动、非阻断的 `mirror-acr-images` 作业：在两阶段 GHCR 推送完成（且显式关闭 `provenance: false` 与 `sbom: false` 以兼容 ACR 个人版清单校验）后，利用 `crane copy` 与 `crane tag` 按不可变 Digest 零重编同步全部 4 个双架构镜像（`openjdk21-jre`、`nginx-unprivileged`、`spring-boot-jar`、`vue3-pnpm`）至阿里云 ACR 公开仓库（由仓库 Variables `ACR_REGISTRY`、`ACR_NAMESPACE` 与 Secrets `ACR_USERNAME`、`ACR_PASSWORD` 托管）。

## 备选方案（Considered Options）

- **将全仓默认镜像坐标改为阿里云 ACR，或在原有 Buildx 步骤中同时推送双目标仓库**：会使仓库模板与海外用户、Fork 仓库强绑定个人 ACR 实例域名，且跨境推流抖动会直接阻断主镜像发布或拖垮下游构建。
- **仅同步 2 个基础运行镜像，或仅靠文档引导手工构建**：同步全部 4 个镜像的流水线边际成本极低，完整双源同步可让国内用户免前置编译直接拉起全部参考应用与编排示例。

## 影响（Consequences）

- `mirror-acr-images` 与 `create-release` 并行执行并声明 `continue-on-error: true` 与最小只读权限 `contents: read`，未配置 ACR 变量或凭据时自动跳过，跨境网络异常仅输出告警而绝不阻塞 GHCR 发布与 GitHub Release **发版产物**交付。
- 全仓 6 份 Docker Compose 编排文件新增 `${APP_IMAGE:-ghcr.io/...}` 环境变量覆盖（默认行为保持 100% 向后兼容）；配合已有 `BASE_JRE_IMAGE`、`BASE_NGINX_IMAGE` 及 Kustomize `images:` 机制，国内用户无需修改模板源码即可一键切换阿里云 ACR 国内镜像源。
- 需确保阿里云 ACR 目标命名空间下对应 4 个镜像仓库为**公开（Public）**属性，以支撑国内用户免登录拉取。
- [可复用多载体门禁校验工作流](../../.github/workflows/verify.yml) 中的 `release-dryrun` 作业同步将 `mirror-acr-images` 的只读权限与非阻断依赖边界纳入静态检查。
