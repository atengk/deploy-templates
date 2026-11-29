#!/usr/bin/env bash
# 管理 Spring Boot 3 快速级可执行 Jar 进程生命周期（start|stop|restart|status，无需 root 或 systemd）。
#
# @author Ateng
# @since 2026-11-28

set -euo pipefail

APP_HOME="${APP_HOME:-${DEPLOY_ROOT:-${HOME}/apps/spring-boot-jar}}"
ENV_FILE="${ENV_FILE:-${APP_HOME}/config/app.env}"
LOG_DIR="${LOG_DIR:-${APP_HOME}/logs}"
RUN_DIR="${RUN_DIR:-${APP_HOME}/run}"
TMP_DIR="${TMP_DIR:-${APP_HOME}/tmp}"
PID_FILE="${PID_FILE:-${RUN_DIR}/app.pid}"
CONSOLE_LOG="${CONSOLE_LOG:-${LOG_DIR}/console.log}"
JAVA_CMD="${JAVA_CMD:-java}"
STOP_TIMEOUT="${STOP_TIMEOUT:-20}"

usage() {
  cat <<'EOF'
用法：app.sh <start|stop|restart|status>

环境变量覆盖：
  APP_HOME      应用根目录（默认：${HOME}/apps/spring-boot-jar）
  APP_JAR       可执行 Jar 路径（默认优先 ${APP_HOME}/current/app.jar，否则 ${APP_HOME}/app.jar）
  ENV_FILE      环境配置文件路径（默认：${APP_HOME}/config/app.env）
  JAVA_CMD      Java 可执行文件命令（默认：java）
  STOP_TIMEOUT  优雅停机等待秒数（默认：20）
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

# 非执行式加载 KEY=VALUE 环境配置，且不覆盖已显式导出的外部变量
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

get_running_pid() {
  local pid=""
  [[ -f "${PID_FILE}" ]] || return 1
  IFS= read -r pid < "${PID_FILE}" || return 1
  pid="${pid%$'\r'}"
  [[ "${pid}" =~ ^[0-9]+$ ]] || return 1

  if ! kill -0 "${pid}" 2>/dev/null; then
    return 1
  fi
  printf '%s\n' "${pid}"
}

start_app() {
  local existing_pid=""
  if existing_pid="$(get_running_pid)"; then
    log_info "应用已在运行中（PID=${existing_pid}），跳过重复启动"
    return 0
  fi

  rm -f "${PID_FILE}"
  mkdir -p "${LOG_DIR}" "${RUN_DIR}" "${TMP_DIR}"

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

  local -a jvm_args=()
  local -a extra_arr=()
  if [[ -n "${JAVA_OPTS:-}" ]]; then
    read -r -a extra_arr <<< "${JAVA_OPTS}"
    jvm_args+=("${extra_arr[@]}")
  fi
  jvm_args+=("-Djava.io.tmpdir=${TMP_DIR}")

  export TOMCAT_BASEDIR="${TOMCAT_BASEDIR:-${TMP_DIR}/tomcat}"

  nohup "${JAVA_CMD}" "${jvm_args[@]}" -jar "${jar_path}" >> "${CONSOLE_LOG}" 2>&1 < /dev/null &
  local child_pid=$!

  local tmp_pid="${PID_FILE}.tmp.$$"
  printf '%s\n' "${child_pid}" > "${tmp_pid}"
  mv -f "${tmp_pid}" "${PID_FILE}"

  sleep 0.2 2>/dev/null || sleep 1
  if ! kill -0 "${child_pid}" 2>/dev/null; then
    rm -f "${PID_FILE}"
    log_error "应用进程启动后立即退出，请检查日志：${CONSOLE_LOG}"
    tail -n 20 "${CONSOLE_LOG}" >&2 || true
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

main() {
  local action="${1:-}"
  case "${action}" in
    -h|--help)
      usage
      exit 0
      ;;
    start|stop|restart|status) ;;
    *)
      usage >&2
      exit 1
      ;;
  esac

  load_env_file "${ENV_FILE}"

  case "${action}" in
    start)
      start_app
      ;;
    stop)
      stop_app
      ;;
    restart)
      stop_app
      start_app
      ;;
    status)
      status_app
      ;;
  esac
}

main "$@"
