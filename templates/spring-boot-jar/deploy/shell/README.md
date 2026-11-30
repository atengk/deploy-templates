# Spring Boot 3 Shell 脚本托管（`shell`）部署载体

本目录提供 Spring Boot 3 可执行 Jar 在 **Shell 脚本托管（`shell`）** **部署载体**下的三级**独立等级副本**：`quickstart`、`production`、`hardened`，专用于**无 `systemd` 守护进程、无 `root` 权限或受限普通账号**的 Linux 宿主机场景（例如传统物理机、跳板隔离区、受限容器或普通应用用户目录）。各等级均严格遵循**单应用交付**边界，支持直接拷贝单一等级目录独立落地。

## 目录结构与单根目录契约

```text
templates/spring-boot-jar/deploy/shell/
├── README.md                  # 单根目录契约、三级对比、启停发布回滚与 logrotate 参考
├── quickstart/                # 快速级：极简单入口启停与单端口健康探测
│   ├── app.env.example
│   ├── app.sh
│   └── healthcheck.sh
├── production/                # 生产级：防双启锁、4 层 JVM 参数、原子发布回滚与线程抓栈
│   ├── app.env.example
│   ├── app.sh
│   ├── deploy.sh
│   ├── rollback.sh
│   ├── healthcheck.sh
│   └── nginx.conf
└── hardened/                  # 企业加固级：禁 root、严格配置权限、只读产物、禁 JDWP 与失败自动回滚
    ├── app.env.example
    ├── app.sh
    ├── deploy.sh
    ├── rollback.sh
    ├── healthcheck.sh
    └── nginx.conf
```

所有脚本全程无需 `sudo` 与 `/opt`、`/etc` 系统目录写入权限，默认收口在当前用户下的**单根目录**：

```text
${APP_HOME}（默认：${HOME}/apps/spring-boot-jar，可通过 APP_HOME 环境变量覆盖）
├── config/app.env             # 运行时环境配置文件（不入库）
├── releases/<version>/app.jar # 不可变版本目录
├── current -> releases/...    # 原子切换软链接
├── run/app.pid                # 托管进程 PID 文件与并发锁
├── logs/console.log           # 标准流日志、GC 滚动日志与 OOM Dump
├── tmp/                       # JVM 临时目录与 Tomcat 工作目录
├── data/                      # 应用局部持久化数据目录
└── deploy-history.log         # hardened 发布与自动回滚审计日志
```

## 三级交付等级对比

| 能力维度 | `quickstart`（快速级） | `production`（生产级） | `hardened`（企业加固级） |
| :--- | :--- | :--- | :--- |
| **控制入口与脚本** | `app.sh`（`start\|stop\|restart\|status`）、`healthcheck.sh` | 增加 `dump`、`deploy.sh`、`rollback.sh`、`nginx.conf` | 全部脚本叠加加固门禁与发布审计日志 |
| **运行身份与权限收敛** | 当前普通用户，默认目录 `0755` | 普通用户、`releases/<ver>/app.jar` 设为 `0640` | **严禁 `root` 运行**、`umask 0027`、`app.jar` 只读 `0440`、强校验 `app.env` 权限 |
| **防双启与误杀保护** | 基础 `kill -0` PID 检查 | `flock`（或原子目录锁）防并发双启 + `/proc/<pid>/cmdline` 进程命令行核验 | 同 `production` |
| **JVM 参数与调试治理** | 单环境变量 `JAVA_OPTS` | 与容器同源的 4 层参数（`DEFAULT_JVM_OPTS` / `JAVA_AGENT_OPTS` / `JAVA_OPTS` / `APP_OPTS`）、GC/OOM 开关、可选 `DEBUG_ENABLED` | **彻底移除 JDWP 调试分支**，启动命令行敏感键名不区分大小写脱敏回显 |
| **端口与网卡绑定** | 单端口 `8080` 提供业务与 `/actuator/health` | 业务 `8080` 与管理端口 `8081` 隔离，可选前置 Nginx 屏蔽 `/actuator` | 默认绑定回环网卡 `127.0.0.1:8080/8081`，Nginx 叠加严格 CSP 与方法拦截 |
| **原子发布与自动回滚** | 直接运行 `current/app.jar` 或 `APP_HOME/app.jar` | `releases/<version>` + `current` 软链原子发布与 `rollback.sh` 一键回滚 | 发布后探针失败**自动回滚**至上一版本、重启复原并写入 `deploy-history.log` |
| **日志轮转治理** | 输出重定向 `logs/console.log` | 启动前按 `CONSOLE_LOG_MAX_MB`（50MB）自动轮转 `console.log` 并保留历史归档 | 启动前自动轮转 `console.log` + 文件型滚动 GC 日志（5×20MB）与 OOM Dump |

## 免 `root` 初始化、发布、运维与回滚

### 1. 构建可执行 Jar 与初始化单根目录

```bash
# 在有 Maven 节点编译构建可执行 Jar（也可直接从 GitHub Release 下载离线 spring-boot-jar-shell-<version>.tar.gz）
mvn -f templates/spring-boot-jar/app/pom.xml -DskipTests package -Dapp.version=v1.0.0

# 在普通用户目录下创建运行目录并初始化受控配置（全程无需 sudo）
mkdir -p "${HOME}/apps/spring-boot-jar/config"
cp templates/spring-boot-jar/deploy/shell/hardened/app.env.example "${HOME}/apps/spring-boot-jar/config/app.env"
chmod 0600 "${HOME}/apps/spring-boot-jar/config/app.env"
```

> [!IMPORTANT]
> **企业加固级（`hardened`）强权限约束**：`app.env` 若在 Linux 下对组外其他用户开放读/写权限（例如 `0644`），`app.sh` 与 `deploy.sh` 将主动拒绝执行，请务必保持 `0600` 或 `0640` 权限。

### 2. 首次发布、日常启停、抓栈与一键回滚

```bash
# 1. 首次发布 v1.0.0（原子入库、切换 current 软链、启动 JVM 并执行 readiness 探针）
bash templates/spring-boot-jar/deploy/shell/hardened/deploy.sh \
  templates/spring-boot-jar/app/target/app.jar v1.0.0

# 2. 查看运行状态、手动健康检查与触发在线线程抓栈（SIGQUIT 输出至 console.log）
bash templates/spring-boot-jar/deploy/shell/hardened/app.sh status
bash templates/spring-boot-jar/deploy/shell/hardened/healthcheck.sh
bash templates/spring-boot-jar/deploy/shell/hardened/app.sh dump

# 3. 二次升级 v1.1.0，若异常可一键回滚至上一版本或指定历史版本
bash templates/spring-boot-jar/deploy/shell/hardened/deploy.sh \
  templates/spring-boot-jar/app/target/app.jar v1.1.0
bash templates/spring-boot-jar/deploy/shell/hardened/rollback.sh --list
bash templates/spring-boot-jar/deploy/shell/hardened/rollback.sh
# bash templates/spring-boot-jar/deploy/shell/hardened/rollback.sh v1.0.0

# 4. 优雅停止或重启应用（SIGTERM 最长等待 STOP_TIMEOUT=30s）
bash templates/spring-boot-jar/deploy/shell/hardened/app.sh restart
bash templates/spring-boot-jar/deploy/shell/hardened/app.sh stop
```

### 3. 在途 `console.log` 外置 `logrotate` 与非 root 进程保活方案

`app.sh` 会在每次 `start` 前自动按 `CONSOLE_LOG_MAX_MB`（默认 `50` MB）轮转 `console.log`，绝不使用会截断 `SIGTERM` 信号的管道日志。若应用长期连续运行不停机且标准输出流量较大，建议配合 `logrotate` 启用 `copytruncate` 切割（无 `root` 权限时务必通过 `-s` 指定用户态状态文件）：

```text
/var/log/spring-boot-jar/console.log   # 或替换为实际 ${APP_HOME}/logs/console.log 绝对路径
{
  daily
  rotate 7
  size 100M
  missingok
  notifempty
  compress
  delaycompress
  copytruncate
}
```

非 root 执行周期轮转（加入用户 `crontab -e`）：

```bash
logrotate -s "${HOME}/.local/state/logrotate-app.status" "${HOME}/apps/spring-boot-jar/logrotate-app.conf"
```

#### 无 `root` 权限下的开机自启与进程保活（`crontab` / `systemd --user`）

`shell` 载体默认使用轻量进程生命周期管理（无额外守护进程依赖），生产中可通过以下两种无 `root` 方案补齐开机自启与异常拉起：

1. **优先方案（宿主机支持 systemd 且管理员已开启 linger）**：执行 `sudo loginctl enable-linger <用户名>` 后，可结合 `systemd --user`（`~/.config/systemd/user/*.service`）以用户态享受与系统级等价的 `Restart=on-failure` 托管能力。
2. **纯非 root `crontab` 开机与巡检保活示例**（注意 cron 默认环境变量极简，务必在 `app.env` 显式锁定 `JAVA_CMD`，并引入维护锁文件以免人工停机维护时被误拉起）：

```cron
# 开机自启（cron 默认会注入当前用户的 $HOME，依赖 app.env 内显式设置的 JAVA_CMD 绝对路径）
@reboot /bin/bash "$HOME/apps/spring-boot-jar/app.sh" start >/dev/null 2>&1

# 每 2 分钟探测健康状态，若非维护态（无 maintenance.lock）且健康失败则执行拉起
*/2 * * * * [ ! -f "$HOME/apps/spring-boot-jar/run/maintenance.lock" ] && ( /bin/bash "$HOME/apps/spring-boot-jar/healthcheck.sh" >/dev/null 2>&1 || /bin/bash "$HOME/apps/spring-boot-jar/app.sh" start >/dev/null 2>&1 )
```

## 隔离目录快速演练与静态检查

在无真实 JDK（用模拟桩脚本代替 `java` 与 `curl`）或无 `root` 的临时目录下，可直接以非 `root` 普通用户运行统一演练脚本全量验证 `quickstart`、`production` 与 `hardened` 三档生命周期（因企业加固级严禁 `root` 运行，`verify-host.sh` 在 `root` 身份下将直接拦截退出）：

```bash
# 1. 全链路隔离黑盒演练（涵盖 systemd 与 shell 两类载体）
bash scripts/verify-host.sh --stack spring-boot-jar

# 2. 静态语法与 ShellCheck 校验
bash -n templates/spring-boot-jar/deploy/shell/*/*.sh
shellcheck templates/spring-boot-jar/deploy/shell/*/*.sh
```

## 迁移到自有项目改造清单

将任意一个**交付等级**目录（例如 `production/` 或 `hardened/`）拷贝至自有应用目录后，按以下清单逐项核对调整：

1. **定制单根目录与多实例隔离**：若同一宿主机需托管多个后端服务，只需为每个服务分别设置独立的 `APP_HOME`（例如 `${HOME}/apps/order-service` 与 `${HOME}/apps/billing-service`），所有 `PID`、锁、版本库与日志天然完全隔离。
2. **锁定 JDK 路径**：若宿主机默认 `PATH` 中无 `java`，可在 `app.env` 中显式设置 `JAVA_CMD=/opt/jdk-21/bin/java` 或在执行脚本时传入环境变量 `JAVA_CMD`。
3. **核对 Actuator 与优雅停机**：确保自有 Spring Boot 3 项目已引入 `spring-boot-starter-actuator`，开启 `server.shutdown=graceful` 与 `management.endpoint.health.probes.enabled=true`，且未在 `application.yml` 中写死端口，交由 `app.env` 统一注入 `SERVER_PORT` 与 `MANAGEMENT_SERVER_PORT`。
4. **配置前置 Nginx（`production` / `hardened`）**：若对外暴露公网访问，建议配合系统或用户态 Nginx（`nginx -p ~/.local/nginx -c ...`，需在 `nginx.conf` 中将 `listen 80;` 调整为 `>1024` 非特权端口如 `18080`）引用同目录 `nginx.conf`，保留 `127.0.0.1:8080/8081` 回环监听与 `/actuator` 屏蔽规则，并按实际域名启用 TLS 证书与 HSTS 响应头。
5. **注入外部有状态依赖**：遵循**单应用交付**原则，将数据库、缓存与对象存储的连接串及访问凭据写入权限为 `0600` 的受控 `app.env`，切勿硬编码进脚本或代码库中。
