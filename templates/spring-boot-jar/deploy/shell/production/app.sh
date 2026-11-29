#!/usr/bin/env bash
# 管理 Spring Boot 3 生产级可执行 Jar 进程生命周期（start|stop|restart|status|dump，4 层参数模型与优雅停机）。
#
# @author Ateng
# @since 2026-11-28

set -euo pipefail

APP_HOME="${APP_HOME:-${DEPLOY_ROOT:-${HOME}/apps/spring-boot-jar}}"
ENV_FILE="${ENV_FILE:-${APP_HOME}/config/app.env}"
LOG_DIR="${LOG_DIR:-${APP_HOME}/logs}"
RUN_DIR="${RUN_DIR:-${APP_HOME}/run}"
TMP_DIR="${TMP_DIR:-${APP_HOME}/tmp}"
DATA_DIR="${DATA_DIR:-${APP_HOME}/data}"
PID_FILE="${PID_FILE:-${RUN_DIR}/app.pid}"
LOCK_FILE="${RUN_DIR}/app.lock"
CONSOLE_LOG="${CONSOLE_LOG:-${LOG_DIR}/console.log}"

JAVA_CMD="${JAVA_CMD:-java}"
STOP_TIMEOUT="${STOP_TIMEOUT:-30}"
CONSOLE_LOG_MAX_MB="${CONSOLE_LOG_MAX_MB:-50}"
CONSOLE_LOG_KEEP="${CONSOLE_LOG_KEEP:-5}"
PRINT_STARTUP_ARGS="${PRINT_STARTUP_ARGS:-true}"

HELD_LOCK_DIR=""

usage() {
  cat <<'EOF'
用法：app.sh <start|stop|restart|status|dump>

命令：
  start     以 4 层参数模型后台启动应用（具备防并发双启与日志轮转保护）
  stop      发送 SIGTERM 优雅停机并等待超时后 SIGKILL 兜底清理
  restart   先优雅停止再启动应用
  status    查询并校验应用运行状态与真实进程存活
  dump      向在途进程发送 SIGQUIT 将线程栈输出至 console.log（不中断服务）

环境变量覆盖：
  APP_HOME           应用根目录（默认：${HOME}/apps/spring-boot-jar）
  APP_JAR            可执行 Jar 路径（默认优先 ${APP_HOME}/current/app.jar，否则 ${APP_HOME}/app.jar）
  ENV_FILE           环境配置文件路径（默认：${APP_HOME}/config/app.env）
  JAVA_CMD           Java 命令路径（默认：java）
  STOP_TIMEOUT       SIGTERM 优雅停机最大等待秒数（默认：30）
  CONSOLE_LOG_MAX_MB 启动前 console.log 触发轮转的体积阈值（MB，默认：50）
  CONSOLE_LOG_KEEP   console 历史归档保留份数（默认：5）
EOF
}

log_info() {
  printf '[INFO] %s\n' "$*"
}

log_warn() {
  printf '[WARN] %s\n' "$*" >&2
}

log_error() {
  printf '[ERROR] %s\n' "$*" >&2
}

is_true() {
  case "${1:-}" in
    1|true|TRUE|yes|YES|on|ON) return 0 ;;
    *) return 1 ;;
  esac
}

cleanup() {
  if [[ -n "${HELD_LOCK_DIR}" && -d "${HELD_LOCK_DIR}" ]]; then
    rmdir "${HELD_LOCK_DIR}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

# 并发锁：优先使用 flock，在缺少 flock 的宿主环境中回退为原子 mkdir 目录锁
acquire_app_lock() {
  mkdir -p "${RUN_DIR}"
  if command -v flock >/dev/null 2>&1; then
    exec 9>"${LOCK_FILE}"
    if ! flock -n 9; then
      log_error "已有另一个 app.sh 控制操作正在执行，请稍后再试（锁文件：${LOCK_FILE}）"
      exit 1
    fi
  else
    local lock_dir="${LOCK_FILE}.d"
    if ! mkdir "${lock_dir}" 2>/dev/null; then
      log_error "已有另一个 app.sh 控制操作正在执行，请稍后再试（锁目录：${lock_dir}）"
      exit 1
    fi
    HELD_LOCK_DIR="${lock_dir}"
  fi
}

# 非执行式加载 KEY=VALUE 环境配置，不覆盖已显式导出的外部变量
load_env_file() {
  local file_path="$1"
  local line=""
  local key=""
  local val=""
  local first_char=""
  local last_char=""

  [[ -f "${file_path}" && -r "${file_path}" ]] || return 0

  while IFS= read -r line || [[ -n "${line}" ]]; do
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "${line}" || "${line}" == \#* ]] && continue
    [[ "${line}" == export[[:space:]]* ]] && line="${line#export}"
    line="${line#"${line%%[![:space:]]*}"}"
    [[ "${line}" == *=* ]] || continue

    key="${line%%=*}"
    val="${line#*=}"
    key="${key%"${key##*[![:space:]]}"}"
    val="${val#"${val%%[![:space:]]*}"}"
    val="${val%"${val##*[![:space:]]}"}"

    [[ "${key}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue

    if [[ "${#val}" -ge 2 ]]; then
      first_char="${val:0:1}"
      last_char="${val: -1}"
      if [[ ( "${first_char}" == '"' && "${last_char}" == '"' ) || \
            ( "${first_char}" == "'" && "${last_char}" == "'" ) ]]; then
        val="${val:1:${#val}-2}"
      fi
    fi

    if [[ -z "${!key+x}" ]]; then
      export "${key}=${val}"
    fi
  done < "${file_path}"
}

resolve_app_jar() {
  if [[ -n "${APP_JAR:-}" ]]; then
    printf '%s\n' "${APP_JAR}"
  elif [[ -f "${APP_HOME}/current/app.jar" ]]; then
    printf '%s\n' "${APP_HOME}/current/app.jar"
  else
    printf '%s\n' "${APP_HOME}/app.jar"
  fi
}

# 校验 PID 存活并在可读时核对进程命令行，防止误杀已被内核复用的无关进程
get_running_pid() {
  local pid=""
  local cmdline=""
  local jar_path=""
  local jar_base=""
  local java_base=""

  [[ -f "${PID_FILE}" ]] || return 1
  IFS= read -r pid < "${PID_FILE}" || return 1
  pid="${pid%$'\r'}"
  [[ "${pid}" =~ ^[0-9]+$ ]] || return 1

  if ! kill -0 "${pid}" 2>/dev/null; then
    return 1
  fi

  if [[ -r "/proc/${pid}/cmdline" ]]; then
    cmdline="$(tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null || true)"
    jar_path="$(resolve_app_jar)"
    jar_base="$(basename "${jar_path}")"
    java_base="$(basename "${JAVA_CMD}")"
    if [[ -n "${cmdline}" && "${cmdline}" != *"${jar_path}"* && "${cmdline}" != *"${jar_base}"* && "${cmdline}" != *"${java_base}"* ]]; then
      log_warn "PID=${pid} 对应进程（${cmdline}）非当前应用，忽略陈旧 PID 文件"
      return 1
    fi
  fi

  printf '%s\n' "${pid}"
}

# 启动前按大小检查并轮转 console.log，避免使用管道日志截断 SIGTERM
rotate_console_log() {
  local max_mb="${CONSOLE_LOG_MAX_MB}"
  local keep_count="${CONSOLE_LOG_KEEP}"
  local size_bytes=0
  local max_bytes=0
  local ts=""
  local archive=""
  local old_log=""
  local idx=0

  [[ -f "${CONSOLE_LOG}" ]] || return 0
  [[ "${max_mb}" =~ ^[0-9]+$ && "${max_mb}" -gt 0 ]] || return 0

  size_bytes="$(wc -c < "${CONSOLE_LOG}" | tr -d '[:space:]')"
  max_bytes=$((max_mb * 1024 * 1024))
  if [[ "${size_bytes}" -lt "${max_bytes}" ]]; then
    return 0
  fi

  ts="$(date +%Y%m%d-%H%M%S)"
  archive="${LOG_DIR}/console.${ts}.log"
  if [[ -e "${archive}" ]]; then
    archive="${LOG_DIR}/console.${ts}.$$.log"
  fi
  mv -f "${CONSOLE_LOG}" "${archive}"
  log_info "已轮转 console.log -> ${archive}"

  if [[ "${keep_count}" =~ ^[0-9]+$ && "${keep_count}" -ge 0 ]]; then
    while IFS= read -r old_log; do
      [[ -n "${old_log}" ]] || continue
      idx=$((idx + 1))
      if [[ "${idx}" -gt "${keep_count}" ]]; then
        rm -f "${old_log}"
      fi
    done < <(find "${LOG_DIR}" -maxdepth 1 -type f -name 'console.*.log' 2>/dev/null | sort -r)
  fi
}

mask_sensitive_args() {
  local raw="$1"
  local masked=""
  if masked="$(printf '%s' "${raw}" | sed -E 's/([A-Za-z0-9._-]*(password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key|private[_-]?key|credential)[A-Za-z0-9._-]*=)[^ ]+/\1***/gI' 2>/dev/null)"; then
    printf '%s\n' "${masked}"
  else
    printf '%s\n' "${raw}" | sed -E 's/([A-Za-z0-9._-]*(password|passwd|pwd|secret|token|api[_-]?key|access[_-]?key|private[_-]?key|credential|PASSWORD|PASSWD|PWD|SECRET|TOKEN|API[_-]?KEY|ACCESS[_-]?KEY|PRIVATE[_-]?KEY|CREDENTIAL)[A-Za-z0-9._-]*=)[^ ]+/\1***/g'
  fi
}

start_app() {
  local existing_pid=""
  if existing_pid="$(get_running_pid)"; then
    log_info "应用已在运行中（PID=${existing_pid}），跳过重复启动"
    return 0
  fi

  rm -f "${PID_FILE}"
  mkdir -p "${APP_HOME}/config" "${LOG_DIR}" "${RUN_DIR}" "${TMP_DIR}" "${DATA_DIR}"

  local jar_path=""
  jar_path="$(resolve_app_jar)"
  if [[ ! -f "${jar_path}" || ! -r "${jar_path}" || ! -s "${jar_path}" ]]; then
    log_error "Jar 文件不存在、不可读或为空：${jar_path}"
    exit 1
  fi

  if ! command -v "${JAVA_CMD}" >/dev/null 2>&1; then
    log_error "未找到 java 命令：${JAVA_CMD}"
    exit 1
  fi

  rotate_console_log

  local default_jvm="${DEFAULT_JVM_OPTS:--XX:InitialRAMPercentage=25.0 -XX:MaxRAMPercentage=75.0 -XX:+UseG1GC -XX:+ExitOnOutOfMemoryError -Djava.awt.headless=true -Dfile.encoding=UTF-8 -Duser.timezone=Asia/Shanghai -Djava.security.egd=file:/dev/./urandom}"
  local gc_enabled="${GC_LOG_ENABLED:-true}"
  local oom_enabled="${OOM_DUMP_ENABLED:-true}"
  local debug_enabled="${DEBUG_ENABLED:-false}"
  local debug_port="${DEBUG_PORT:-5005}"
  local debug_suspend="${DEBUG_SUSPEND:-n}"

  local -a jvm_args=()
  local -a app_args=()
  local -a tmp_arr=()

  # 1. 基础默认 JVM 参数
  if [[ -n "${default_jvm}" ]]; then
    read -r -a tmp_arr <<< "${default_jvm}"
    jvm_args+=("${tmp_arr[@]}")
  fi

  # 2. 临时目录、OOM HeapDump 与滚动 GC 日志
  jvm_args+=("-Djava.io.tmpdir=${TMP_DIR}")
  if is_true "${oom_enabled}"; then
    jvm_args+=(
      "-XX:+HeapDumpOnOutOfMemoryError"
      "-XX:HeapDumpPath=${LOG_DIR}/"
      "-XX:ErrorFile=${LOG_DIR}/hs_err_pid%p.log"
    )
  fi
  if is_true "${gc_enabled}"; then
    jvm_args+=(
      "-Xlog:gc*,gc+heap=info:file=${LOG_DIR}/gc.log:time,uptime,level,tags:filecount=5,filesize=20M"
    )
  fi

  # 3. 外部探针参数与可选 JDWP 调试
  if [[ -n "${JAVA_AGENT_OPTS:-}" ]]; then
    read -r -a tmp_arr <<< "${JAVA_AGENT_OPTS}"
    jvm_args+=("${tmp_arr[@]}")
  fi

  if is_true "${debug_enabled}"; then
    log_warn "已开启远程 JDWP 调试端口 ${debug_port}，请勿在生产流量下长期保持开启！"
    jvm_args+=("-agentlib:jdwp=transport=dt_socket,server=y,suspend=${debug_suspend},address=*:${debug_port}")
  fi

  # 4. 运维或业务覆盖 JVM 参数与 Spring 应用参数
  if [[ -n "${JAVA_OPTS:-}" ]]; then
    read -r -a tmp_arr <<< "${JAVA_OPTS}"
    jvm_args+=("${tmp_arr[@]}")
  fi
  if [[ -n "${APP_OPTS:-}" ]]; then
    read -r -a tmp_arr <<< "${APP_OPTS}"
    app_args+=("${tmp_arr[@]}")
  fi

  export MANAGEMENT_SERVER_PORT="${MANAGEMENT_SERVER_PORT:-8081}"
  export TOMCAT_BASEDIR="${TOMCAT_BASEDIR:-${TMP_DIR}/tomcat}"
  export SPRING_CONFIG_ADDITIONAL_LOCATION="${SPRING_CONFIG_ADDITIONAL_LOCATION:-optional:file:${APP_HOME}/config/}"

  if is_true "${PRINT_STARTUP_ARGS}"; then
    local raw_cmd=""
    local masked_cmd=""
    raw_cmd="$(printf '%s ' "${jvm_args[@]}" "-jar" "${jar_path}" "${app_args[@]}")"
    masked_cmd="$(mask_sensitive_args "${raw_cmd}")"
    log_info "即将启动 Spring Boot 应用（APP_HOME=${APP_HOME}，APP_ENV=${APP_ENV:-production}）"
    log_info "java ${masked_cmd}"
  fi

  nohup "${JAVA_CMD}" "${jvm_args[@]}" -jar "${jar_path}" "${app_args[@]}" >> "${CONSOLE_LOG}" 2>&1 < /dev/null 8>&- 9>&- &
  local child_pid=$!

  local tmp_pid="${PID_FILE}.tmp.$$"
  printf '%s\n' "${child_pid}" > "${tmp_pid}"
  mv -f "${tmp_pid}" "${PID_FILE}"

  sleep 0.2 2>/dev/null || sleep 1
  if ! kill -0 "${child_pid}" 2>/dev/null; then
    rm -f "${PID_FILE}"
    log_error "应用进程启动后立即退出，请检查日志：${CONSOLE_LOG}"
    tail -n 30 "${CONSOLE_LOG}" >&2 || true
    exit 1
  fi

  log_info "应用已启动（PID=${child_pid}，日志：${CONSOLE_LOG}）"
}

stop_app() {
  local pid=""
  if ! pid="$(get_running_pid)"; then
    rm -f "${PID_FILE}"
    log_info "应用未运行"
    return 0
  fi

  log_info "发送 SIGTERM 优雅停止应用（PID=${pid}，最长等待 ${STOP_TIMEOUT}s）..."
  kill -TERM "${pid}" 2>/dev/null || true

  sleep 0.2 2>/dev/null || true
  local elapsed=0
  while [[ "${elapsed}" -lt "${STOP_TIMEOUT}" ]]; do
    if ! kill -0 "${pid}" 2>/dev/null; then
      rm -f "${PID_FILE}"
      log_info "应用已优雅停止（PID=${pid}）"
      return 0
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  log_warn "优雅停机超时（${STOP_TIMEOUT}s），发送 SIGKILL 强制终止（PID=${pid}）"
  kill -KILL "${pid}" 2>/dev/null || true
  rm -f "${PID_FILE}"
}

status_app() {
  local pid=""
  if pid="$(get_running_pid)"; then
    printf '[RUNNING] %s 正在运行（PID=%s，PID 文件：%s）\n' "$(resolve_app_jar)" "${pid}" "${PID_FILE}"
    return 0
  fi
  printf '[STOPPED] 应用未运行（PID 文件：%s）\n' "${PID_FILE}"
  return 1
}

dump_threads() {
  local pid=""
  if ! pid="$(get_running_pid)"; then
    log_error "未检测到运行中的应用进程，无法抓取线程栈"
    exit 1
  fi
  kill -QUIT "${pid}"
  log_info "已向 PID=${pid} 发送 SIGQUIT 线程抓栈信号，请查看输出：${CONSOLE_LOG}"
}

main() {
  local action="${1:-}"
  case "${action}" in
    -h|--help)
      usage
      exit 0
      ;;
    start|stop|restart|status|dump) ;;
    *)
      usage >&2
      exit 1
      ;;
  esac

  load_env_file "${ENV_FILE}"

  case "${action}" in
    start)
      acquire_app_lock
      start_app
      ;;
    stop)
      acquire_app_lock
      stop_app
      ;;
    restart)
      acquire_app_lock
      stop_app
      start_app
      ;;
    status)
      status_app
      ;;
    dump)
      dump_threads
      ;;
  esac
}

main "$@"
