# 物理隔离 / 完全离线内网迁移指南（Air-gapped）

在金融、政企、工厂内网等**完全无外网访问权限**的节点上部署时，遵循 [ADR-0004](../adr/0004-tag-gated-release-and-artifact-split.md)，GitHub Release 本身仅提供体积轻量的离线应用构建产物与宿主机归档（不含数百 MB 的镜像归档）。本指南提供全仓库跨架构容器镜像与离线交付件的标准化内网搬运流程。

---

## 一、方案选型：纯宿主机离线包 vs 内网容器镜像

| 目标节点形态 | 推荐迁移路径 | 所需下载资源 |
| :--- | :--- | :--- |
| **Linux 虚机（`systemd` / `shell`）** | 直接搬运 GitHub Release 离线归档 | 从 Release 下载 `*-systemd-<ver>.tar.gz`、`*-shell-<ver>.tar.gz`、`SHA256SUMS.txt` |
| **有离线 Docker / K8s 的内网** | 外网节点按目标 CPU 架构拉取镜像打包 → 传入内网导入 Harbor 或本地运行 | 容器镜像（GHCR 或阿里云 ACR）+ `export-template.sh` 导出的 Compose / K8s 清单 |

---

## 二、外网中转机：按目标 CPU 架构导出与完整性校验

> [!IMPORTANT]
> **跨架构陷阱警示**：若外网中转机是 Apple Silicon / ARM64（如 Mac），而内网生产服务器是 `x86_64`（`linux/amd64`）——或相反，**必须**在 `docker pull` 时显式指定 `--platform`，否则导出的离线包在内网运行时会触发 `exec format error`！

### 1. 拉取并打包容器镜像（支持国内阿里云 ACR 或 GHCR）

```bash
# 按内网服务器真实 CPU 架构二选一：linux/amd64 或 linux/arm64
TARGET_PLATFORM="linux/amd64"
VERSION="0.2.0"
# 国内中转机推荐使用阿里云 ACR 加速拉取，海外节点可替换为 ghcr.io/atengk
SRC_REGISTRY="registry.cn-chengdu.aliyuncs.com/atengk"

IMAGES=(
  "${SRC_REGISTRY}/openjdk21-jre:${VERSION}"
  "${SRC_REGISTRY}/nginx-unprivileged:${VERSION}"
  "${SRC_REGISTRY}/spring-boot-jar:${VERSION}-hardened"
  "${SRC_REGISTRY}/vue3-pnpm:${VERSION}-hardened"
)

for img in "${IMAGES[@]}"; do
  docker pull --platform "${TARGET_PLATFORM}" "${img}"
done

# 一次性打包为单个压缩归档并生成校验和
mkdir -p offline-bundle
docker save "${IMAGES[@]}" | gzip > "offline-bundle/deploy-templates-images-${VERSION}-amd64.tar.gz"
(cd offline-bundle && sha256sum "deploy-templates-images-${VERSION}-amd64.tar.gz" > SHA256SUMS.txt)
```

> [!TIP]
> 若企业内网只需基于自建**基础运行镜像**构建内部业务应用，只需搬运 `openjdk21-jre` 与 `nginx-unprivileged` 两个底座镜像即可，业务 CI 直接基于内网 Harbor 地址使用 `Dockerfile.artifact` 装配业务 Jar / `dist/`。

### 2. 一并打包部署模板清单

```bash
bash scripts/export-template.sh --export spring-boot-jar/kubernetes/hardened --layout project --out offline-bundle/k8s-spring
bash scripts/export-template.sh --export vue3-pnpm/kubernetes/hardened --layout project --out offline-bundle/k8s-vue3
```

---

## 三、内网隔离区：校验、导入并推送至内网私有库

### 1. 传输至内网并校验哈希

```bash
cd offline-bundle
sha256sum -c SHA256SUMS.txt
```

### 2. 导入 Docker 镜像并重打标推入内网 Registry（如 Harbor）

```bash
docker load -i deploy-templates-images-0.2.0-amd64.tar.gz

INTERNAL_REG="harbor.internal.example.com/platform"
VERSION="0.2.0"
SRC_REGISTRY="registry.cn-chengdu.aliyuncs.com/atengk"

for name_tag in \
  "openjdk21-jre:${VERSION}" \
  "nginx-unprivileged:${VERSION}" \
  "spring-boot-jar:${VERSION}-hardened" \
  "vue3-pnpm:${VERSION}-hardened"; do
  docker tag "${SRC_REGISTRY}/${name_tag}" "${INTERNAL_REG}/${name_tag}"
  docker push "${INTERNAL_REG}/${name_tag}"
done
```

### 3. 更新 Kubernetes / Compose 指向内网私有库

- **Kubernetes**：编辑目标等级目录的 `kustomization.yaml` `images:` 块，将 `newName` 指向 `harbor.internal.example.com/platform/<镜像名>`，并固定 `newTag`（或内网 Harbor 生成的新 `digest`）。
- **Docker Compose**：在 `.env` 中配置 `APP_IMAGE=harbor.internal.example.com/platform/spring-boot-jar:0.2.0-hardened` 后执行 `docker compose up -d --no-build --wait`（或配置 `BASE_JRE_IMAGE` 使用内网底座搭配 `DOCKERFILE=Dockerfile.artifact` 本地装配）。
