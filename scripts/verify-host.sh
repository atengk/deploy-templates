#!/usr/bin/env bash
# 在无 root、无 systemd 与无 nginx 的隔离临时目录中全链路黑盒演练两栈三级 systemd 托管及后端 shell 托管全生命周期。
#
# @author Ateng
# @since 2026-11-28

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=scripts/lib/common.sh
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/lib/common.sh"

TARGET_STACK="all"
WORK_TMP=""
TRACKED_PIDS=()

usage() {
  cat <<'EOF'
用法：verify-host.sh [--stack spring-boot-jar|vue3-pnpm|all]

选项：
  --stack <栈名>    指定演练的技术栈（默认：all）

前置要求：
  请以非 root 普通用户执行本脚本（spring-boot-jar/shell/hardened 严禁 UID 0 运行）
EOF
}

cleanup() {
  local pid=""
  for pid in "${TRACKED_PIDS[@]+"${TRACKED_PIDS[@]}"}"; do
    if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
      kill -TERM "${pid}" 2>/dev/null || true
      kill -KILL "${pid}" 2>/dev/null || true
    fi
  done

  if [[ -n "${WORK_TMP}" && -d "${WORK_TMP}" ]]; then
    local pid_file=""
    local file_pid=""
    while IFS= read -r pid_file; do
      [[ -f "${pid_file}" ]] || continue
      IFS= read -r file_pid < "${pid_file}" || true
      file_pid="${file_pid%$'\r'}"
      if [[ "${file_pid}" =~ ^[0-9]+$ ]] && kill -0 "${file_pid}" 2>/dev/null; then
        kill -TERM "${file_pid}" 2>/dev/null || true
        kill -KILL "${file_pid}" 2>/dev/null || true
      fi
    done < <(find "${WORK_TMP}" -type f -name 'app.pid' 2>/dev/null || true)

    chmod -R u+rwX "${WORK_TMP}" 2>/dev/null || true
    rm -rf "${WORK_TMP}"
  fi
}
trap cleanup EXIT

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --stack)
      if [[ "$#" -lt 2 || -z "$2" ]]; then
        log_error "--stack 缺少参数值"
        exit 1
      fi
      TARGET_STACK="$2"
      shift 2
      ;;
    *)
      log_error "未知参数：$1"
      usage >&2
      exit 1
      ;;
  esac
done

case "${TARGET_STACK}" in
  spring-boot-jar|vue3-pnpm|all) ;;
  *)
    log_error "不支持的 --stack 参数：${TARGET_STACK}（仅允许 spring-boot-jar、vue3-pnpm 或 all）"
    exit 1
    ;;
esac

is_windows_env() {
  case "$(uname -s 2>/dev/null || printf 'unknown')" in
    MINGW*|MSYS*|CYGWIN*) return 0 ;;
    *) return 1 ;;
  esac
}

prepare_symlink_capability() {
  if is_windows_env; then
    export MSYS="${MSYS:-winsymlinks:nativestrict}"
  fi

  local probe_dir="${WORK_TMP}/symlink-probe"
  mkdir -p "${probe_dir}/target"
  if ! ln -sfn "${probe_dir}/target" "${probe_dir}/link" 2>/dev/null || [[ ! -L "${probe_dir}/link" ]]; then
    log_error "当前环境不支持创建原生符号链接（Windows 下请开启开发者模式或配置 MSYS=winsymlinks:nativestrict）"
    exit 1
  fi
  rm -rf "${probe_dir}"
}

prepare_mock_tools() {
  local bin_dir="${WORK_TMP}/mock-bin"
  mkdir -p "${bin_dir}"

  cat > "${bin_dir}/systemctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${MOCK_ACTION_LOG:-}" ]]; then
  printf 'systemctl %s\n' "$*" >> "${MOCK_ACTION_LOG}"
fi
EOF

  cat > "${bin_dir}/nginx-test" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${MOCK_ACTION_LOG:-}" ]]; then
  printf 'nginx-test\n' >> "${MOCK_ACTION_LOG}"
fi
EOF

  cat > "${bin_dir}/nginx-reload" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${MOCK_ACTION_LOG:-}" ]]; then
  printf 'nginx-reload\n' >> "${MOCK_ACTION_LOG}"
fi
EOF

  cat > "${bin_dir}/java" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [[ -n "${MOCK_JAVA_LOG:-}" ]]; then
  printf '%s\n' "$*" >> "${MOCK_JAVA_LOG}"
fi

if command -v perl >/dev/null 2>&1; then
  # 通过 exec perl 重注册 SIGQUIT/SIGTERM（与真实 JVM 相同，不受后台 & 默认忽略 SIGQUIT 限制），并将原始参数保留在命令行供 /proc/pid/cmdline 核验
  exec perl -e '
    my $sig_log = $ENV{MOCK_JAVA_SIGNAL_LOG} // "";
    $SIG{TERM} = sub {
      if ($sig_log ne "" && open my $fh, ">>", $sig_log) {
        print $fh "received-SIGTERM\n";
        close $fh;
      }
      exit 143;
    };
    $SIG{QUIT} = sub {
      if ($sig_log ne "" && open my $fh, ">>", $sig_log) {
        print $fh "received-SIGQUIT\n";
        close $fh;
      }
    };
    while (1) {
      select(undef, undef, undef, 0.2);
    }
  ' -- "$*"
fi

on_term() {
  if [[ -n "${MOCK_JAVA_SIGNAL_LOG:-}" ]]; then
    printf 'received-SIGTERM\n' >> "${MOCK_JAVA_SIGNAL_LOG}"
  fi
  exit 143
}

trap on_term TERM

while true; do
  sleep 1 &
  wait "$!" || true
done
EOF

  cat > "${bin_dir}/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

hdr_file=""
url=""

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -D|--dump-header)
      hdr_file="$2"
      shift 2
      ;;
    --connect-timeout|--max-time|-m|-X|-o|-w)
      shift 2
      ;;
    -*)
      shift
      ;;
    *)
      url="$1"
      shift
      ;;
  esac
done

if [[ -n "${MOCK_CURL_LOG:-}" ]]; then
  printf '%s\n' "${url}" >> "${MOCK_CURL_LOG}"
fi

mode="${MOCK_CURL_MODE:-ok}"
if [[ "${mode}" == "fail" ]]; then
  exit 22
fi

if [[ "${url}" == *"/config.js" ]]; then
  if [[ -n "${hdr_file}" ]]; then
    if [[ "${mode}" == "no-nostore" ]]; then
      printf 'HTTP/1.1 200 OK\r\nContent-Type: application/javascript\r\n\r\n' > "${hdr_file}"
    else
      printf 'HTTP/1.1 200 OK\r\nContent-Type: application/javascript\r\nCache-Control: no-store, no-cache, must-revalidate\r\n\r\n' > "${hdr_file}"
    fi
  fi
  if [[ -n "${MOCK_CONFIG_JS_FILE:-}" && -f "${MOCK_CONFIG_JS_FILE}" ]]; then
    cat "${MOCK_CONFIG_JS_FILE}"
  else
    printf 'window.__APP_CONFIG__ = Object.freeze({});\n'
  fi
  exit 0
fi

if [[ "${url}" == *"/healthz" ]]; then
  printf 'ok\n'
  exit 0
fi

if [[ "${url}" == *"/actuator/health"* ]]; then
  printf '{"status":"UP"}\n'
  exit 0
fi

printf 'ok\n'
EOF

  chmod +x "${bin_dir}/systemctl" "${bin_dir}/nginx-test" "${bin_dir}/nginx-reload" "${bin_dir}/java" "${bin_dir}/curl"
}

assert_symlink_version() {
  local current_link="$1"
  local expected_version="$2"
  local actual=""

  if [[ ! -L "${current_link}" ]]; then
    log_error "current 不是有效符号链接：${current_link}"
    return 1
  fi
  actual="$(basename "$(readlink "${current_link}")")"
  if [[ "${actual}" != "${expected_version}" ]]; then
    log_error "软链版本断言失败：期望 ${expected_version}，实际 ${actual}（${current_link}）"
    return 1
  fi
}

assert_vue3_config_js() {
  local config_file="$1"
  local expected_version="$2"
  local expected_api_url="$3"
  local expected_title="$4"

  if [[ ! -f "${config_file}" ]]; then
    log_error "未生成运行时配置文件：${config_file}"
    return 1
  fi

  grep -Fq 'window.__APP_CONFIG__' "${config_file}"
  grep -Fq "${expected_api_url}" "${config_file}"
  grep -Fq "\"${expected_version}\"" "${config_file}"

  if command -v node >/dev/null 2>&1; then
    node --check "${config_file}"
    CONFIG_FILE="${config_file}" \
    EXPECTED_VERSION="${expected_version}" \
    EXPECTED_API_URL="${expected_api_url}" \
    EXPECTED_TITLE="${expected_title}" \
      node -e '
        const fs = require("fs");
        const vm = require("vm");
        const code = fs.readFileSync(process.env.CONFIG_FILE, "utf8");
        const sandbox = { window: {}, Object };
        vm.runInNewContext(code, sandbox);
        const cfg = sandbox.window.__APP_CONFIG__;
        if (!cfg || typeof cfg !== "object") throw new Error("missing __APP_CONFIG__");
        if (cfg.APP_VERSION !== process.env.EXPECTED_VERSION) {
          throw new Error("APP_VERSION mismatch: " + cfg.APP_VERSION);
        }
        if (cfg.APP_API_BASE_URL !== process.env.EXPECTED_API_URL) {
          throw new Error("APP_API_BASE_URL mismatch: " + cfg.APP_API_BASE_URL);
        }
        if (cfg.APP_TITLE !== process.env.EXPECTED_TITLE) {
          throw new Error("APP_TITLE mismatch: " + cfg.APP_TITLE);
        }
      '
  fi
}

verify_spring_boot_host_tier() {
  local tier="$1"
  local systemd_dir="${REPO_ROOT}/templates/spring-boot-jar/deploy/systemd/${tier}"
  local tier_work="${WORK_TMP}/sb-systemd-${tier}"
  local deploy_root="${tier_work}/opt/spring-boot-jar"
  local env_file="${tier_work}/etc/app.env"
  local artifacts_dir="${tier_work}/artifacts"
  local action_log="${tier_work}/actions.log"
  local curl_log="${tier_work}/curl.log"
  local bin_dir="${WORK_TMP}/mock-bin"

  mkdir -p "${tier_work}/etc" "${artifacts_dir}"

  local real_jar="${REPO_ROOT}/templates/spring-boot-jar/app/target/app.jar"
  local jar_v1="${artifacts_dir}/app-v1.0.0.jar"
  local jar_v2="${artifacts_dir}/app-v1.1.0.jar"
  local jar_v3="${artifacts_dir}/app-v1.2.0.jar"

  if [[ -f "${real_jar}" && -s "${real_jar}" ]]; then
    cp -f "${real_jar}" "${jar_v1}"
  else
    printf 'spring-boot-jar-artifact-v1.0.0\n' > "${jar_v1}"
  fi
  printf 'spring-boot-jar-artifact-v1.1.0\n' > "${jar_v2}"
  printf 'spring-boot-jar-artifact-v1.2.0\n' > "${jar_v3}"

  if [[ "${tier}" == "quickstart" ]]; then
    printf 'SERVER_PORT=18080\nAPP_ENV=%s\n' "${tier}" > "${env_file}"
  else
    printf 'SERVER_PORT=18080\nMANAGEMENT_SERVER_PORT=18081\nAPP_ENV=%s\n' "${tier}" > "${env_file}"
  fi
  chmod 0640 "${env_file}"

  unset APP_HOME DEPLOY_ROOT APP_JAR SERVER_PORT MANAGEMENT_SERVER_PORT APP_ENV || true

  export DEPLOY_ROOT="${deploy_root}"
  export ENV_FILE="${env_file}"
  export SYSTEMCTL_CMD="${bin_dir}/systemctl"
  export SKIP_SYSTEMCTL="false"
  export SKIP_CHOWN="true"
  export RUN_HEALTHCHECK="true"
  export CURL_CMD="${bin_dir}/curl"
  export HEALTHCHECK_RETRIES="1"
  export HEALTHCHECK_INTERVAL="1"
  export MOCK_ACTION_LOG="${action_log}"
  export MOCK_CURL_LOG="${curl_log}"
  export MOCK_CURL_MODE="ok"

  # 1. 首次发布 v1.0.0
  bash "${systemd_dir}/deploy.sh" "${jar_v1}" "v1.0.0" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.0.0"
  cmp -s "${deploy_root}/current/app.jar" "${jar_v1}"
  grep -Fq 'systemctl daemon-reload' "${action_log}"
  grep -Fq 'systemctl restart spring-boot-jar.service' "${action_log}"

  if [[ "${tier}" == "quickstart" ]]; then
    grep -Fq 'http://127.0.0.1:18080/actuator/health' "${curl_log}"
  else
    grep -Fq 'http://127.0.0.1:18081/actuator/health/readiness' "${curl_log}"
  fi

  # 2. 二次升级 v1.1.0
  bash "${systemd_dir}/deploy.sh" "${jar_v2}" "v1.1.0" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.1.0"
  cmp -s "${deploy_root}/current/app.jar" "${jar_v2}"

  # 3. 验证防重复覆盖同版本保护
  if bash "${systemd_dir}/deploy.sh" "${jar_v2}" "v1.1.0" >/dev/null 2>&1; then
    log_error "Spring Boot systemd ${tier} 未阻断重复发布同版本 v1.1.0"
    return 1
  fi

  # 4. 健康检查脚本独立正反例实测
  bash "${systemd_dir}/healthcheck.sh" >/dev/null
  if MOCK_CURL_MODE="fail" bash "${systemd_dir}/healthcheck.sh" >/dev/null 2>&1; then
    log_error "Spring Boot systemd ${tier} healthcheck.sh 在异常响应时未返回非零退出码"
    return 1
  fi

  # 5. 三级回滚全链路（自动回滚 + 指定版本回滚）
  local list_out=""
  list_out="$(bash "${systemd_dir}/rollback.sh" --list)"
  grep -Fq '* v1.1.0 (current)' <<< "${list_out}"
  grep -Fq 'v1.0.0' <<< "${list_out}"

  bash "${systemd_dir}/rollback.sh" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.0.0"
  cmp -s "${deploy_root}/current/app.jar" "${jar_v1}"

  bash "${systemd_dir}/deploy.sh" "${jar_v3}" "v1.2.0" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.2.0"

  bash "${systemd_dir}/rollback.sh" "v1.1.0" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.1.0"
  cmp -s "${deploy_root}/current/app.jar" "${jar_v2}"

  log_pass "Spring Boot 3 systemd 托管全链路演练通过 [${tier}]"
}

verify_spring_boot_shell_tier() {
  local tier="$1"
  local shell_dir="${REPO_ROOT}/templates/spring-boot-jar/deploy/shell/${tier}"
  local tier_work="${WORK_TMP}/sb-shell-${tier}"
  local app_home="${tier_work}/app-home"
  local env_file="${app_home}/config/app.env"
  local artifacts_dir="${tier_work}/artifacts"
  local java_log="${tier_work}/java.log"
  local signal_log="${tier_work}/signal.log"
  local curl_log="${tier_work}/curl.log"
  local bin_dir="${WORK_TMP}/mock-bin"

  mkdir -p "${app_home}/config" "${artifacts_dir}"

  local real_jar="${REPO_ROOT}/templates/spring-boot-jar/app/target/app.jar"
  local jar_v1="${artifacts_dir}/app-v1.0.0.jar"
  local jar_v2="${artifacts_dir}/app-v1.1.0.jar"
  local jar_v3="${artifacts_dir}/app-v1.2.0.jar"
  local jar_bad="${artifacts_dir}/app-v1.2.0-bad.jar"

  if [[ -f "${real_jar}" && -s "${real_jar}" ]]; then
    cp -f "${real_jar}" "${jar_v1}"
  else
    printf 'spring-boot-shell-v1.0.0\n' > "${jar_v1}"
  fi
  printf 'spring-boot-shell-v1.1.0\n' > "${jar_v2}"
  printf 'spring-boot-shell-v1.2.0\n' > "${jar_v3}"
  printf 'spring-boot-shell-v1.2.0-bad\n' > "${jar_bad}"

  unset APP_HOME DEPLOY_ROOT APP_JAR SERVER_PORT MANAGEMENT_SERVER_PORT APP_ENV \
    JAVA_OPTS JAVA_AGENT_OPTS APP_OPTS DEBUG_ENABLED || true

  export APP_HOME="${app_home}"
  export ENV_FILE="${env_file}"
  export JAVA_CMD="${bin_dir}/java"
  export CURL_CMD="${bin_dir}/curl"
  export STOP_TIMEOUT="5"
  export HEALTHCHECK_RETRIES="1"
  export HEALTHCHECK_INTERVAL="1"
  export RUN_HEALTHCHECK="true"
  export MOCK_JAVA_LOG="${java_log}"
  export MOCK_JAVA_SIGNAL_LOG="${signal_log}"
  export MOCK_CURL_LOG="${curl_log}"
  export MOCK_CURL_MODE="ok"

  if [[ "${tier}" == "quickstart" ]]; then
    cat > "${env_file}" <<'EOF'
SERVER_PORT=18090
JAVA_OPTS="-Xms64m -Xmx128m"
APP_ENV=quickstart
EOF
    cp -f "${jar_v1}" "${app_home}/app.jar"

    bash "${shell_dir}/app.sh" start >/dev/null
    local pid1=""
    IFS= read -r pid1 < "${app_home}/run/app.pid"
    TRACKED_PIDS+=("${pid1}")
    bash "${shell_dir}/app.sh" status >/dev/null

    # 重复启动应幂等跳过且维持原 PID
    bash "${shell_dir}/app.sh" start >/dev/null
    local pid2=""
    IFS= read -r pid2 < "${app_home}/run/app.pid"
    if [[ "${pid1}" != "${pid2}" ]]; then
      log_error "Shell quickstart 重复 start 改变了进程 PID（${pid1} -> ${pid2}）"
      return 1
    fi

    bash "${shell_dir}/healthcheck.sh" >/dev/null
    grep -Fq 'http://127.0.0.1:18090/actuator/health' "${curl_log}"
    if MOCK_CURL_MODE="fail" bash "${shell_dir}/healthcheck.sh" >/dev/null 2>&1; then
      log_error "Shell quickstart healthcheck.sh 失败时未退出非零"
      return 1
    fi

    bash "${shell_dir}/app.sh" stop >/dev/null
    grep -Fq 'received-SIGTERM' "${signal_log}"
    if bash "${shell_dir}/app.sh" status >/dev/null 2>&1; then
      log_error "Shell quickstart stop 后 status 仍返回运行中"
      return 1
    fi

    log_pass "Spring Boot 3 Shell 脚本托管全链路演练通过 [${tier}]"
    return 0
  fi

  cat > "${env_file}" <<EOF
SERVER_PORT=18090
MANAGEMENT_SERVER_PORT=18091
APP_ENV=${tier}
JAVA_AGENT_OPTS="-javaagent:/opt/agent/mock.jar"
JAVA_OPTS="-Xmx256m"
APP_OPTS="--app.probe.secret=SUPER_SECRET_123"
GC_LOG_ENABLED=true
OOM_DUMP_ENABLED=true
DEBUG_ENABLED=true
EOF
  chmod 0600 "${env_file}"

  # 非 Windows 环境验证 hardened 严拒 other 可读的 ENV_FILE（例如 0644）
  if [[ "${tier}" == "hardened" ]] && ! is_windows_env; then
    chmod 0644 "${env_file}"
    if bash "${shell_dir}/deploy.sh" "${jar_v1}" "v1.0.0" >/dev/null 2>&1; then
      log_error "Shell hardened 未拒绝权限过于宽松的 env 文件（0644）"
      return 1
    fi
    chmod 0600 "${env_file}"
  fi

  # 1. 首次发布 v1.0.0 并校验 4 层参数、日志脱敏与线程抓栈
  local deploy_out=""
  deploy_out="$(bash "${shell_dir}/deploy.sh" "${jar_v1}" "v1.0.0")"
  assert_symlink_version "${app_home}/current" "v1.0.0"
  cmp -s "${app_home}/current/app.jar" "${jar_v1}"
  bash "${shell_dir}/app.sh" status >/dev/null

  local running_pid=""
  IFS= read -r running_pid < "${app_home}/run/app.pid"
  TRACKED_PIDS+=("${running_pid}")

  grep -Fq -- '-XX:+UseG1GC' "${java_log}"
  grep -Fq -- '-javaagent:/opt/agent/mock.jar' "${java_log}"
  grep -Fq -- '-Xmx256m' "${java_log}"
  grep -Fq -- '-Xlog:gc*' "${java_log}"
  grep -Fq -- '-XX:+HeapDumpOnOutOfMemoryError' "${java_log}"
  grep -Fq 'http://127.0.0.1:18091/actuator/health/readiness' "${curl_log}"

  if [[ "${tier}" == "hardened" ]]; then
    if grep -Fq 'agentlib:jdwp' "${java_log}"; then
      log_error "Shell hardened 意外装配了 JDWP 远程调试参数"
      return 1
    fi
    if ! grep -Fq '[INFO] java' <<< "${deploy_out}"; then
      log_error "Shell hardened 输出缺少启动参数回显"
      return 1
    fi
    if grep -Fq 'SUPER_SECRET_123' <<< "${deploy_out}"; then
      log_error "Shell hardened 启动回显未脱敏敏感参数"
      return 1
    fi
  else
    grep -Fq 'agentlib:jdwp' "${java_log}"
  fi

  bash "${shell_dir}/app.sh" dump >/dev/null
  sleep 0.2 2>/dev/null || sleep 1
  grep -Fq 'received-SIGQUIT' "${signal_log}"
  bash "${shell_dir}/app.sh" status >/dev/null

  # 2. 二次升级 v1.1.0 与重复发布拦截
  bash "${shell_dir}/deploy.sh" "${jar_v2}" "v1.1.0" >/dev/null
  assert_symlink_version "${app_home}/current" "v1.1.0"
  cmp -s "${app_home}/current/app.jar" "${jar_v2}"
  IFS= read -r running_pid < "${app_home}/run/app.pid"
  TRACKED_PIDS+=("${running_pid}")

  if bash "${shell_dir}/deploy.sh" "${jar_v2}" "v1.1.0" >/dev/null 2>&1; then
    log_error "Shell ${tier} 未阻断重复发布同版本 v1.1.0"
    return 1
  fi

  # 3. 回滚与指定版本回滚
  local list_out=""
  list_out="$(bash "${shell_dir}/rollback.sh" --list)"
  grep -Fq '* v1.1.0 (current)' <<< "${list_out}"
  grep -Fq 'v1.0.0' <<< "${list_out}"

  bash "${shell_dir}/rollback.sh" >/dev/null
  assert_symlink_version "${app_home}/current" "v1.0.0"
  cmp -s "${app_home}/current/app.jar" "${jar_v1}"
  IFS= read -r running_pid < "${app_home}/run/app.pid"
  TRACKED_PIDS+=("${running_pid}")

  bash "${shell_dir}/deploy.sh" "${jar_v3}" "v1.2.0" >/dev/null
  assert_symlink_version "${app_home}/current" "v1.2.0"
  IFS= read -r running_pid < "${app_home}/run/app.pid"
  TRACKED_PIDS+=("${running_pid}")

  bash "${shell_dir}/rollback.sh" "v1.1.0" >/dev/null
  assert_symlink_version "${app_home}/current" "v1.1.0"
  cmp -s "${app_home}/current/app.jar" "${jar_v2}"
  IFS= read -r running_pid < "${app_home}/run/app.pid"
  TRACKED_PIDS+=("${running_pid}")

  # 4. hardened 专属：探针失败自动回滚与审计日志校验
  if [[ "${tier}" == "hardened" ]]; then
    if MOCK_CURL_MODE="fail" bash "${shell_dir}/deploy.sh" "${jar_bad}" "v1.2.0-bad" >/dev/null 2>&1; then
      log_error "Shell hardened 健康检查失败时未退出非零"
      return 1
    fi
    assert_symlink_version "${app_home}/current" "v1.1.0"
    cmp -s "${app_home}/current/app.jar" "${jar_v2}"
    grep -Fq 'auto-rollback | v1.2.0-bad->v1.1.0' "${app_home}/deploy-history.log"
    IFS= read -r running_pid < "${app_home}/run/app.pid"
    TRACKED_PIDS+=("${running_pid}")
    bash "${shell_dir}/app.sh" status >/dev/null
  fi

  # 5. 优雅停止并清理后台测试桩进程
  bash "${shell_dir}/app.sh" stop >/dev/null
  grep -Fq 'received-SIGTERM' "${signal_log}"
  if bash "${shell_dir}/app.sh" status >/dev/null 2>&1; then
    log_error "Shell ${tier} stop 后进程仍存活"
    return 1
  fi

  log_pass "Spring Boot 3 Shell 脚本托管全链路演练通过 [${tier}]"
}

verify_vue3_host_tier() {
  local tier="$1"
  local systemd_dir="${REPO_ROOT}/templates/vue3-pnpm/deploy/systemd/${tier}"
  local tier_work="${WORK_TMP}/vue-${tier}"
  local deploy_root="${tier_work}/opt/vue3-pnpm"
  local env_file="${tier_work}/etc/app.env"
  local dist_v1="${tier_work}/dist-v1"
  local dist_v2="${tier_work}/dist-v2"
  local dist_bad="${tier_work}/dist-bad"
  local action_log="${tier_work}/actions.log"
  local curl_log="${tier_work}/curl.log"
  local bin_dir="${WORK_TMP}/mock-bin"
  local title_v1='Vue3演练 "门户" & <v1>'
  local title_v2='Vue3演练 "门户" & <v2>'

  mkdir -p "${tier_work}/etc" "${dist_v1}/assets" "${dist_v2}/assets" "${dist_bad}/assets"

  cat > "${dist_v1}/index.html" <<'EOF'
<!doctype html><html lang="zh-CN"><head><script src="/config.js"></script></head><body><div id="app">v1.0.0</div></body></html>
EOF
  printf 'console.log("v1");\n' > "${dist_v1}/assets/app-v1.js"

  cat > "${dist_v2}/index.html" <<'EOF'
<!doctype html><html lang="zh-CN"><head><script src="/config.js"></script></head><body><div id="app">v1.1.0</div></body></html>
EOF
  printf 'console.log("v2");\n' > "${dist_v2}/assets/app-v2.js"

  cat > "${dist_bad}/index.html" <<'EOF'
<!doctype html><html lang="zh-CN"><head><script src="/config.js"></script></head><body><div id="app">v1.2.0-bad</div></body></html>
EOF

  cat > "${env_file}" <<EOF
NGINX_PORT=18088
APP_TITLE=${title_v1}
APP_ENV=staging
APP_API_BASE_URL=https://api-v1.example.com
EOF
  chmod 0640 "${env_file}"

  # 隔离环境参数覆盖：避免宿主机现有环境变量意外穿透覆盖 env_file 解析值
  unset APP_TITLE APP_VERSION APP_ENV APP_API_BASE_URL || true

  export DEPLOY_ROOT="${deploy_root}"
  export ENV_FILE="${env_file}"
  export NGINX_TEST_CMD="${bin_dir}/nginx-test"
  export NGINX_RELOAD_CMD="${bin_dir}/nginx-reload"
  export SKIP_NGINX_RELOAD="false"
  export ALLOW_OVERWRITE="false"
  export CURL_CMD="${bin_dir}/curl"
  export HEALTHCHECK_RETRIES="1"
  export HEALTHCHECK_INTERVAL="1"
  export MOCK_ACTION_LOG="${action_log}"
  export MOCK_CURL_LOG="${curl_log}"
  export MOCK_CURL_MODE="ok"

  # 1. 首次发布 v1.0.0
  bash "${systemd_dir}/deploy.sh" "v1.0.0" "${dist_v1}" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.0.0"
  cmp -s "${deploy_root}/current/index.html" "${dist_v1}/index.html"
  grep -Fq 'nginx-test' "${action_log}"
  grep -Fq 'nginx-reload' "${action_log}"

  if [[ "${tier}" != "quickstart" ]]; then
    assert_vue3_config_js "${deploy_root}/current/config.js" "v1.0.0" "https://api-v1.example.com" "${title_v1}"
  fi

  # 2. 更新配置并二次升级 v1.1.0
  cat > "${env_file}" <<EOF
NGINX_PORT=18088
APP_TITLE=${title_v2}
APP_ENV=production
APP_API_BASE_URL=https://api-v2.example.com
EOF
  chmod 0640 "${env_file}"

  bash "${systemd_dir}/deploy.sh" "v1.1.0" "${dist_v2}" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.1.0"
  cmp -s "${deploy_root}/current/index.html" "${dist_v2}/index.html"

  if [[ "${tier}" != "quickstart" ]]; then
    assert_vue3_config_js "${deploy_root}/current/config.js" "v1.1.0" "https://api-v2.example.com" "${title_v2}"
  fi
  assert_symlink_version "${deploy_root}/previous" "v1.0.0"

  # 3. 重复发布保护
  if bash "${systemd_dir}/deploy.sh" "v1.1.0" "${dist_v2}" >/dev/null 2>&1; then
    log_error "Vue 3 ${tier} 未阻断重复发布同版本 v1.1.0"
    return 1
  fi

  # 4. 健康检查正反例实测
  if [[ "${tier}" == "quickstart" ]]; then
    bash "${systemd_dir}/healthcheck.sh" >/dev/null
    grep -Fq 'http://127.0.0.1:18088/healthz' "${curl_log}"
  else
    MOCK_CONFIG_JS_FILE="${deploy_root}/current/config.js" \
    CHECK_CONFIG_URL="http://127.0.0.1:18088/config.js" \
      bash "${systemd_dir}/healthcheck.sh" >/dev/null
  fi

  if MOCK_CURL_MODE="fail" bash "${systemd_dir}/healthcheck.sh" >/dev/null 2>&1; then
    log_error "Vue 3 ${tier} healthcheck.sh 在失败状态下未返回非零退出码"
    return 1
  fi

  # 5. 三级回滚链路与加固审计自动回滚实测
  bash "${systemd_dir}/rollback.sh" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.0.0"
  cmp -s "${deploy_root}/current/index.html" "${dist_v1}/index.html"
  if [[ "${tier}" != "quickstart" ]]; then
    assert_vue3_config_js "${deploy_root}/current/config.js" "v1.0.0" "https://api-v1.example.com" "${title_v1}"
  fi

  bash "${systemd_dir}/rollback.sh" "v1.1.0" >/dev/null
  assert_symlink_version "${deploy_root}/current" "v1.1.0"
  cmp -s "${deploy_root}/current/index.html" "${dist_v2}/index.html"
  if [[ "${tier}" != "quickstart" ]]; then
    assert_vue3_config_js "${deploy_root}/current/config.js" "v1.1.0" "https://api-v2.example.com" "${title_v2}"
  fi

  if [[ "${tier}" == "hardened" ]]; then
    if MOCK_CURL_MODE="no-nostore" \
       MOCK_CONFIG_JS_FILE="${deploy_root}/current/config.js" \
       CHECK_CONFIG_URL="http://127.0.0.1:18088/config.js" \
       bash "${systemd_dir}/healthcheck.sh" >/dev/null 2>&1; then
      log_error "Vue 3 hardened healthcheck.sh 未拦截缺少 Cache-Control: no-store 的响应"
      return 1
    fi

    if AUTO_HEALTHCHECK="true" MOCK_CURL_MODE="fail" bash "${systemd_dir}/deploy.sh" "v1.2.0-bad" "${dist_bad}" >/dev/null 2>&1; then
      log_error "Vue 3 hardened AUTO_HEALTHCHECK 失败时应退出非零"
      return 1
    fi
    assert_symlink_version "${deploy_root}/current" "v1.1.0"
    grep -Fq 'auto-rollback | v1.2.0-bad->v1.1.0' "${deploy_root}/deploy-history.log"
  fi

  log_pass "Vue 3 systemd 托管全链路演练通过 [${tier}]"
}

main() {
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    log_error "禁止以 root（UID 0）身份执行宿主机演练：spring-boot-jar/shell/hardened 安全策略强制禁止 root 运行"
    log_error "请切换普通非 root 用户后重试（例如：su - <普通用户> -c \"cd '${REPO_ROOT}' && bash scripts/verify-host.sh --stack ${TARGET_STACK}\" 或 runuser -u <普通用户> -- bash scripts/verify-host.sh --stack ${TARGET_STACK}）"
    exit 1
  fi

  WORK_TMP="$(mktemp -d)"
  prepare_symlink_capability
  prepare_mock_tools

  local tier=""
  if [[ "${TARGET_STACK}" == "spring-boot-jar" || "${TARGET_STACK}" == "all" ]]; then
    for tier in quickstart production hardened; do
      verify_spring_boot_host_tier "${tier}"
      verify_spring_boot_shell_tier "${tier}"
    done
  fi

  if [[ "${TARGET_STACK}" == "vue3-pnpm" || "${TARGET_STACK}" == "all" ]]; then
    for tier in quickstart production hardened; do
      verify_vue3_host_tier "${tier}"
    done
  fi

  log_info "宿主机托管全链路隔离演练全部通过（--stack ${TARGET_STACK}）"
}

main "$@"
