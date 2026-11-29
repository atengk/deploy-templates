#!/usr/bin/env bash
# Spring Boot 3 生产级容器启动入口脚本（搭配 /usr/bin/tini 使用）：拼装 4 层启动参数、检测可写目录并降级容错、脱敏回显并以 exec 启动 java。
#
# @author Ateng
# @since 2026-11-28

set -euo pipefail

APP_HOME="${APP_HOME:-/opt/app}"
APP_JAR="${APP_JAR:-${APP_HOME}/app.jar}"
LOG_DIR="${LOG_DIR:-${APP_HOME}/logs}"
TMP_DIR="${TMP_DIR:-${APP_HOME}/tmp}"

GC_LOG_ENABLED="${GC_LOG_ENABLED:-true}"
OOM_DUMP_ENABLED="${OOM_DUMP_ENABLED:-true}"
DEBUG_ENABLED="${DEBUG_ENABLED:-false}"
DEBUG_PORT="${DEBUG_PORT:-5005}"
DEBUG_SUSPEND="${DEBUG_SUSPEND:-n}"
PRINT_STARTUP_ARGS="${PRINT_STARTUP_ARGS:-true}"

is_true() {
  case "${1:-}" in
    1|true|TRUE|yes|YES|on|ON) return 0 ;;
    *) return 1 ;;
  esac
}

if [[ ! -r "${APP_JAR}" ]]; then
  printf '[ERROR] 未找到可读的应用 JAR 文件：%s\n' "${APP_JAR}" >&2
  exit 1
fi

declare -a jvm_args=()
declare -a app_args=()

# 1. 加载镜像内置默认 JVM 基线参数
if [[ -n "${DEFAULT_JVM_OPTS:-}" ]]; then
  read -r -a default_arr <<< "${DEFAULT_JVM_OPTS}"
  jvm_args+=("${default_arr[@]}")
fi

# 2. 探测临时目录可写性（兼容 --read-only 只读根文件系统）
if mkdir -p "${TMP_DIR}" 2>/dev/null && [[ -w "${TMP_DIR}" ]]; then
  jvm_args+=("-Djava.io.tmpdir=${TMP_DIR}")
elif [[ -w "/tmp" ]]; then
  printf '[WARN] %s 不可写，临时目录自动回退至 /tmp\n' "${TMP_DIR}" >&2
  jvm_args+=("-Djava.io.tmpdir=/tmp")
else
  printf '[WARN] %s 与 /tmp 均不可写，请检查容器 tmpfs 或目录挂载配置\n' "${TMP_DIR}" >&2
fi

# 3. 探测日志目录可写性并按开关装配 OOM Dump、hs_err 与滚动 GC 日志（不可写时自动降级防启动阻断）
if mkdir -p "${LOG_DIR}" 2>/dev/null && [[ -w "${LOG_DIR}" ]]; then
  if is_true "${OOM_DUMP_ENABLED}"; then
    jvm_args+=(
      "-XX:+HeapDumpOnOutOfMemoryError"
      "-XX:HeapDumpPath=${LOG_DIR}/"
      "-XX:ErrorFile=${LOG_DIR}/hs_err_pid%p.log"
    )
  fi
  if is_true "${GC_LOG_ENABLED}"; then
    jvm_args+=(
      "-Xlog:gc*,gc+heap=info:file=${LOG_DIR}/gc.log:time,uptime,level,tags:filecount=5,filesize=20M"
    )
  fi
else
  printf '[WARN] 日志目录 %s 不可写，已自动降级跳过文件型 HeapDump、ErrorFile 与 GC 日志\n' "${LOG_DIR}" >&2
fi

# 4. 装配外部探针参数（如 SkyWalking / OpenTelemetry Agent）
if [[ -n "${JAVA_AGENT_OPTS:-}" ]]; then
  read -r -a agent_arr <<< "${JAVA_AGENT_OPTS}"
  jvm_args+=("${agent_arr[@]}")
fi

# 5. 按需启用远程 JDWP 调试（默认关闭，仅内网排障临时使用）
if is_true "${DEBUG_ENABLED}"; then
  printf '[WARN] 已开启远程 JDWP 调试端口 %s，请勿在生产流量下长期保持开启！\n' "${DEBUG_PORT}" >&2
  jvm_args+=("-agentlib:jdwp=transport=dt_socket,server=y,suspend=${DEBUG_SUSPEND},address=*:${DEBUG_PORT}")
fi

# 6. 追加运维或业务自定义的 JAVA_OPTS（置于基线之后，同名参数自动覆盖默认值）
if [[ -n "${JAVA_OPTS:-}" ]]; then
  read -r -a extra_arr <<< "${JAVA_OPTS}"
  jvm_args+=("${extra_arr[@]}")
fi

# 7. 拼装 Spring Boot 应用级参数与容器 CMD 透传参数
if [[ -n "${APP_OPTS:-}" ]]; then
  read -r -a app_opt_arr <<< "${APP_OPTS}"
  app_args+=("${app_opt_arr[@]}")
fi
if [[ "$#" -gt 0 ]]; then
  app_args+=("$@")
fi

# 8. 启动前对敏感键名做不区分大小写脱敏回显
if is_true "${PRINT_STARTUP_ARGS}"; then
  masked_preview="$(
    printf '%s ' "${jvm_args[@]}" "-jar" "${APP_JAR}" "${app_args[@]}" \
      | sed -E 's/([A-Za-z0-9._-]*(password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key|private[_-]?key|credential)[A-Za-z0-9._-]*=)[^ ]+/\1***/gI'
  )"
  printf '[INFO] 即将启动 Spring Boot 应用 (UID=%s, GID=%s, APP_ENV=%s)\n' "$(id -u)" "$(id -g)" "${APP_ENV:-default}"
  printf '[INFO] java %s\n' "${masked_preview}"
fi

# 9. 使用 exec 替换当前 Shell 进程，确保 tini 接收的 SIGTERM 与 SIGQUIT 直接送达 JVM
exec java "${jvm_args[@]}" -jar "${APP_JAR}" "${app_args[@]}"
