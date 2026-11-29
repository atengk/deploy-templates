---
status: accepted
---

# 仅为后端技术栈引入 Shell 脚本托管部署载体并沿用三级独立副本

在无 `root` 权限、无 `systemd` 守护进程或受限普通用户账号的 Linux 宿主机上，`systemd` 托管载体无法直接落地。我们在 [ADR-0003](./0003-topology-and-independent-tiers.md) 的拓扑基础上，为 `spring-boot-jar` 新增第五类**部署载体**——**Shell 脚本托管（`shell`）**（`templates/spring-boot-jar/deploy/shell/`），继续沿用 `quickstart`、`production`、`hardened` 三档**独立等级副本**组织方式。同时我们决定不为 `vue3-pnpm` 新增 `deploy/shell/` 目录：纯静态 SPA 无常驻应用进程，且 `vue3-pnpm/deploy/systemd/` 本身不含 `.service` 单元，已完全由纯 Shell 发布、回滚与健康检查脚本驱动。

## 备选方案（Considered Options）

- **双技术栈强行对称，为 `vue3-pnpm` 另建 `deploy/shell/`（用户态 `nginx -p` 或纯目录发布）**：矩阵表观对称，但与现有 `vue3-pnpm/deploy/systemd/` 的原子目录发布与运行时配置注入脚本高度重复，增加维护漂移成本。
- **不拆分三档交付等级，仅提供单套通用启停脚本**：破坏全仓统一的三级交付等级导航心智，难以在极简启停与企业级审计加固之间取得平衡。

## 影响（Consequences）

- 后端技术栈完整覆盖容器、编排、`systemd` 托管与无 `systemd` 免 `root` 的 Shell 脚本托管全场景；总览矩阵中 `vue3-pnpm` 的 `shell` 列明确标注无常驻进程、沿用现有静态发布载体。
- `scripts/verify-host.sh` 与发版打包链路需扩展覆盖 `spring-boot-jar/deploy/shell/` 的自动化验证与交付。
