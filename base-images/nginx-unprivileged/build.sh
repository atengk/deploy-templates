#!/usr/bin/env bash
# Nginx Unprivileged 基础运行镜像一键构建、容器基线验收与 Trivy 漏洞扫描脚本。
#
# @author Ateng
# @since 2026-11-28

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

IMAGE_REPO="${IMAGE_REPO:-ghcr.io/atengk/nginx-unprivileged}"
IMAGE_TAG="${IMAGE_TAG:-1.30-alpine}"
BASE_IMAGE="${BASE_IMAGE:-nginx/nginx-unprivileged:1.30-alpine}"
APK_MIRROR="${APK_MIRROR:-}"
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
  --repo <仓库地址>         镜像仓库路径（默认：ghcr.io/atengk/nginx-unprivileged）
  --tag <标签>              镜像标签，生产建议使用不可变版本号（默认：1.30-alpine）
  --base-image <镜像>       上游 Nginx 基础镜像（默认：nginx/nginx-unprivileged:1.30-alpine）
  --apk-mirror <域名>       可选 Alpine APK 镜像源域名（默认留空使用官方源，如 mirrors.aliyun.com）
  --platforms <平台列表>    多架构构建目标平台（默认：linux/amd64,linux/arm64）
  --builder <名称>          buildx builder 名称（默认：multiarch）
  --push                    启用 buildx 多架构构建并附带 SBOM/Provenance 直接推送至仓库
  --scan                    构建后调用 trivy 执行 HIGH,CRITICAL 漏洞扫描
  --verify-only             跳过构建，仅对本地已有镜像执行容器基线验收断言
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
      --apk-mirror)
        [[ "$#" -ge 2 ]] || { echo "[ERROR] --apk-mirror 缺少参数值" >&2; exit 1; }
        APK_MIRROR="$2"; shift 2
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
    --build-arg "APK_MIRROR=${APK_MIRROR}"
    --build-arg "IMAGE_VERSION=${IMAGE_TAG}"
    --build-arg "BUILD_DATE=${BUILD_DATE}"
    --build-arg "VCS_REF=${VCS_REF}"
    --tag "${FULL_IMAGE}"
  )

  if [[ "${NO_CACHE}" == "true" ]]; then
    common_args+=(--no-cache)
  fi

  echo "[INFO] 开始构建 Nginx Unprivileged 基础运行镜像：${FULL_IMAGE}"
  echo "[INFO] BASE_IMAGE=${BASE_IMAGE} | APK_MIRROR=${APK_MIRROR:-official}"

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
  echo "[INFO] 开始执行 Nginx Unprivileged 容器基线验收断言：${FULL_IMAGE}"

  # 容器内部命令刻意保留单引号延迟展开，避免宿主机提前替换环境变量
  # shellcheck disable=SC2016
  docker run --rm --entrypoint sh "${FULL_IMAGE}" -c '
    set -eu
    echo "--- [1/5] 校验非 root 运行身份 (101:101) ---"
    test "$(id -u)" = "101"
    test "$(id -g)" = "101"

    echo "--- [2/5] 校验无残留 SUID/SGID 特权文件 ---"
    suid_files="$(find / -xdev \( -perm -4000 -o -perm -2000 \) -type f 2>/dev/null || true)"
    if [ -n "${suid_files}" ]; then
      echo "[FAIL] 检测到残留 SUID/SGID 文件：" >&2
      echo "${suid_files}" >&2
      exit 1
    fi

    echo "--- [3/5] 校验 Nginx 版本 ---"
    nginx -v 2>&1 | grep -q "nginx/"

    echo "--- [4/5] 校验时区 Asia/Shanghai ---"
    test "$(cat /etc/timezone)" = "Asia/Shanghai"

    echo "--- [5/5] 校验 /tmp/app-runtime 与 /tmp/nginx 可写目录 ---"
    test -w /tmp/app-runtime
    test -w /tmp/nginx
    test -d /tmp/nginx/client_temp
  '

  # shellcheck disable=SC2016
  docker run --rm --entrypoint sh \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,nodev,size=32m,mode=1777 \
    --cap-drop=ALL \
    --security-opt=no-new-privileges:true \
    "${FULL_IMAGE}" -c 'set -eu; mkdir -p /tmp/app-runtime /tmp/nginx/client_temp; test -w /tmp/app-runtime; nginx -v >/dev/null 2>&1'

  local img_ver=""
  local img_base=""
  img_ver="$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' "${FULL_IMAGE}")"
  img_base="$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.base.name"}}' "${FULL_IMAGE}")"
  test -n "${img_ver}"
  test -n "${img_base}"

  echo "[PASS] Nginx Unprivileged 基础运行镜像全部基线验收通过：${FULL_IMAGE}"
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
