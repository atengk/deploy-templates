#!/usr/bin/env bash
# 部署 Spring Boot 3 可执行 Jar 至免 root 只读受控版本目录，失败自动回滚并写入审计日志（hardened 企业加固级）。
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
KEEP_RELEASES="${KEEP_RELEASES:-5}"

case "$(uname -s 2>/dev/null || printf 'unknown')" in
  MINGW*|MSYS*|CYGWIN*) STRICT_ENV_PERMS="${STRICT_ENV_PERMS:-false}" ;;
  *) STRICT_ENV_PERMS="${STRICT_ENV_PERMS:-true}" ;;
esac

STAGING_DIR=""
TMP_LINK=""
HELD_LOCK_DIR=""

usage() {
  cat <<'EOF'
用法：deploy.sh <jar_file> [version]

企业加固约束：
  - 严禁以 root（UID 0）身份直接运行
  - 产物目录 0750、app.jar 收敛为只读 0440
  - 健康检查失败时自动原子回滚至上一版本并写入 deploy-history.log 审计日志

环境变量覆盖：
  APP_HOME              应用根目录（默认：${HOME}/apps/spring-boot-jar）
  ENV_FILE              环境配置文件路径（默认：${APP_HOME}/config/app.env）
  STRICT_ENV_PERMS      设为 true 时拒绝 ENV_FILE 对 other 开放权限（Linux 默认 true）
  RUN_HEALTHCHECK       重启后是否执行健康检查与失败自动回滚（默认：true）
  HEALTHCHECK_RETRIES   健康检查最大重试次数（默认：15）
  HEALTHCHECK_INTERVAL  健康检查重试间隔秒数（默认：2）
  KEEP_RELEASES         保留历史版本数（默认：5，设为 0 则不自动清理）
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
    log_error "安全策略拒绝：企业加固级（hardened）严禁以 root（UID 0）身份直接执行发布"
    exit 1
  fi
}

check_env_file_safety() {
  local file_path="$1"
  local mode=""
  local other_digit=""

  [[ -f "${file_path}" ]] || {
    log_warn "未检测到环境配置文件 ${file_path}，请参考 app.env.example 创建并设为 0600"
    return 0
  }

  mode="$(stat -c '%a' "${file_path}" 2>/dev/null || stat -f '%Lp' "${file_path}" 2>/dev/null || true)"
  [[ -n "${mode}" ]] || return 0

  other_digit="${mode: -1}"
  if [[ $((other_digit & 2)) -ne 0 ]]; then
    log_error "安全策略拒绝：环境配置文件对任意用户可写 (${mode})：${file_path}"
    exit 1
  fi
  if is_true "${STRICT_ENV_PERMS}" && [[ "${other_digit}" -ne 0 ]]; then
    log_error "严格权限策略拒绝：环境配置文件对组外其他用户开放权限 (${mode})：${file_path}（请执行 chmod 0600 ${file_path}）"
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
  if [[ -n "${STAGING_DIR}" && -d "${STAGING_DIR}" ]]; then
    chmod -R u+rwX "${STAGING_DIR}" 2>/dev/null || true
    rm -rf "${STAGING_DIR}"
  fi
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

atomic_switch_symlink() {
  local target_dir="$1"
  local link_path="$2"

  TMP_LINK="${APP_HOME}/.current.tmp.$$"
  ln -sfn "${target_dir}" "${TMP_LINK}"
  mv -Tf "${TMP_LINK}" "${link_path}"
  TMP_LINK=""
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

cleanup_old_releases() {
  local releases_dir="$1"
  local keep_count="$2"
  local current_version="$3"
  local prev_version="${4:-}"
  local history_file="${APP_HOME}/.release-history"
  local ordered=()
  local kept=()
  local total=0
  local start_idx=0
  local i=0
  local ver=""
  local entry=""
  local dir_name=""
  local should_keep=0

  if [[ ! "${keep_count}" =~ ^[0-9]+$ || "${keep_count}" -eq 0 ]]; then
    return 0
  fi

  if [[ -f "${history_file}" ]]; then
    while IFS= read -r ver || [[ -n "${ver}" ]]; do
      ver="${ver%$'\r'}"
      if [[ -n "${ver}" && -d "${releases_dir}/${ver}" ]]; then
        ordered+=("${ver}")
      fi
    done < "${history_file}"
  fi

  total="${#ordered[@]}"
  if [[ "${total}" -gt "${keep_count}" ]]; then
    start_idx=$((total - keep_count))
  fi

  for ((i = start_idx; i < total; i++)); do
    kept+=("${ordered[i]}")
  done

  for entry in "${releases_dir}"/*; do
    [[ -d "${entry}" ]] || continue
    dir_name="$(basename "${entry}")"
    [[ "${dir_name}" == "${current_version}" || "${dir_name}" == "${prev_version}" ]] && continue

    should_keep=0
    for ver in "${kept[@]}"; do
      if [[ "${ver}" == "${dir_name}" ]]; then
        should_keep=1
        break
      fi
    done

    if [[ "${should_keep}" -eq 0 ]]; then
      chmod -R u+rwX "${entry}" 2>/dev/null || true
      rm -rf "${entry}"
      log_info "已清理旧版本目录：${entry}"
    fi
  done
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
  fi

  if [[ "$#" -lt 1 || "$#" -gt 2 ]]; then
    usage >&2
    exit 1
  fi

  forbid_root

  local jar_file="$1"
  local version="${2:-}"
  if [[ -z "${version}" ]]; then
    version="$(date +%Y%m%d-%H%M%S)"
  fi

  if [[ ! -f "${jar_file}" || ! -r "${jar_file}" || ! -s "${jar_file}" ]]; then
    log_error "Jar 文件不存在、不可读或为空：${jar_file}"
    exit 1
  fi

  if [[ ! "${version}" =~ ^[A-Za-z0-9._-]+$ || "${version}" == "." || "${version}" == ".." ]]; then
    log_error "版本号格式非法：${version}（仅允许字母、数字、点、下划线与连字符）"
    exit 1
  fi

  check_env_file_safety "${ENV_FILE}"
  acquire_deploy_lock

  local releases_dir="${APP_HOME}/releases"
  local current_link="${APP_HOME}/current"
  local target_dir="${releases_dir}/${version}"
  local prev_file="${APP_HOME}/.previous_version"

  mkdir -p "${releases_dir}" "${APP_HOME}/config" "${APP_HOME}/logs" "${RUN_DIR}" "${APP_HOME}/tmp" "${APP_HOME}/data"

  if [[ -e "${target_dir}" ]]; then
    log_error "不可变版本保护：目标版本目录已存在 ${target_dir}，请使用新版本号发布"
    exit 1
  fi

  # 1. 在同级暂存目录准备产物并收敛为只读 0440，随后原子重命名入库
  STAGING_DIR="${releases_dir}/.${version}.staging.$$"
  mkdir -p "${STAGING_DIR}"
  cp -f "${jar_file}" "${STAGING_DIR}/app.jar"
  chmod 0750 "${STAGING_DIR}"
  chmod 0440 "${STAGING_DIR}/app.jar"
  mv "${STAGING_DIR}" "${target_dir}"
  STAGING_DIR=""

  # 2. 保存切换前状态并原子切换 current 软链
  local prev_version=""
  if [[ -L "${current_link}" ]]; then
    prev_version="$(basename "$(readlink "${current_link}")")"
  fi

  local orig_previous_version=""
  if [[ -f "${prev_file}" ]]; then
    orig_previous_version="$(tr -d '[:space:]\r' < "${prev_file}" || true)"
  fi

  atomic_switch_symlink "${target_dir}" "${current_link}"
  if [[ -n "${prev_version}" && "${prev_version}" != "${version}" && -f "${releases_dir}/${prev_version}/app.jar" ]]; then
    printf '%s\n' "${prev_version}" > "${prev_file}.tmp.$$"
    mv -f "${prev_file}.tmp.$$" "${prev_file}"
  fi

  record_release_history "${version}"
  log_info "已发布只读受控版本 ${version}，current 软链指向：${target_dir}"

  # 3. 启动或重启加固应用实例
  APP_HOME="${APP_HOME}" ENV_FILE="${ENV_FILE}" APP_JAR="${current_link}/app.jar" \
    bash "${APP_SCRIPT}" restart 8>&-

  # 4. 健康检查门禁与失败自动回滚保护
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
      log_warn "健康检查未就绪（第 ${attempt}/${HEALTHCHECK_RETRIES} 次），${HEALTHCHECK_INTERVAL} 秒后重试..."
      sleep "${HEALTHCHECK_INTERVAL}"
      attempt=$((attempt + 1))
    done

    if [[ "${ok}" -ne 1 ]]; then
      log_error "部署后健康检查超时失败，触发自动回滚保护"
      if [[ -n "${prev_version}" && "${prev_version}" != "${version}" && -f "${releases_dir}/${prev_version}/app.jar" ]]; then
        atomic_switch_symlink "${releases_dir}/${prev_version}" "${current_link}"
        if [[ -n "${orig_previous_version}" && -d "${releases_dir}/${orig_previous_version}" ]]; then
          printf '%s\n' "${orig_previous_version}" > "${prev_file}.tmp.$$"
          mv -f "${prev_file}.tmp.$$" "${prev_file}"
        else
          rm -f "${prev_file}"
        fi
        record_release_history "${prev_version}"
        APP_HOME="${APP_HOME}" ENV_FILE="${ENV_FILE}" APP_JAR="${current_link}/app.jar" \
          bash "${APP_SCRIPT}" restart 8>&- || true
        append_audit_log "auto-rollback" "${version}->${prev_version}" "healthcheck-failed"
        log_warn "已自动回滚至上一健康版本：${prev_version}"
      else
        append_audit_log "deploy" "${version}" "healthcheck-failed"
      fi
      exit 1
    fi
  fi

  append_audit_log "deploy" "${version}" "success"
  cleanup_old_releases "${releases_dir}" "${KEEP_RELEASES}" "${version}" "${prev_version}"
}

main "$@"
