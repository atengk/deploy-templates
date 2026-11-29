#!/usr/bin/env bash
# OpenJDK 21 JRE 基础运行镜像一键构建、容器基线验收与 Trivy 漏洞扫描脚本。
#
# @author Ateng
# @since 2026-11-28

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

IMAGE_REPO="${IMAGE_REPO:-ghcr.io/atengk/openjdk21-jre}"
IMAGE_TAG="${IMAGE_TAG:-21-bookworm}"
BASE_IMAGE="${BASE_IMAGE:-debian:bookworm-slim}"
JRE_IMAGE="${JRE_IMAGE:-eclipse-temurin:21-jre}"
APT_MIRROR="${APT_MIRROR:-deb.debian.org}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
BUILDX_BUILDER="${BUILDX_BUILDER:-multiarch}"

PUSH_MULTIARCH="false"
RUN_VERIFY="true"
RUN_SCAN="false"
VERIFY_ONLY="false"
NO_CACHE="false"

usage() {
  cat <<'EOF'
用法：build.sh [选项]

选项：
  --repo <仓库地址>         镜像仓库路径（默认：ghcr.io/atengk/openjdk21-jre）
  --tag <标签>              镜像标签，生产建议使用不可变版本号（默认：21-bookworm）
  --base-image <镜像>       底层 OS 镜像（默认：debian:bookworm-slim）
  --jre-image <镜像>        上游 JRE 镜像（默认：eclipse-temurin:21-jre）
  --apt-mirror <域名>       Debian APT 镜像源域名（默认：deb.debian.org，国内可设为 mirrors.aliyun.com）
  --platforms <平台列表>    多架构构建目标平台（默认：linux/amd64,linux/arm64）
  --builder <名称>          buildx builder 名称（默认：multiarch）
  --push                    启用 buildx 多架构构建并附带 SBOM/Provenance 直接推送至仓库
  --scan                    构建后调用 trivy 执行 HIGH,CRITICAL 漏洞扫描
  --verify-only             跳过构建，仅对本地已有镜像执行全套容器验收断言
  --no-verify               跳过构建后自动验收
  --no-cache                构建时禁用缓存（--no-cache）
  -h, --help                显示本帮助信息
EOF
}

parse_args() {
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      --repo)
        [[ "$#" -ge 2 && -n "$2" ]] || { echo "[ERROR] --repo 缺少参数值" >&2; exit 1; }
        IMAGE_REPO="$2"; shift 2
        ;;
      --tag)
        [[ "$#" -ge 2 && -n "$2" ]] || { echo "[ERROR] --tag 缺少参数值" >&2; exit 1; }
        IMAGE_TAG="$2"; shift 2
        ;;
      --base-image)
        [[ "$#" -ge 2 && -n "$2" ]] || { echo "[ERROR] --base-image 缺少参数值" >&2; exit 1; }
        BASE_IMAGE="$2"; shift 2
        ;;
      --jre-image)
        [[ "$#" -ge 2 && -n "$2" ]] || { echo "[ERROR] --jre-image 缺少参数值" >&2; exit 1; }
        JRE_IMAGE="$2"; shift 2
        ;;
      --apt-mirror)
        [[ "$#" -ge 2 && -n "$2" ]] || { echo "[ERROR] --apt-mirror 缺少参数值" >&2; exit 1; }
        APT_MIRROR="$2"; shift 2
        ;;
      --platforms)
        [[ "$#" -ge 2 && -n "$2" ]] || { echo "[ERROR] --platforms 缺少参数值" >&2; exit 1; }
        PLATFORMS="$2"; shift 2
        ;;
      --builder)
        [[ "$#" -ge 2 && -n "$2" ]] || { echo "[ERROR] --builder 缺少参数值" >&2; exit 1; }
        BUILDX_BUILDER="$2"; shift 2
        ;;
      --push)        PUSH_MULTIARCH="true"; shift ;;
      --scan)        RUN_SCAN="true"; shift ;;
      --verify-only) VERIFY_ONLY="true"; shift ;;
      --no-verify)   RUN_VERIFY="false"; shift ;;
      --no-cache)    NO_CACHE="true"; shift ;;
      -h|--help)     usage; exit 0 ;;
      *)
        echo "[ERROR] 未知参数：$1" >&2
        usage >&2
        exit 1
        ;;
    esac
  done
}

build_image() {
  local -a common_args=(
    --file "${SCRIPT_DIR}/Dockerfile"
    --build-arg "BASE_IMAGE=${BASE_IMAGE}"
    --build-arg "JRE_IMAGE=${JRE_IMAGE}"
    --build-arg "APT_MIRROR=${APT_MIRROR}"
    --build-arg "IMAGE_VERSION=${IMAGE_TAG}"
    --build-arg "BUILD_DATE=${BUILD_DATE}"
    --build-arg "VCS_REF=${VCS_REF}"
    --tag "${FULL_IMAGE}"
  )

  if [[ "${NO_CACHE}" == "true" ]]; then
    common_args+=(--no-cache)
  fi

  echo "[INFO] 开始构建 OpenJDK 21 JRE 基础运行镜像：${FULL_IMAGE}"
  echo "[INFO] BASE_IMAGE=${BASE_IMAGE} | JRE_IMAGE=${JRE_IMAGE} | APT_MIRROR=${APT_MIRROR}"

  if [[ "${PUSH_MULTIARCH}" == "true" ]]; then
    if ! docker buildx inspect "${BUILDX_BUILDER}" >/dev/null 2>&1; then
      echo "[INFO] 初始化 buildx builder：${BUILDX_BUILDER}"
      docker buildx create --name "${BUILDX_BUILDER}" --driver docker-container --use
    else
      docker buildx use "${BUILDX_BUILDER}"
    fi
    docker buildx inspect --bootstrap >/dev/null

    docker buildx build \
      "${common_args[@]}" \
      --platform "${PLATFORMS}" \
      --sbom=true \
      --provenance=mode=max \
      --push \
      "${SCRIPT_DIR}"
    echo "[PASS] 多架构基础运行镜像已推送：${FULL_IMAGE}"
  else
    DOCKER_BUILDKIT=1 docker build "${common_args[@]}" "${SCRIPT_DIR}"
    echo "[PASS] 本地基础运行镜像构建完成：${FULL_IMAGE}"
  fi
}

verify_image() {
  echo "[INFO] 开始执行 OpenJDK 21 JRE 容器基线验收断言：${FULL_IMAGE}"

  # 容器内部命令刻意保留单引号延迟展开，避免宿主机提前替换环境变量
  # shellcheck disable=SC2016
  docker run --rm --entrypoint sh "${FULL_IMAGE}" -c '
    set -eu
    echo "--- [1/8] 校验非 root 运行身份 (10001:10001) ---"
    test "$(id -u)" = "10001"
    test "$(id -g)" = "10001"

    echo "--- [2/8] 校验只读代码层与读写分离目录权限 ---"
    test ! -w /opt/jdk
    test ! -w /opt/app
    test ! -w /opt/app/config
    test -w /opt/app/data
    test -w /opt/app/logs
    test -w /opt/app/tmp

    echo "--- [3/8] 校验无残留 SUID/SGID 特权文件 ---"
    suid_files="$(find / -xdev -perm /6000 -type f 2>/dev/null || true)"
    if [ -n "${suid_files}" ]; then
      echo "[FAIL] 检测到残留 SUID/SGID 文件：" >&2
      echo "${suid_files}" >&2
      exit 1
    fi

    echo "--- [4/8] 校验 Java 21 版本 ---"
    java_ver="$(java -version 2>&1)"
    printf "%s\n" "${java_ver}" | grep -qE "\"21\."

    echo "--- [5/8] 校验时区 Asia/Shanghai ---"
    test "$(cat /etc/timezone)" = "Asia/Shanghai"

    echo "--- [6/8] 校验中文 Locale zh_CN.UTF-8 ---"
    locale | grep -qi "LANG=zh_CN.UTF-8"
    locale | grep -qi "LC_ALL=zh_CN.UTF-8"

    echo "--- [7/8] 校验中文字体可用 ---"
    zh_fonts="$(fc-list :lang=zh)"
    test -n "${zh_fonts}"

    echo "--- [8/8] 校验 tini 与 curl 可用 ---"
    /usr/bin/tini --version >/dev/null
    curl --version >/dev/null
  '

  # shellcheck disable=SC2016
  docker run --rm --entrypoint sh \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=64m \
    --tmpfs /opt/app/tmp:rw,noexec,nosuid,size=64m,uid=10001,gid=10001,mode=0750 \
    --cap-drop=ALL \
    --security-opt=no-new-privileges:true \
    "${FULL_IMAGE}" -c 'set -eu; test -w /opt/app/tmp; java -version >/dev/null 2>&1; fc_err="$(fc-list :lang=zh 2>&1 >/dev/null)"; test -z "${fc_err}"'

  local default_entry_out=""
  default_entry_out="$(docker run --rm "${FULL_IMAGE}" 2>&1)"
  grep -qE '"21\.' <<< "${default_entry_out}"

  local img_ver=""
  local img_base=""
  img_ver="$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' "${FULL_IMAGE}")"
  img_base="$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.base.name"}}' "${FULL_IMAGE}")"
  test -n "${img_ver}"
  test -n "${img_base}"

  echo "[PASS] OpenJDK 21 JRE 基础运行镜像全部基线验收通过：${FULL_IMAGE}"
}

scan_image() {
  if ! command -v trivy >/dev/null 2>&1; then
    echo "[WARN] 未检测到 trivy 命令，跳过本地漏洞扫描" >&2
    return 0
  fi

  echo "[INFO] 开始执行 Trivy 漏洞扫描（HIGH,CRITICAL）：${FULL_IMAGE}"
  trivy image --severity HIGH,CRITICAL "${FULL_IMAGE}" || true
  trivy image --severity CRITICAL --ignore-unfixed --exit-code 1 "${FULL_IMAGE}"
}

main() {
  parse_args "$@"
  FULL_IMAGE="${IMAGE_REPO}:${IMAGE_TAG}"
  BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  VCS_REF="$(git -C "${SCRIPT_DIR}" rev-parse --short HEAD 2>/dev/null || echo unknown)"

  if [[ "${VERIFY_ONLY}" == "true" ]]; then
    verify_image
    if [[ "${RUN_SCAN}" == "true" ]]; then
      scan_image
    fi
    exit 0
  fi

  build_image

  if [[ "${PUSH_MULTIARCH}" == "true" ]]; then
    if [[ "${RUN_VERIFY}" == "true" ]]; then
      echo "[INFO] 多架构 --push 模式不会加载镜像到本地守护进程，请拉取单架构后执行 ./build.sh --verify-only 验收"
    fi
  else
    if [[ "${RUN_VERIFY}" == "true" ]]; then
      verify_image
    fi
  fi

  if [[ "${RUN_SCAN}" == "true" ]]; then
    scan_image
  fi
}

main "$@"
