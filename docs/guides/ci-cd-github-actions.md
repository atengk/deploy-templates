# 业务项目接入指南：GitHub Actions CI/CD 参考流水线

本指南面向将本仓库**最小模板包**引入自有业务项目的团队，演示如何在外部业务仓库中复用本库的 `Dockerfile.artifact`（**产物构建**）与自建**基础运行镜像**（GHCR 或阿里云 ACR），完成“单测编译产物 → 零工具链快速装配容器镜像 → 安全扫描 → 更新 Kubernetes / 发布至宿主机”的端到端自动化流程。

> [!NOTE]
> 以下示例适用于通过 `bash scripts/export-template.sh --export <ID> --layout project --out <业务项目目录>` 落盘至业务仓库根目录后的标准项目布局。

---

## 一、Spring Boot 3 业务项目参考流水线（Maven / Gradle）

适用场景：先在 GitHub Actions Runner 宿主机执行单测与打包（产出 `target/app.jar` 或 `build/libs/app.jar`），再利用 `Dockerfile.artifact` 秒级装配生产/企业加固级镜像，避免容器内重复下载 Maven/Gradle 依赖。

```yaml
name: Build & Deploy Spring Boot Service

on:
  push:
    branches: [main]
    tags: ['v*.*.*']

permissions:
  contents: read
  packages: write

env:
  IMAGE_NAME: ${{ secrets.REGISTRY_HOST || 'ghcr.io' }}/${{ github.repository_owner }}/my-spring-service
  # 国内或企业私有底座建议锁定不可变版本号或 Digest
  BASE_JRE_IMAGE: ghcr.io/atengk/openjdk21-jre:21-bookworm

jobs:
  build-and-push:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4

      - name: 配置 JDK 21 与依赖缓存
        uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '21'
          cache: maven # 若使用 Gradle 请改为 gradle

      # 1. 运行单测并打包可执行 Jar（Maven 与 Gradle 二选一）
      - name: Maven 测试与打包
        run: |
          mvn -B -ntp test
          mvn -B -ntp -DskipTests package -Dapp.version=${{ github.ref_name }}

      # 若业务项目使用 Gradle，请替换为以下步骤并确保 build.gradle 配置 archiveFileName = 'app.jar'（或动态传入 JAR_PATH）：
      # - name: Gradle 测试与打包
      #   run: |
      #     ./gradlew test bootJar --no-daemon
      #     JAR_FILE="$(find build/libs -maxdepth 1 -type f -name '*.jar' ! -name '*-plain.jar' | head -n 1)"
      #     echo "JAR_PATH=${JAR_FILE}" >> "${GITHUB_ENV}"

      - name: 登录目标容器镜像仓库
        uses: docker/login-action@v3
        with:
          registry: ${{ secrets.REGISTRY_HOST || 'ghcr.io' }}
          username: ${{ secrets.REGISTRY_USERNAME || github.actor }}
          password: ${{ secrets.REGISTRY_PASSWORD || secrets.GITHUB_TOKEN }}

      - name: 配置 Docker Buildx
        uses: docker/setup-buildx-action@v3

      - name: 使用 Dockerfile.artifact 零 Maven 依赖装配并推送镜像
        id: build
        uses: docker/build-push-action@v6
        with:
          context: .
          file: Dockerfile.artifact
          platforms: linux/amd64
          push: true
          provenance: false
          sbom: false
          tags: |
            ${{ env.IMAGE_NAME }}:${{ github.sha }}
            ${{ env.IMAGE_NAME }}:${{ github.ref_name }}
          build-args: |
            BASE_JRE_IMAGE=${{ env.BASE_JRE_IMAGE }}
            JAR_PATH=target/app.jar

      - name: 安装并执行 Trivy 严重漏洞阻断扫描
        uses: aquasecurity/setup-trivy@v0.3.1
      - run: |
          trivy image --ignore-unfixed --severity CRITICAL --exit-code 1 \
            "${{ env.IMAGE_NAME }}@${{ steps.build.outputs.digest }}"
```

---

## 二、Vue 3 纯静态前端参考流水线（`pnpm`）

遵循**一次构建，运行时注入**契约：CI 阶段只构建一份通用静态 `dist/` 并装配至 `nginx-unprivileged`，各目标集群通过环境变量或 `ConfigMap` 注入差异化配置，无需分环境重复编译。

```yaml
name: Build & Deploy Vue 3 Frontend

on:
  push:
    branches: [main]
    tags: ['v*.*.*']

permissions:
  contents: read
  packages: write

env:
  IMAGE_NAME: ${{ secrets.REGISTRY_HOST || 'ghcr.io' }}/${{ github.repository_owner }}/my-vue-web
  BASE_NGINX_IMAGE: ghcr.io/atengk/nginx-unprivileged:1.30-alpine

jobs:
  build-and-push:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4

      - uses: pnpm/action-setup@v4
        with:
          version: 11.21.0

      - uses: actions/setup-node@v4
        with:
          node-version: '22'
          cache: pnpm

      - name: 锁文件安装、单元测试与 Vite 打包
        env:
          VITE_APP_VERSION: ${{ github.ref_name }}
        run: |
          pnpm install --frozen-lockfile
          pnpm test
          pnpm build

      - uses: docker/login-action@v3
        with:
          registry: ${{ secrets.REGISTRY_HOST || 'ghcr.io' }}
          username: ${{ secrets.REGISTRY_USERNAME || github.actor }}
          password: ${{ secrets.REGISTRY_PASSWORD || secrets.GITHUB_TOKEN }}

      - uses: docker/setup-buildx-action@v3

      - name: 使用 Dockerfile.artifact 零 Node 依赖装配生产静态容器
        id: build
        uses: docker/build-push-action@v6
        with:
          context: .
          file: Dockerfile.artifact
          platforms: linux/amd64
          push: true
          provenance: false
          sbom: false
          tags: |
            ${{ env.IMAGE_NAME }}:${{ github.sha }}
            ${{ env.IMAGE_NAME }}:${{ github.ref_name }}
          build-args: |
            BASE_NGINX_IMAGE=${{ env.BASE_NGINX_IMAGE }}
            DIST_DIR=dist

      - uses: aquasecurity/setup-trivy@v0.3.1
      - run: |
          trivy image --ignore-unfixed --severity CRITICAL --exit-code 1 \
            "${{ env.IMAGE_NAME }}@${{ steps.build.outputs.digest }}"
```

---

## 三、下游发布联动模式

### 1. 联动 Kubernetes（Kustomize 锁定不可变 Digest）

在 GitOps 部署仓库或同仓 `k8s/` 目录中，利用上一步输出的 `${{ steps.build.outputs.digest }}` 直接更新 `kustomization.yaml`（以 `hardened` 为例，严禁在生产环境使用浮动标签）：

```bash
kubectl kustomize --help >/dev/null
# 若已安装 kustomize CLI，可执行一行锁定不可变 Digest：
kustomize edit set image "ghcr.io/atengk/spring-boot-jar=${IMAGE_NAME}@${IMAGE_DIGEST}"
kubectl apply -k ./kubernetes/hardened
```

### 2. 联动 Linux 宿主机（`systemd` / `shell` 原子发布）

若目标为传统 Linux 虚机而非容器集群，直接将上一步打包出的 `target/app.jar`（或 `dist/` 归档）通过 `scp` 传至目标节点并调用本模板提供的 `deploy.sh` 即可完成原子软链切换、健康探针检查与失败自动回滚：

```bash
# Spring Boot 3（systemd 托管）
scp target/app.jar "${SSH_USER}@${TARGET_HOST}:/tmp/app-${GITHUB_SHA}.jar"
ssh "${SSH_USER}@${TARGET_HOST}" "sudo bash /opt/spring-boot-jar/deploy/deploy.sh /tmp/app-${GITHUB_SHA}.jar ${GITHUB_REF_NAME}"

# Spring Boot 3（免 root shell 脚本托管）
ssh "${SSH_USER}@${TARGET_HOST}" "bash \${HOME}/apps/spring-boot-jar/deploy/deploy.sh /tmp/app-${GITHUB_SHA}.jar ${GITHUB_REF_NAME}"
```
