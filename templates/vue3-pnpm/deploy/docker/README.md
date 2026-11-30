# Vue 3 Docker 部署载体说明

本目录提供 **Vue 3 + pnpm + Vite** **技术栈**在 Docker **部署载体**下的三级**独立等级副本**（`quickstart`、`production`、`hardened`）。全三级均统一继承自建 [`nginx-unprivileged`](../../../../base-images/nginx-unprivileged/README.md) **基础运行镜像**（统一监听非特权端口 `8080`），同时每个等级目录下并存两套构建定义：

- `Dockerfile`（默认，**源码构建**）：在容器构建阶段内运行 `pnpm install` + `pnpm build`，适合本地零 Node 环境一键构建。
- `Dockerfile.artifact` + `Dockerfile.artifact.dockerignore`（**产物构建**）：直接接收外部预先构建好的静态产物目录（默认 `app/dist`，可通过 `DIST_DIR` 覆盖），屏蔽 `node_modules` 与源码实现毫秒级装配。

> [!NOTE]
> **首次使用、国内网络或离线/私有环境提示**：若本地与私有镜像库尚无基础运行镜像，请先在仓库根目录执行 `bash base-images/nginx-unprivileged/build.sh` 预构建本地 `ghcr.io/atengk/nginx-unprivileged:1.30-alpine`；国内网络也可直接通过 `--build-arg BASE_NGINX_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/nginx-unprivileged:1.30-alpine` 切换阿里云 ACR 公开底座。
>
> **一键提取最小模板包**：如需将指定等级与构建形态的完整依赖（含 `.dockerignore`、`nginx.conf` 与 `docker-entrypoint.sh`）无遗漏导出至独立目录，请在仓库根目录执行 `bash scripts/export-template.sh --export vue3-pnpm/docker/<tier>/<source|artifact> --out <目标目录>`。

## 目录拓扑

```text
deploy/docker/
├── README.md                              # 本说明文档
├── quickstart/                            # 快速级：自建底座 + 非特权 8080 端口静态托管与 SPA 回退
│   ├── .dockerignore
│   ├── .env.example
│   ├── Dockerfile                         # 源码构建
│   ├── Dockerfile.artifact                # 产物构建（直接接收外部 dist/）
│   ├── Dockerfile.artifact.dockerignore   # 产物构建专属上下文忽略规则
│   └── nginx.conf
├── production/                            # 生产级：自建底座、分级缓存、安全头与运行时注入
│   ├── .dockerignore
│   ├── .env.example
│   ├── Dockerfile
│   ├── Dockerfile.artifact
│   ├── Dockerfile.artifact.dockerignore
│   ├── docker-entrypoint.sh
│   └── nginx.conf
└── hardened/                              # 企业加固级：自建底座、只读兼容、严格 CSP 与方法限制
    ├── .dockerignore
    ├── .env.example
    ├── Dockerfile
    ├── Dockerfile.artifact
    ├── Dockerfile.artifact.dockerignore
    ├── docker-entrypoint.sh
    └── nginx.conf
```

## 三级能力演进对比

| 能力维度 | `quickstart`（快速级） | `production`（生产级） | `hardened`（企业加固级） |
| :--- | :--- | :--- | :--- |
| **源码构建依赖与缓存** | `pnpm install` 基础安装 | `pnpm install --frozen-lockfile` + BuildKit Store 缓存挂载 | `pnpm install --frozen-lockfile` + BuildKit Store 缓存挂载 |
| **产物构建阶段** | 直接装配外部 `DIST_DIR`（默认 `app/dist`），零 Node 依赖 | 直接装配外部 `DIST_DIR` 与入口脚本，保留运行期配置注入 | 直接装配外部 `DIST_DIR`、入口脚本并收敛静态产物只读权限 |
| **多架构构建加速** | 源码构建采用 `--platform=$BUILDPLATFORM`；产物构建为纯静态文件装配 | 源码构建采用 `--platform=$BUILDPLATFORM`；产物构建为纯静态文件装配 | 源码构建采用 `--platform=$BUILDPLATFORM`；产物构建为纯静态文件装配 |
| **基础运行镜像** | 继承自建 [`nginx-unprivileged`](../../../../base-images/nginx-unprivileged/README.md)（`1.30-alpine`） | 继承自建 [`nginx-unprivileged`](../../../../base-images/nginx-unprivileged/README.md)（`1.30-alpine`） | 继承自建 [`nginx-unprivileged`](../../../../base-images/nginx-unprivileged/README.md)（`1.30-alpine`） |
| **运行用户与端口** | 非 root UID `101`，监听非特权端口 `8080` | 非 root UID `101`，监听非特权端口 `8080` | 非 root UID `101`，监听非特权端口 `8080`，静态资源与入口脚本全只读 |
| **一次构建，运行时注入** | 回退构建期环境变量 | 入口脚本校验 `/tmp` 可写、转义生成 `/tmp/app-runtime/config.js` 并前置执行 `nginx -t` | 入口脚本校验只读挂载、转义写入 `/tmp/app-runtime/config.js`、脱敏回显摘要并前置执行 `nginx -t` |
| **缓存治理与路由** | SPA History 回退 + `/healthz` | `assets/` 一年不可变缓存、`index.html` 与 `/config.js` 严格 `no-store` | `assets/` 一年不可变缓存、`index.html` 与 `/config.js` 严格 `no-store` |
| **安全响应头与方法约束** | 默认基础响应头 | 隐藏版本号、`X-Content-Type-Options`、`X-Frame-Options`、`Referrer-Policy` | 额外叠加严格 CSP、`Permissions-Policy`、COOP/CORP 与只读 HTTP 方法限制（非 GET/HEAD/OPTIONS 返回 405） |
| **只读根文件系统兼容** | 不适用 | 支持容器 `/tmp` 运行时配置隔离 | 全量 `*_temp_path` 与 `pid` 收口至 `/tmp/nginx/`，完全兼容 `--read-only` + `--cap-drop=ALL` |
| **容器健康检查** | 提供 `/healthz` 端点 | 内置 `HEALTHCHECK` 探测 `127.0.0.1:8080/healthz` | 内置 `HEALTHCHECK` 探测 `127.0.0.1:8080/healthz` |

## 国内镜像加速、基础运行镜像与产物目录参数

两套构建形态的上下文默认均为 `templates/vue3-pnpm/`（全三级直接继承自建 [`nginx-unprivileged`](../../../../base-images/nginx-unprivileged/README.md) 预置好的 `tzdata`、`Asia/Shanghai` 与 `/tmp` 目录结构）：

- **构建期参数**：
  - `BASE_IMAGE_REGISTRY`：仅**源码构建**使用，构建阶段 `node` 镜像仓库前缀，默认 `docker.io`。
  - `BASE_NGINX_IMAGE`：**全三级**与双形态共同使用，指定自建**基础运行镜像**，默认 `ghcr.io/atengk/nginx-unprivileged:1.30-alpine`。
  - `PNPM_REGISTRY`：仅**源码构建**使用，npm/pnpm 包仓库地址，默认 `https://registry.npmjs.org`（国内环境可替换为 `https://registry.npmmirror.com`）。
  - `APP_VERSION` / `VITE_APP_VERSION`：仅**源码构建**使用，构建期注入的版本号，默认 `0.0.0-dev`。
  - `DIST_DIR`：仅**产物构建**（`Dockerfile.artifact`）使用，指定外部预构建静态产物目录路径，默认 `app/dist`。
- **运行期时区覆盖**：容器启动时通过 `-e TZ=UTC` 即可动态切换容器内部时区。

## 本地构建与黑盒验证

请在 `templates/vue3-pnpm/` 目录（以同时包含 `app/` 与 `deploy/` 作为构建上下文）下执行以下操作。

### 1. 快速级（`quickstart`，源码构建与产物构建二选一）

```bash
cd templates/vue3-pnpm
# 方式 A：源码构建
docker build -f deploy/docker/quickstart/Dockerfile --build-arg APP_VERSION=1.0.0 -t ghcr.io/atengk/vue3-pnpm:quickstart .
# 方式 B：产物构建（需提前在 app/ 执行 pnpm build 产出 app/dist）
DOCKER_BUILDKIT=1 docker build -f deploy/docker/quickstart/Dockerfile.artifact --build-arg DIST_DIR=app/dist -t ghcr.io/atengk/vue3-pnpm:quickstart .

docker run --rm -d --name vue3-qs -p 8080:8080 ghcr.io/atengk/vue3-pnpm:quickstart

# 验证健康检查与 SPA 深层路由回退
curl -fsS http://127.0.0.1:8080/healthz
curl -fsS -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8080/orders/123
docker stop vue3-qs
```

### 2. 生产级（`production`）

```bash
cd templates/vue3-pnpm
# 方式 A：源码构建（如切换为产物构建将 -f 指向 Dockerfile.artifact 即可）
docker build -f deploy/docker/production/Dockerfile --build-arg APP_VERSION=1.0.0 -t ghcr.io/atengk/vue3-pnpm:production .
docker run --rm -d --name vue3-prod -p 8080:8080 \
  -e APP_TITLE="生产门户" \
  -e APP_ENV="production" \
  -e APP_API_BASE_URL="https://api.example.com" \
  ghcr.io/atengk/vue3-pnpm:production

# 验证健康端点、运行时配置注入与禁缓存头
curl -fsS http://127.0.0.1:8080/healthz
curl -fsS -D - http://127.0.0.1:8080/config.js
curl -fsS -I http://127.0.0.1:8080/index.html
docker stop vue3-prod
```

### 3. 企业加固级（`hardened`）

```bash
cd templates/vue3-pnpm
# 方式 A：源码构建（或使用 Dockerfile.artifact 装配预构建 dist/）
docker build -f deploy/docker/hardened/Dockerfile --build-arg APP_VERSION=1.0.0 -t ghcr.io/atengk/vue3-pnpm:hardened .

# 启用只读根文件系统、移除全部 Linux Capabilities、禁止提权并仅挂载 /tmp 为临时内存盘
docker run --rm -d --name vue3-hardened -p 8080:8080 \
  --read-only \
  --cap-drop=ALL \
  --security-opt=no-new-privileges:true \
  --tmpfs /tmp:rw,noexec,nosuid,nodev \
  -e APP_TITLE="企业加固门户" \
  -e APP_ENV="production" \
  -e APP_API_BASE_URL="https://api.example.com" \
  ghcr.io/atengk/vue3-pnpm:hardened

# 验证健康端点、安全响应头、CSP、运行时配置与非法方法拦截（405）
curl -fsS http://127.0.0.1:8080/healthz
curl -fsS -D - http://127.0.0.1:8080/config.js
curl -sS -o /dev/null -w "%{http_code}\n" -X POST http://127.0.0.1:8080/
docker stop vue3-hardened
```

### 4. 国内源构建与安全审计参考命令

```bash
# 使用国内源与阿里云 ACR 基础底座构建示例（请按实际可用镜像代理地址替换）
docker build -f deploy/docker/production/Dockerfile \
  --build-arg BASE_IMAGE_REGISTRY=docker.m.daocloud.io \
  --build-arg BASE_NGINX_IMAGE=registry.cn-chengdu.aliyuncs.com/atengk/nginx-unprivileged:1.30-alpine \
  --build-arg PNPM_REGISTRY=https://registry.npmmirror.com \
  -t vue3-pnpm:production .

# 或直接拉取阿里云 ACR 已同步应用参考镜像
docker pull registry.cn-chengdu.aliyuncs.com/atengk/vue3-pnpm:production

# Dockerfile 静态检查（覆盖源码构建与产物构建全部 6 份）与容器镜像漏洞扫描
hadolint \
  deploy/docker/quickstart/Dockerfile \
  deploy/docker/production/Dockerfile \
  deploy/docker/hardened/Dockerfile \
  deploy/docker/quickstart/Dockerfile.artifact \
  deploy/docker/production/Dockerfile.artifact \
  deploy/docker/hardened/Dockerfile.artifact
trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 ghcr.io/atengk/vue3-pnpm:hardened
```

## 迁移自有项目改造清单

将本模板应用至自有前端项目时，请按以下清单逐项核对改造：

1. **拷贝目标等级目录文件（推荐使用 `--layout project`）**：可执行 `bash scripts/export-template.sh --export vue3-pnpm/docker/<tier>/artifact --layout project --out <目标目录>` 一键生成平整化的独立项目配置；若手动拷贝，按目标安全基线将 `quickstart/`、`production/` 或 `hardened/` 中的全部文件拷贝至自有项目根目录，并将对应的 `.dockerignore` 或 `Dockerfile.artifact.dockerignore` 置于构建上下文。
2. **按需选择源码构建或产物构建**：若外部 CI 已先产出了 `dist/` 静态目录，直接使用 `Dockerfile.artifact`（通过 `--build-arg DIST_DIR=dist` 指定产物目录，并移除 `deploy/docker/<tier>/` 路径前缀）；若需容器内编译，沿用 `Dockerfile` 并移除 `app/` 与 `deploy/docker/<tier>/` 路径前缀（`--layout project` 导出模式已自动完成路径收敛）。
3. **对齐包管理器版本与基础运行镜像**：确认 `Dockerfile` 中安装的 `pnpm` 版本与自有项目 `package.json` 的 `packageManager` 及 `pnpm-lock.yaml` 版本一致，并按需将 `BASE_NGINX_IMAGE` 替换为内部仓库不可变坐标。
4. **接入运行时配置契约**：在自有项目 `index.html` 中先于主入口脚本引入 `<script src="/config.js"></script>`（若项目部署在二级子路径下，请改用相对路径 `<script src="./config.js"></script>` 并按子路径指南调整 Vite `base` 与 Nginx 前缀重写），在配置读取逻辑中优先读取 `window.__APP_CONFIG__`；若扩展了新的 `APP_*` 环境变量，同步补充进 `docker-entrypoint.sh` 的 `keys` 列表。
5. **同域 `/api/` 反代与 `hardened` 安全规则协同**：各 `nginx.conf` 已预留 `# location ^~ /api/` 反向代理注释块；如在 `hardened` 开启同域 `/api/` 代理或接口写入请求，**必须同步复核**：(a) `if ($request_method !~ ^(GET|HEAD)$)` 会拦截 `POST/PUT/DELETE` 返回 `405`，需将规则调整为允许业务写方法或仅限制 `location /` 静态资源；(b) 默认 `client_max_body_size 1m` 可能拦截文件上传，需按需调大；(c) 若浏览器直连独立 API 域名，请在 `hardened/nginx.conf` 各 `Content-Security-Policy` 头的 `connect-src` 中显式追加目标域名。
6. **核对只读静态资源与挂载要求**：使用 `hardened` 等级部署时，务必确保容器启动配置为容器提供可写的 `/tmp` 临时挂载，且应用本身不尝试向 `/usr/share/nginx/html` 或 `/etc/nginx` 写入运行期文件。

## 进阶场景指南

- 二级子路径（Sub-path）适配方案：[对象存储 OSS/CDN 与二级子路径指南](../../../../docs/guides/static-oss-cdn-and-subpath.md)
- GitHub Actions / GitLab CI 接入示例：[GitHub Actions 接入指南](../../../../docs/guides/ci-cd-github-actions.md)、[GitLab CI 接入指南](../../../../docs/guides/ci-cd-gitlab-ci.md)
- 无外网内网机器双架构镜像迁移：[内网离线镜像导出导入指南](../../../../docs/guides/airgapped-offline-images.md)
