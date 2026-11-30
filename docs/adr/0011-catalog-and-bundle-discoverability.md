---
status: accepted
---

# 引入根目录 `catalog.json` 与保真导出脚本提升人机可发现性

随着仓库覆盖多**技术栈**、五类**部署载体**、三级**交付等级**与**源码构建**/**产物构建**双形态（文件总数已逾 200 个），且存在合理的共享上下文跨目录复用（如 [ADR-0003](./0003-topology-and-independent-tiers.md) 中 `compose.yaml` 复用同等级 `docker/<tier>/Dockerfile` 与入口脚本），人工开发者与外部 AI Agent 直接从文件树定位目标组合并完整复制全部依赖文件存在较高的检索成本与漏拷风险。我们决定在不破坏现有共享目录拓扑的前提下，建立统一的可发现性架构：在仓库根目录维护零第三方依赖的单一真相源清单 [`catalog.json`](../../catalog.json)，显式声明全部**基础运行镜像**、**技术栈**、场景速查入口以及每个组合的**最小模板包**精确文件列表与迁移改造点；同时提供纯标准库驱动的只读检索与保真导出脚本 [`scripts/export-template.sh`](../../scripts/export-template.sh)，并将 `catalog.json` 的全路径真实性与覆盖完整性纳入 [`scripts/verify-repo.sh`](../../scripts/verify-repo.sh) 与 [可复用多载体门禁校验工作流](../../.github/workflows/verify.yml) 自动化门禁。

## 备选方案（Considered Options）

- **在 `compose/<tier>/` 下冗余复制 `Dockerfile` 与入口脚本，取消共享拓扑**：消除跨目录引用，但违背 [ADR-0003](./0003-topology-and-independent-tiers.md) 并造成同等级容器定义双份维护漂移。
- **使用脚本在导出时自动正则重写 `Dockerfile` / `compose.yaml` 路径**：省去少量手工路径调整，但下游业务仓库目录千差万别，盲目正则改写极易破坏多模块工程或自定义路径，不如“原样保真导出 + 精准输出改造点清单”稳健通用。

## 影响（Consequences）

- 人类开发者可通过 [`README.md`](../../README.md) 首屏“30 秒场景选型表”或 `bash scripts/export-template.sh --list/--export` 一跳定位并带走完整无遗漏模板文件；AI Agent 可通过双轨增强后的 [`AGENTS.md`](../../AGENTS.md) 与根目录 `catalog.json` 实现零幻觉精确检索。
- 未来新增任何**技术栈**、**部署载体**或新增关键模板文件时，必须同步注册至 `catalog.json`，否则 `verify-repo.sh` 的覆盖完整性门禁将主动拦截，确保文档、清单与仓库实际文件长期同步。
