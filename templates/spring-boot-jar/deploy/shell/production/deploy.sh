#!/usr/bin/env bash
# 部署 Spring Boot 3 可执行 Jar 至免 root 版本目录，原子切换 current 软链并调用 app.sh 重启与健康探针（production 生产级）。
#
# @author Ateng
# @since 2026-11-28

set -euo pipefail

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

STAGING_DIR=""
TMP_LINK=""
HELD_LOCK_DIR=""

usage() {
  cat <<'EOF'
用法：deploy.sh <jar_file> [version]

参数：
  jar_file    待发布的可执行 Jar 包路径
  version     可选发布版本号（默认使用当前时间戳，仅允许字母、数字、点、下划线与连字符）

环境变量覆盖：
  APP_HOME              应用根目录（默认：${HOME}/apps/spring-boot-jar）
  ENV_FILE              环境配置文件路径（默认：${APP_HOME}/config/app.env）
  RUN_HEALTHCHECK       重启后是否执行健康检查（默认：true）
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

cleanup() {
  if [[ -n "${STAGING_DIR}" && -d "${STAGING_DIR}" ]]; then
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

check_env_file_permissions() {
  local env_perms=""
  [[ -f "${ENV_FILE}" ]] || {
    log_warn "未检测到环境配置文件 ${ENV_FILE}，请参考 app.env.example 创建并设置权限 0640"
    return 0
  }

  if env_perms="$(stat -c '%a' "${ENV_FILE}" 2>/dev/null || true)" && [[ -n "${env_perms}" ]]; then
    local other_digit="${env_perms: -1}"
    if [[ $((other_digit & 2)) -ne 0 ]]; then
      log_error "安全策略拒绝：环境配置文件对任意用户可写 (${env_perms})：${ENV_FILE}"
      exit 1
    fi
    if [[ "${env_perms}" != "640" && "${env_perms}" != "600" && "${env_perms}" != "400" && "${env_perms}" != "440" ]]; then
      log_warn "环境文件 ${ENV_FILE} 当前权限为 ${env_perms}，生产级建议收紧为 0640（chmod 0640 ${ENV_FILE}）"
    fi
  fi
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
    [[ "${dir_name}" == "${current_version}" ]] && continue

    should_keep=0
    for ver in "${kept[@]}"; do
      if [[ "${ver}" == "${dir_name}" ]]; then
        should_keep=1
        break
      fi
    done

    if [[ "${should_keep}" -eq 0 ]]; then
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

  acquire_deploy_lock

  local releases_dir="${APP_HOME}/releases"
  local current_link="${APP_HOME}/current"
  local target_dir="${releases_dir}/${version}"

  mkdir -p "${releases_dir}" "${APP_HOME}/config" "${APP_HOME}/logs" "${RUN_DIR}" "${APP_HOME}/tmp" "${APP_HOME}/data"

  if [[ -e "${target_dir}" ]]; then
    log_error "目标版本目录已存在：${target_dir}，请使用新版本号发布"
    exit 1
  fi

  check_env_file_permissions

  # 1. 同级暂存目录准备产物并设置受控权限，随后原子重命名入库
  STAGING_DIR="${releases_dir}/.${version}.staging.$$"
  mkdir -p "${STAGING_DIR}"
  cp -f "${jar_file}" "${STAGING_DIR}/app.jar"
  chmod 0750 "${STAGING_DIR}"
  chmod 0640 "${STAGING_DIR}/app.jar"
  mv "${STAGING_DIR}" "${target_dir}"
  STAGING_DIR=""

  # 2. 记录切换前版本，原子替换 current 软链
  local prev_version=""
  if [[ -L "${current_link}" ]]; then
    prev_version="$(basename "$(readlink "${current_link}")")"
    if [[ -n "${prev_version}" && "${prev_version}" != "${version}" ]]; then
      printf '%s\n' "${prev_version}" > "${APP_HOME}/.previous_version"
    fi
  fi

  TMP_LINK="${APP_HOME}/.current.tmp.$$"
  ln -sfn "${target_dir}" "${TMP_LINK}"
  mv -Tf "${TMP_LINK}" "${current_link}"
  TMP_LINK=""

  record_release_history "${version}"
  log_info "已发布版本 ${version}，current 软链指向：${target_dir}"

  # 3. 委托 app.sh 执行优雅重启（锁定新版本 Jar）
  APP_HOME="${APP_HOME}" ENV_FILE="${ENV_FILE}" APP_JAR="${current_link}/app.jar" \
    bash "${APP_SCRIPT}" restart 8>&-

  # 4. 轮询健康检查验证服务就绪（默认探测管理端口 8081）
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
      log_error "部署后健康检查超时失败，可执行 rollback.sh 一键回滚或查看 ${APP_HOME}/logs/console.log"
      exit 1
    fi
  fi

  # 5. 按保留策略清理过期历史版本
  cleanup_old_releases "${releases_dir}" "${KEEP_RELEASES}" "${version}"
}

main "$@"
