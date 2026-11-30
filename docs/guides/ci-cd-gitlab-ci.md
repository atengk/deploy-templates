# 业务项目接入指南：GitLab CI 参考流水线

本指南提供面向企业内网或私有 GitLab（`.gitlab-ci.yml`）的参考实现，演示如何在外部业务仓库结合本库提供的 `Dockerfile.artifact`（**产物构建**）、自建**基础运行镜像**（如阿里云 ACR 或内网 Harbor），以及 Kubernetes / 宿主机发布载体完成完整闭环。

> [!TIP]
> 在无 Docker Daemon 的 Kubernetes GitLab Runner 节点上，也可将下方 `build_image` 阶段的 `docker build` 替换为 Kaniko（`/kaniko/executor --dockerfile Dockerfile.artifact`）实现纯用户态容器装配。

---

## 一、Spring Boot 3 业务项目 `.gitlab-ci.yml` 参考

```yaml
stages:
  - test
  - package
  - image
  - deploy

variables:
  MAVEN_OPTS: "-Dmaven.repo.local=$CI_PROJECT_DIR/.m2/repository"
  # 建议在国内或内网切换为同步后的阿里云 ACR 或企业 Harbor 不可变底座
  BASE_JRE_IMAGE: "registry.cn-chengdu.aliyuncs.com/atengk/openjdk21-jre:21-bookworm"
  APP_IMAGE: "$CI_REGISTRY_IMAGE:$CI_COMMIT_SHORT_SHA"

cache:
  key: "$CI_COMMIT_REF_SLUG-maven"
  paths:
    - .m2/repository

unit_test_and_jar:
  stage: package
  image: maven:3.9.9-eclipse-temurin-21-noble
  script:
    - mvn -B -ntp test
    - mvn -B -ntp -DskipTests package -Dapp.version="${CI_COMMIT_TAG:-$CI_COMMIT_SHORT_SHA}"
  artifacts:
    expire_in: 1 day
    paths:
      - target/app.jar

# 若为 Gradle 项目，可替换为：
# unit_test_and_jar:
#   stage: package
#   image: gradle:8.11-jdk21-noble
#   script:
#     - ./gradlew test bootJar --no-daemon
#     - cp "$(find build/libs -maxdepth 1 -type f -name '*.jar' ! -name '*-plain.jar' | head -n 1)" target/app.jar
#   artifacts:
#     expire_in: 1 day
#     paths:
#       - target/app.jar

build_image:
  stage: image
  needs: [unit_test_and_jar]
  image: docker:27-cli
  services:
    - docker:27-dind
  variables:
    DOCKER_TLS_CERTDIR: "/certs"
    DOCKER_BUILDKIT: "1"
  before_script:
    - echo "$CI_REGISTRY_PASSWORD" | docker login "$CI_REGISTRY" -u "$CI_REGISTRY_USER" --password-stdin
  script:
    - |
      docker build \
        -f Dockerfile.artifact \
        --build-arg "BASE_JRE_IMAGE=${BASE_JRE_IMAGE}" \
        --build-arg "JAR_PATH=target/app.jar" \
        -t "${APP_IMAGE}" \
        .
    - docker push "${APP_IMAGE}"

# 方式 A：发布至 Kubernetes（以 Kustomize 更新不可变标签为例）
deploy_k8s:
  stage: deploy
  needs: [build_image]
  when: manual
  image: bitnami/kubectl:1.30
  script:
    - cd deploy/kubernetes/hardened
    - kubectl set image -f deployment.yaml "spring-boot-jar=${APP_IMAGE}" --local -o yaml >/dev/null
    - |
      # 若镜像已写入 kustomization.yaml，可使用 kustomize edit set image：
      # kustomize edit set image "ghcr.io/atengk/spring-boot-jar=${APP_IMAGE}"
      kubectl apply -k .

# 方式 B：非容器场景直接原子发布至 Linux 宿主机（systemd 或免 root shell）
# deploy_host:
#   stage: deploy
#   needs: [unit_test_and_jar]
#   when: manual
#   image: alpine:3.20
#   before_script:
#     - apk add --no-cache openssh-client
#   script:
#     - scp target/app.jar "${DEPLOY_USER}@${TARGET_HOST}:/tmp/app-${CI_COMMIT_SHORT_SHA}.jar"
#     - ssh "${DEPLOY_USER}@${TARGET_HOST}" "bash \${HOME}/apps/spring-boot-jar/deploy/deploy.sh /tmp/app-${CI_COMMIT_SHORT_SHA}.jar ${CI_COMMIT_TAG:-$CI_COMMIT_SHORT_SHA}"
```

---

## 二、Vue 3 纯静态前端 `.gitlab-ci.yml` 参考

遵循**一次构建，运行时注入**原则：构建一次 `dist/`，可在任意多个目标集群与静态站点复用。

```yaml
stages:
  - build
  - image
  - deploy

variables:
  BASE_NGINX_IMAGE: "registry.cn-chengdu.aliyuncs.com/atengk/nginx-unprivileged:1.30-alpine"
  APP_IMAGE: "$CI_REGISTRY_IMAGE:$CI_COMMIT_SHORT_SHA"

build_dist:
  stage: build
  image: node:22-alpine
  cache:
    key: "$CI_COMMIT_REF_SLUG-pnpm"
    paths:
      - .pnpm-store
  before_script:
    - corepack enable
    - corepack prepare pnpm@11.21.0 --activate
    - pnpm config set store-dir .pnpm-store
  script:
    - pnpm install --frozen-lockfile
    - pnpm test
    - VITE_APP_VERSION="${CI_COMMIT_TAG:-$CI_COMMIT_SHORT_SHA}" pnpm build
  artifacts:
    expire_in: 1 day
    paths:
      - dist/

build_image:
  stage: image
  needs: [build_dist]
  image: docker:27-cli
  services:
    - docker:27-dind
  variables:
    DOCKER_TLS_CERTDIR: "/certs"
    DOCKER_BUILDKIT: "1"
  before_script:
    - echo "$CI_REGISTRY_PASSWORD" | docker login "$CI_REGISTRY" -u "$CI_REGISTRY_USER" --password-stdin
  script:
    - |
      docker build \
        -f Dockerfile.artifact \
        --build-arg "BASE_NGINX_IMAGE=${BASE_NGINX_IMAGE}" \
        --build-arg "DIST_DIR=dist" \
        -t "${APP_IMAGE}" \
        .
    - docker push "${APP_IMAGE}"
```

---

## 三、接入安全基线核对

1. **严禁明文凭据**：私有库密码、SSH 私钥、数据库连接串一律配置在 GitLab **CI/CD Variables（勾选 Protected & Masked）**，切勿写入 `.gitlab-ci.yml` 或代码库。
2. **锁定不可变标签与底座**：生产与企业加固阶段请为 `BASE_JRE_IMAGE` / `BASE_NGINX_IMAGE` 指定不可变语义版本标签或 `@sha256:...` Digest。
3. **检查上下文隔离**：务必将本库提供的 `Dockerfile.artifact.dockerignore` 放在 `Dockerfile.artifact` 同级目录，确保 `src/` 与 `node_modules/` 不会被卷入构建上下文。
