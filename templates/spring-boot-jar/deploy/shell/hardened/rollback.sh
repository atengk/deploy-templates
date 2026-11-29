#!/usr/bin/env bash
# 一键回滚 Spring Boot 3 免 root 只读受控版本目录 current 软链至上一版本或指定历史版本，重启并记录审计日志（hardened 企业加固级）。
#
# @author Ateng
# @since 2026-11-28

set -euo pipefail

umask 0027

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

APP_HOME="${APP_HOME:-${DEPLOY_ROOT:-${HOME}/apps/spring-boot-jar}}"
ENV_FILE="${ENV_FILE:-${APP_HOME}/config/app.env}"
RUN_DIR="${RUN_DIR:-${APP_HOME}/run}"
DEPLOY_LOCK_FILE="${RUN_DIR}/deploy.lock"
APP_SCRIPT="${APP_SCRIPT:-${SCRIPT_DIR}/app.sh}"
HEALTHCHECK_SCRIPT="${HEALTHCHECK_SCRIPT:-${SCRIPT_DIR}/healthcheck.sh}"
RUN_HEALTHCHECK="${RUN_HEALTHCHECK:-true}"
HEALTHCHECK_RETRIES="${HEALTHCHECK_RETRIES:-15}"
HEALTHCHECK_INTERVAL="${HEALTHCHECK_INTERVAL:-2}"

case "$(uname -s 2>/dev/null || printf 'unknown')" in
  MINGW*|MSYS*|CYGWIN*) STRICT_ENV_PERMS="${STRICT_ENV_PERMS:-false}" ;;
  *) STRICT_ENV_PERMS="${STRICT_ENV_PERMS:-true}" ;;
esac

TMP_LINK=""
HELD_LOCK_DIR=""

usage() {
  cat <<'EOF'
用法：rollback.sh [target_version]
      rollback.sh --list

企业加固约束：
  - 严禁以 root（UID 0）身份直接运行
  - 回滚记录同步写入 ${APP_HOME}/deploy-history.log 审计日志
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

forbid_root() {
  if [[ "$(id -u)" -eq 0 ]]; then
    log_error "安全策略拒绝：企业加固级（hardened）严禁以 root（UID 0）身份直接执行回滚"
    exit 1
  fi
}

check_env_file_safety() {
  local file_path="$1"
  local mode=""
  local other_digit=""

  [[ -f "${file_path}" ]] || return 0
  mode="$(stat -c '%a' "${file_path}" 2>/dev/null || stat -f '%Lp' "${file_path}" 2>/dev/null || true)"
  [[ -n "${mode}" ]] || return 0

  other_digit="${mode: -1}"
  if [[ $((other_digit & 2)) -ne 0 ]]; then
    log_error "安全策略拒绝：环境配置文件对任意用户可写 (${mode})：${file_path}"
    exit 1
  fi
  if is_true "${STRICT_ENV_PERMS}" && [[ "${other_digit}" -ne 0 ]]; then
    log_error "严格权限策略拒绝：环境配置文件对组外其他用户开放权限 (${mode})：${file_path}"
    exit 1
  fi
}

append_audit_log() {
  local action="$1"
  local version="$2"
  local status="$3"
  local audit_file="${APP_HOME}/deploy-history.log"
  local ts=""
  local operator=""

  ts="$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || printf 'unknown-time')"
  operator="${SUDO_USER:-${USER:-unknown}}"
  printf '%s | %s | %s | %s | %s\n' "${ts}" "${action}" "${version}" "${operator}" "${status}" >> "${audit_file}"
}

cleanup() {
  if [[ -n "${TMP_LINK}" && -L "${TMP_LINK}" ]]; then
    rm -f "${TMP_LINK}"
  fi
  if [[ -n "${HELD_LOCK_DIR}" && -d "${HELD_LOCK_DIR}" ]]; then
    rmdir "${HELD_LOCK_DIR}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

acquire_deploy_lock() {
  mkdir -p "${RUN_DIR}"
  if command -v flock >/dev/null 2>&1; then
    exec 8>"${DEPLOY_LOCK_FILE}"
    if ! flock -n 8; then
      log_error "已有另一个发布或回滚操作正在执行（锁文件：${DEPLOY_LOCK_FILE}）"
      exit 1
    fi
  else
    local lock_dir="${DEPLOY_LOCK_FILE}.d"
    if ! mkdir "${lock_dir}" 2>/dev/null; then
      log_error "已有另一个发布或回滚操作正在执行（锁目录：${lock_dir}）"
      exit 1
    fi
    HELD_LOCK_DIR="${lock_dir}"
  fi
}

get_current_version() {
  local current_link="${APP_HOME}/current"
  if [[ -L "${current_link}" ]]; then
    basename "$(readlink "${current_link}")"
    return 0
  fi
  return 1
}

list_releases() {
  local releases_dir="${APP_HOME}/releases"
  local current_ver=""
  local entry=""
  local dir_name=""

  current_ver="$(get_current_version 2>/dev/null || true)"
  if [[ ! -d "${releases_dir}" ]]; then
    log_warn "尚无发布目录：${releases_dir}"
    return 0
  fi

  for entry in "${releases_dir}"/*; do
    [[ -d "${entry}" ]] || continue
    dir_name="$(basename "${entry}")"
    if [[ "${dir_name}" == "${current_ver}" ]]; then
      printf '* %s (current)\n' "${dir_name}"
    else
      printf '  %s\n' "${dir_name}"
    fi
  done
}

record_release_history() {
  local version="$1"
  local history_file="${APP_HOME}/.release-history"
  local existing=()
  local line=""
  local tmp_history=""

  if [[ -f "${history_file}" ]]; then
    while IFS= read -r line || [[ -n "${line}" ]]; do
      line="${line%$'\r'}"
      [[ -n "${line}" && "${line}" != "${version}" ]] && existing+=("${line}")
    done < "${history_file}"
  fi

  tmp_history="${APP_HOME}/.release-history.tmp.$$"
  : > "${tmp_history}"
  for line in "${existing[@]}"; do
    printf '%s\n' "${line}" >> "${tmp_history}"
  done
  printf '%s\n' "${version}" >> "${tmp_history}"
  mv -f "${tmp_history}" "${history_file}"
}

resolve_target_version() {
  local requested="$1"
  local current_ver="$2"
  local releases_dir="${APP_HOME}/releases"
  local prev_file="${APP_HOME}/.previous_version"
  local history_file="${APP_HOME}/.release-history"
  local candidate=""
  local lines=()
  local idx=0
  local entry=""

  if [[ -n "${requested}" ]]; then
    if [[ ! "${requested}" =~ ^[A-Za-z0-9._-]+$ || "${requested}" == "." || "${requested}" == ".." ]]; then
      log_error "目标版本号格式非法：${requested}"
      return 1
    fi
    printf '%s\n' "${requested}"
    return 0
  fi

  if [[ -f "${prev_file}" ]]; then
    IFS= read -r candidate < "${prev_file}" || true
    candidate="${candidate%$'\r'}"
    if [[ -n "${candidate}" && "${candidate}" != "${current_ver}" && -f "${releases_dir}/${candidate}/app.jar" ]]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  fi

  if [[ -f "${history_file}" ]]; then
    while IFS= read -r candidate || [[ -n "${candidate}" ]]; do
      candidate="${candidate%$'\r'}"
      [[ -n "${candidate}" ]] && lines+=("${candidate}")
    done < "${history_file}"

    for ((idx = ${#lines[@]} - 1; idx >= 0; idx--)); do
      candidate="${lines[idx]}"
      if [[ "${candidate}" != "${current_ver}" && -f "${releases_dir}/${candidate}/app.jar" ]]; then
        printf '%s\n' "${candidate}"
        return 0
      fi
    done
  fi

  for entry in "${releases_dir}"/*; do
    [[ -d "${entry}" ]] || continue
    candidate="$(basename "${entry}")"
    if [[ "${candidate}" != "${current_ver}" && -f "${entry}/app.jar" ]]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done

  return 1
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
  fi

  forbid_root

  if [[ "${1:-}" == "-l" || "${1:-}" == "--list" ]]; then
    list_releases
    exit 0
  fi

  if [[ "$#" -gt 1 ]]; then
    usage >&2
    exit 1
  fi

  check_env_file_safety "${ENV_FILE}"
  acquire_deploy_lock

  local releases_dir="${APP_HOME}/releases"
  local current_link="${APP_HOME}/current"
  local current_ver=""

  if ! current_ver="$(get_current_version)"; then
    log_error "未检测到当前运行版本软链：${current_link}"
    exit 1
  fi

  local target_ver=""
  if ! target_ver="$(resolve_target_version "${1:-}" "${current_ver}")"; then
    log_error "未找到可回滚的历史版本（当前版本：${current_ver}）"
    exit 1
  fi

  if [[ "${target_ver}" == "${current_ver}" ]]; then
    log_error "目标版本与当前版本相同（${current_ver}），无需回滚"
    exit 1
  fi

  local target_dir="${releases_dir}/${target_ver}"
  if [[ ! -f "${target_dir}/app.jar" ]]; then
    log_error "目标版本产物不存在：${target_dir}/app.jar"
    exit 1
  fi

  printf '%s\n' "${current_ver}" > "${APP_HOME}/.previous_version"
  TMP_LINK="${APP_HOME}/.current.tmp.$$"
  ln -sfn "${target_dir}" "${TMP_LINK}"
  mv -Tf "${TMP_LINK}" "${current_link}"
  TMP_LINK=""

  record_release_history "${target_ver}"
  log_info "已完成软链回滚：${current_ver} -> ${target_ver}（${target_dir}）"

  APP_HOME="${APP_HOME}" ENV_FILE="${ENV_FILE}" APP_JAR="${current_link}/app.jar" \
    bash "${APP_SCRIPT}" restart 8>&-

  if is_true "${RUN_HEALTHCHECK}"; then
    if [[ ! -f "${HEALTHCHECK_SCRIPT}" ]]; then
      log_error "未找到健康检查脚本：${HEALTHCHECK_SCRIPT}"
      exit 1
    fi
    local attempt=1
    local ok=0
    while [[ "${attempt}" -le "${HEALTHCHECK_RETRIES}" ]]; do
      if APP_HOME="${APP_HOME}" ENV_FILE="${ENV_FILE}" HEALTHCHECK_RETRIES=1 bash "${HEALTHCHECK_SCRIPT}"; then
        ok=1
        break
      fi
      log_warn "回滚后健康检查未就绪（第 ${attempt}/${HEALTHCHECK_RETRIES} 次），${HEALTHCHECK_INTERVAL} 秒后重试..."
      sleep "${HEALTHCHECK_INTERVAL}"
      attempt=$((attempt + 1))
    done

    if [[ "${ok}" -ne 1 ]]; then
      append_audit_log "rollback" "${current_ver}->${target_ver}" "healthcheck-failed"
      log_error "回滚后健康检查超时失败，请检查日志：${APP_HOME}/logs/console.log"
      exit 1
    fi
  fi

  append_audit_log "rollback" "${current_ver}->${target_ver}" "success"
}

main "$@"
