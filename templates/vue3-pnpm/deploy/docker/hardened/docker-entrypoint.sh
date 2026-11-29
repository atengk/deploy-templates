#!/bin/sh
# 生成 Vue 3 运行时配置脚本，校验只读安全挂载与 Nginx 配置并启动 Nginx 服务。
#
# @author Ateng
# @since 2026-11-28

set -eu

RUNTIME_DIR="${APP_RUNTIME_CONFIG_DIR:-/tmp/app-runtime}"
RUNTIME_FILE="${APP_RUNTIME_CONFIG_FILE:-${RUNTIME_DIR}/config.js}"
NGINX_TEMP_DIR="${NGINX_TEMP_DIR:-/tmp/nginx}"

# 1. 确保并校验运行时配置与 Nginx 全量临时子目录在可写挂载下就绪
if ! mkdir -p "${RUNTIME_DIR}" \
  "${NGINX_TEMP_DIR}/client_temp" \
  "${NGINX_TEMP_DIR}/proxy_temp" \
  "${NGINX_TEMP_DIR}/fastcgi_temp" \
  "${NGINX_TEMP_DIR}/uwsgi_temp" \
  "${NGINX_TEMP_DIR}/scgi_temp" 2>/dev/null; then
  printf '[ERROR] 无法初始化运行期临时目录（%s 或 %s），请检查 --read-only 下的 /tmp tmpfs/emptyDir 挂载\n' "${RUNTIME_DIR}" "${NGINX_TEMP_DIR}" >&2
  exit 1
fi

if [ ! -w "${RUNTIME_DIR}" ] || [ ! -w "${NGINX_TEMP_DIR}" ]; then
  printf '[ERROR] 运行期目录不可写（%s / %s），请确认 UID 101 具备 /tmp 写权限\n' "${RUNTIME_DIR}" "${NGINX_TEMP_DIR}" >&2
  exit 1
fi

# 2. 通过 awk ENVIRON 安全读取并转义环境变量，避免 Shell 展开与 XSS 注入风险
LC_ALL=C awk '
function trim(s) {
  gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", s)
  return s
}
function escape_js(s,    i, n, c, out) {
  out = ""
  n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == "\\")      out = out "\\\\"
    else if (c == "\"") out = out "\\\""
    else if (c == "\n") out = out "\\n"
    else if (c == "\r") out = out "\\r"
    else if (c == "\t") out = out "\\t"
    else if (c == "\b") out = out "\\b"
    else if (c == "\f") out = out "\\f"
    else if (c == "<")  out = out "\\u003c"
    else if (c == ">")  out = out "\\u003e"
    else if (c == "&")  out = out "\\u0026"
    else                out = out c
  }
  return out
}
BEGIN {
  split("APP_TITLE APP_VERSION APP_ENV APP_API_BASE_URL", keys, " ")
  count = 0
  for (i = 1; i <= 4; i++) {
    k = keys[i]
    v = trim(ENVIRON[k])
    if (v != "") {
      count++
      entries[count] = sprintf("  %s: \"%s\"", k, escape_js(v))
    }
  }
  print "// 由容器启动入口在运行时动态生成，禁止浏览器缓存。"
  if (count == 0) {
    print "window.__APP_CONFIG__ = Object.freeze({});"
  } else {
    print "window.__APP_CONFIG__ = Object.freeze({"
    for (i = 1; i <= count; i++) {
      if (i < count) printf "%s,\n", entries[i]
      else printf "%s\n", entries[i]
    }
    print "});"
  }
}
' > "${RUNTIME_FILE}.tmp"

mv "${RUNTIME_FILE}.tmp" "${RUNTIME_FILE}"

injected_keys=""
for key in APP_TITLE APP_VERSION APP_ENV APP_API_BASE_URL; do
  val="$(printenv "${key}" 2>/dev/null || true)"
  if [ -n "${val}" ]; then
    if [ -n "${injected_keys}" ]; then
      injected_keys="${injected_keys}, ${key}"
    else
      injected_keys="${key}"
    fi
  fi
done
printf '[INFO] 已生成只读兼容运行时配置 %s（注入字段：%s；APP_ENV=%s；APP_VERSION=%s）\n' \
  "${RUNTIME_FILE}" "${injected_keys:-无（回退构建期默认值）}" "${APP_ENV:-未覆盖}" "${APP_VERSION:-构建期注入}"

# 3. 启动前执行 Nginx 配置校验，随后移交控制权给 PID 1
if [ "$#" -eq 0 ]; then
  set -- nginx -g "daemon off;"
fi

if [ "${1:-}" = "nginx" ]; then
  if ! nginx -t -q >/dev/null 2>&1; then
    printf '[ERROR] Nginx 配置语法校验失败：\n' >&2
    nginx -t >&2 || true
    exit 1
  fi
fi

exec "$@"
