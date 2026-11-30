# Vue 3 纯静态托管进阶指南：OSS / CDN、无 `root` 用户态 Nginx 与子路径部署

本指南补充 Vue 3 纯静态 SPA 模板在三种常见边缘场景下的落地规范：**对象存储 + CDN 托管**、**无 `root` / 无 `systemd` 宿主机用户态 Nginx 运行**，以及**非根路径（`sub_path`）挂载**。

---

## 一、对象存储（OSS / COS / S3）+ CDN 纯静态托管

本仓库每次正式发版均在 GitHub Release 提供 `vue3-pnpm-dist-<version>.tar.gz`（可直接作为纯静态资产上传至任意对象存储与 CDN）。

### 1. 强制缓存分层策略（关键防白屏）

必须区分“带内容哈希构建产物”与“入口及动态配置脚本”，否则新版本上线后用户浏览器可能缓存旧 `index.html` 导致引用的旧 JS/CSS 哈希文件 `404`：

| 对象路径模式 | `Cache-Control` 推荐策略 | 说明 |
| :--- | :--- | :--- |
| `/index.html` | `no-store, no-cache, must-revalidate` | 每次访问均回源/校验最新入口版本 |
| `/config.js` | `no-store, no-cache, must-revalidate` | 确保运行期配置变更即时对客户端生效 |
| `/assets/*` | `public, max-age=31536000, immutable` | 带 Vite 内容哈希，永久安全强缓存 |

### 2. 运行期配置 `/config.js` 注入与 SPA History 回退

- **生成 `/config.js`**：OSS / CDN 场景下没有容器 `docker-entrypoint.sh` 与宿主机 `deploy.sh`，请在发布流水线上传 `dist/` 前同步生成或覆写 `dist/config.js`（保持与 `window.__APP_CONFIG__` 契约一致）：
  ```javascript
  window.__APP_CONFIG__ = {
    APP_TITLE: "生产门户",
    APP_VERSION: "v0.2.0",
    APP_ENV: "production",
    APP_API_BASE_URL: "https://api.example.com"
  };
  ```
- **SPA History 路由回退**：在 OSS 静态网站托管或 CDN 回源规则中，配置 **默认首页为 `index.html`**，并将 **404 错误页重定向至 `/index.html` 且返回 HTTP 状态码 `200`**（若返回 `404` 状态码将影响前端监控与 SEO 判定）。
- **独立域名安全头与 CORS**：若接口处于不同域名，需在后端网关或 CDN 响应头设置精准白名单 `Access-Control-Allow-Origin`（切勿使用 `*` 搭配凭证），并在 CDN 侧下发 `X-Content-Type-Options: nosniff` 与 `X-Frame-Options: DENY`。

---

## 二、无 `root` / 无 `systemd` 宿主机运行用户态 Nginx

遵照 [ADR-0006](../adr/0006-shell-target-for-non-systemd-backend-hosts.md)，纯静态 SPA 无常驻 Node.js 进程，因此未另建 `shell` 目录。但若你的 Linux 主机**既无 `root` 权限也无 `systemd`**，可利用普通用户编译或预置的 Nginx 二进制（`nginx -p`）直接复用 [`templates/vue3-pnpm/deploy/systemd/`](../../templates/vue3-pnpm/deploy/systemd/README.md) 的原子发布脚本：

### 1. 适配点清单

1. **改用非特权端口（`> 1024`）**：将站点 `nginx.conf` 中的 `listen 80;` 改为 `listen 8080;`（或由前置网关转发），避免绑定 1024 以下特权端口被内核拒绝。
2. **准备用户态主配置与工作目录**（收口于 `${HOME}/apps/vue3-nginx`）：
   ```bash
   mkdir -p "${HOME}/apps/vue3-nginx"/{conf.d,logs,tmp}
   ```
   创建 `${HOME}/apps/vue3-nginx/nginx.conf`，将 `pid` 与 `*_temp_path` 全部指向 `${HOME}/apps/vue3-nginx/tmp/`，并 `include conf.d/*.conf;`；站点配置中将 `root` 改为 `${HOME}/apps/vue3-pnpm/current`。
3. **复用 `deploy.sh` / `rollback.sh` 接缝变量执行零 `root` 发布**：
   ```bash
   export DEPLOY_ROOT="${HOME}/apps/vue3-pnpm"
   export ENV_FILE="${HOME}/apps/vue3-pnpm/app.env"
   export NGINX_TEST_CMD="nginx -t -p ${HOME}/apps/vue3-nginx -c ${HOME}/apps/vue3-nginx/nginx.conf"
   export NGINX_RELOAD_CMD="nginx -s reload -p ${HOME}/apps/vue3-nginx -c ${HOME}/apps/vue3-nginx/nginx.conf"
   export HEALTHCHECK_URL="http://127.0.0.1:8080/healthz"

   bash templates/vue3-pnpm/deploy/systemd/hardened/deploy.sh v0.2.0 ./dist
   ```
4. **用户态日志轮转（`logrotate -s`）**：无 `root` 时可在普通用户 `crontab` 定期执行 `logrotate -s "${HOME}/apps/vue3-nginx/logrotate.state" "${HOME}/apps/vue3-nginx/logrotate.conf"`，搭配 `postrotate` 发送 `kill -USR1 "$(cat ${HOME}/apps/vue3-nginx/tmp/nginx.pid)"` 切分用户态 Nginx 日志。

---

## 三、非根路径（子路径 `sub_path`，如 `/portal/`）部署改造清单

当多个前端站点共享同一个域名或网关前缀（例如统一挂在 `https://example.com/portal/` 下）时，需同步改造构建、路由与 Nginx 四处配置：

1. **构建期配置 `vite.config.ts`**：设置 `base: '/portal/'`（建议结合构建变量 `process.env.VITE_BASE_PATH || '/'`）。
2. **入口页 `index.html`**：将 `<script src="/config.js"></script>` 改为相对路径或随子路径前缀挂载（如 `<script src="./config.js"></script>` 或 Vite 模板变量注入 `%VITE_BASE_PATH%config.js`，同时注意多级路由页面使用 `./` 会相对当前 URL 路径解析，因此子路径部署强烈建议统一写明固定前缀 `/portal/config.js`）。
3. **Vue Router `src/router/index.ts`**：将 `createWebHistory()` 显式传参为 `createWebHistory(import.meta.env.BASE_URL)`，使路由自动感知子路径前缀。
4. **调整 `nginx.conf` 映射（采用 `alias` 而非 `root`）**：
   ```nginx
   location = /portal/config.js {
     alias /tmp/app-runtime/config.js;
     default_type application/javascript;
     add_header Cache-Control "no-store, no-cache, must-revalidate" always;
   }

   location ^~ /portal/assets/ {
     alias /usr/share/nginx/html/assets/;
     expires 1y;
     add_header Cache-Control "public, max-age=31536000, immutable" always;
     try_files $uri =404;
   }

   location ^~ /portal/ {
     alias /usr/share/nginx/html/;
     index index.html;
     try_files $uri $uri/ /portal/index.html;
   }
   ```
   > [!NOTE]
   > 若前端接入 Kubernetes，记得同步将 `Ingress` `rules[].http.paths[].path` 调整为 `/portal`（并保持健康检查端点 `/healthz` 独立暴露于根路径供 `startupProbe` / `readinessProbe` 探测）。
