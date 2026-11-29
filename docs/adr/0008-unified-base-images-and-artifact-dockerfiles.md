---
status: accepted
---

# 全三级交付等级统一继承自建基础运行镜像并支持“源码构建 / 产物构建”双形态

随着 [ADR-0005](./0005-runtime-base-images-and-entrypoint-over-distroless.md) 引入双栈**基础运行镜像**（`openjdk21-jre` 与 `nginx-unprivileged`），原决策中仅在 `production` 与 `hardened` 使用自建基础镜像而 `quickstart` 仍直连官方镜像，同时仅支持容器内多阶段编译。这带来两个问题：一是同一**技术栈**内三个**交付等级**底座不统一（且 Vue 3 `quickstart` 单独监听 `80` 端口而其余等级为非特权 `8080`），二是企业级 CI/CD 流水线通常先在外部完成单测与构建产出 `app.jar` 或 `dist/`，再装配容器镜像，若缺少独立的产物装配入口，外部流水线需被迫重复安装 Maven/Node 或改写 `Dockerfile`。

我们决定对 [ADR-0005](./0005-runtime-base-images-and-entrypoint-over-distroless.md) 作出以下扩展与统一：

1. **全三级统一继承自建基础运行镜像**：Spring Boot 3 与 Vue 3 下的 `quickstart`、`production`、`hardened` 三个**交付等级**均统一基于对应的**基础运行镜像**（`ghcr.io/atengk/openjdk21-jre:21-bookworm` 与 `ghcr.io/atengk/nginx-unprivileged:1.30-alpine`）构建运行态，`quickstart` 仅保留配置层极简治理；Vue 3 `quickstart` 容器内端口统一收敛至非特权 `8080`（Kubernetes `Service` 仍对外提供 `80 -> http` 保持无感兼容）。同时将 `openjdk21-jre` 默认入口调整为 `ENTRYPOINT ["/usr/bin/tini", "--"]` 与 `CMD ["java", "-version"]`，增强基础镜像直接复用体验。
2. **双形态并存（`Dockerfile` + `Dockerfile.artifact`）**：每个 `deploy/docker/<tier>/` **独立等级副本**同时维护面向零前置环境一键构建的 `Dockerfile`（**源码构建**，默认入口）与接收预构建产物的 `Dockerfile.artifact`（**产物构建**，提供 `JAR_PATH` / `DIST_DIR` 可覆盖参数）。Spring Boot 3 `production` 与 `hardened` 的 `Dockerfile.artifact` 采用单底座双阶段（`FROM ${BASE_JRE_IMAGE} AS extractor` 解包 `jarmode=tools` 分层并收敛权限），全程零 Maven 依赖并守住同等安全基线。
3. **专属上下文隔离与 Compose 无缝切换**：利用 BuildKit 原生 `<Dockerfile>.dockerignore` 机制，为每份 `Dockerfile.artifact` 同目录配套白名单式 `Dockerfile.artifact.dockerignore`，避免与仓库根级 **源码构建** `.dockerignore` 冲突并彻底排除源码与 `node_modules`；全部 `compose.yaml` 通过 `dockerfile: deploy/docker/<tier>/${DOCKERFILE:-Dockerfile}` 单行参数支持一条命令切换产物构建。
4. **全量 CI 门禁覆盖与单一发版边界**：保持 [ADR-0007](./0007-flat-ghcr-coordinates-and-two-stage-release.md) 的标签触发单一发版治理不变，但在 `.github/workflows/verify.yml` 与 `scripts/verify-containers.sh` 中补全全部 14 份 `Dockerfile*` 的 Hadolint 静态检查及全部 6 份 **产物构建** 镜像与 Compose 切换黑盒实测。

## 备选方案（Considered Options）

- **保持 `quickstart` 直连官方镜像，不继承自建基础运行镜像**：省去首次本地或上游预建要求，但造成同技术栈底座分裂、端口不统一（`80` vs `8080`）以及时区/`tini`/用户行为在三级间不一致。
- **把默认 `Dockerfile` 改为产物构建、将源码构建降级为备选**：违背 [ADR-0001](./0001-self-contained-verifiable-templates.md) 下在空机器上一条 `docker compose up --build` 直接运行的开箱体验。
- **仅在文档中举例而不落地 `Dockerfile.artifact` 与 CI 验证**：参考片段很快会随目录、分层与端口演进出现静默漂移或构建上下文失效。
- **手工复制产物到临时目录再构建，不使用 `Dockerfile.artifact.dockerignore`**：操作繁琐，容易误把工程 `node_modules` 或 `.env` 卷入构建上下文。

## 影响（Consequences）

- 全仓容器与编排体系拥有统一的底座基线与非特权端口契约，无论团队偏好容器内 **源码构建** 还是 CI 前置编译后的 **产物构建**，均具备开箱即用、CI 持续实测保障的官方参考模板。
- 在首次使用或未连接公开 GHCR 包的离线环境中构建下游镜像前，需先构建一次 `base-images/*`（或完成一次标签正式发版并公开 GHCR 包）；全仓文档首页已同步补充明确指引。
