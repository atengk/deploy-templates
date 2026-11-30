---
status: accepted
---

# 导出脚本新增独立项目布局与专项实战指南体系

在 [ADR-0011](./0011-catalog-and-bundle-discoverability.md) 落地 [`catalog.json`](../../catalog.json) 与 [`scripts/export-template.sh`](../../scripts/export-template.sh) 后，模板检索与零漏拷问题已得到解决，但消费端接入仍存在两类高频摩擦：（1）默认导出保留仓库相对路径（如 `templates/<stack>/deploy/docker/<tier>/` 与 `context: ../../..`），单仓独立业务项目在落盘后仍需手工平铺文件并逐处删改 `app/` 与 `deploy/docker/<tier>/` 前缀；（2）消费端流水线接入、内网离线多架构镜像流转、Vue 3 纯静态对象存储（OSS/CDN）与二级子路径适配、以及 Kubernetes 外置 Secret 模板等跨载体需求缺乏统一收口指南。我们决定在保持默认行为向后兼容的前提下，做如下演进：

1. **双布局导出机制**：保留 `--layout repo` 作为 [`scripts/export-template.sh`](../../scripts/export-template.sh) 默认行为；新增显式可选的 `--layout project` 模式，对容器载体（`docker` / `compose`）自动扁平输出至目标目录、对 `.dockerignore` 去重并剥离仅属于本仓库的 `deploy/*` 排除规则、对 `Dockerfile` / `Dockerfile.artifact` / `compose.yaml` 执行确定性锚定路径改写（不触及 `/opt/app/*` 等容器内运行路径），并随包附带 `DEPLOY-README.md`（宿主机与 Kubernetes 载体则收敛至 `<target>/README.md`）。
2. **集中化跨载体进阶指南（`docs/guides/`）**：统一新增 [`ci-cd-github-actions.md`](../guides/ci-cd-github-actions.md)、[`ci-cd-gitlab-ci.md`](../guides/ci-cd-gitlab-ci.md)、[`airgapped-offline-images.md`](../guides/airgapped-offline-images.md) 与 [`static-oss-cdn-and-subpath.md`](../guides/static-oss-cdn-and-subpath.md)，纳入 [`catalog.json`](../../catalog.json) 的 `guides[]` 并由 [`scripts/verify-repo.sh`](../../scripts/verify-repo.sh) 自动校验目录覆盖与链接真实性。
3. **非绑定式 Kubernetes Secret 示例与各载体实操强化**：为 `spring-boot-jar/kubernetes/{production,hardened}` 增加 `secret.yaml.example`（不写入 `kustomization.yaml` `resources:`，防止误将占位凭据渲染进集群或触发安全扫描误报，仅通过 `kubeconform -strict` 独立验证 schema）。

## 备选方案（Considered Options）

- **默认改为扁平重写布局，取消 `--layout repo`**：虽然省去参数，但多模块仓库或需要二次核对原始拓扑的用户会丧失原样参照能力，也可能在自定义目录结构中引入非预期行为。因此坚持 `--layout repo` 默认原样保真、`--layout project` 显式启用。
- **直接将 `secret.yaml` 加入 `kustomization.yaml`**：会导致 `kubectl apply -k` 时把占位凭据直接覆盖至集群并阻断仓库级 `trivy config` 秘钥检查，不符合生产凭据带外注入原则，故采用 `.yaml.example` 命名并从 `kustomization.yaml` 剥离。

## 影响（Consequences）

- 单仓独立 Spring Boot 3 / Vue 3 项目使用 `--layout project` 导出后，容器构建与编排配置即可直接放于项目根目录开箱运行；同时原有 `--layout repo` 契约与 CI 行为 100% 保持兼容。
- 后续扩展新**技术栈**或新增跨载体指南文档时，除更新 `baseImages`/`stacks`/`templates` 外，所有 `docs/guides/*.md` 均需同步登记至 `catalog.json` `guides[]`，由 `verify-repo.sh` 统一守护一致性。
