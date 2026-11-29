---
status: accepted
---

# 发版流水线采用“单次宿主机预构建 + 产物构建装配”消除并发限流

在 `v0.2.0` 首次正式发版过程中，`publish-app-images` 阶段的三个 Spring Boot 3 **交付等级**（`quickstart`、`production`、`hardened`）并发在容器内执行 **源码构建**（`mvn dependency:go-offline`），同时向 Maven Central 发起高频依赖拉取并触发 `429 Too Many Requests` 外部限流；此外，随后的 `create-release` 阶段又会再次配置 JDK 与 Node 工具链重复编译一份完全相同的 **发版产物**。我们决定基于 [ADR-0008](./0008-unified-base-images-and-artifact-dockerfiles.md) 提供的 `Dockerfile.artifact` 能力，在**发版流水线**第一阶段引入与 `publish-base-images` 并行的 `build-app-artifacts` 作业：利用 GitHub Actions Runner 内置 Maven / pnpm 缓存一次性运行 `scripts/package-release.sh` 编译产出注入精确版本号的 `app.jar`、`dist/` 与 5 份离线交付归档；第二阶段 `publish-app-images` 全部 6 个矩阵统一改用 **产物构建**（`Dockerfile.artifact`）零外部包仓库访问装配双架构镜像；第三阶段 `create-release` 直接下载合流离线归档与 4 份 SBOM 生成 `SHA256SUMS.txt` 并发布。

## 备选方案（Considered Options）

- **在 `publish-app-images` 中设置 `max-parallel: 1` 或注入外部 Maven 镜像**：仍会串行耗时且在容器与 `create-release` 之间重复编译双技术栈应用，且多一层外部镜像源可靠性依赖。
- **保留容器内源码构建仅增加命令重试**：仍会在多个并行容器间重复下载依赖、拉长 QEMU/多架构构建耗时，未能实现二进制产物在镜像与离线包之间同源复用。

## 影响（Consequences）

- 正式发版全流程实现“一次编译、全载体同源装配”，GitHub Release 离线归档、宿主机交付件与 6 份应用容器镜像严格共享同一次构建产物，第二阶段镜像装配彻底摆脱 Maven Central、npm/pnpm 及上游构建镜像（`maven` / `node`）限流波动。
- [可复用多载体门禁校验工作流](../../.github/workflows/verify.yml) 中的 `release-dryrun` 作业同步强制断言 `publish-app-images` 全部采用 `Dockerfile.artifact`，防止后续演进无意退回并发容器内源码编译。
