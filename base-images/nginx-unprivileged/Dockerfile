# syntax=docker/dockerfile:1

# ==============================================================================
# Nginx Unprivileged 基础运行镜像（适用于纯静态前端 SPA 运行态）
# 默认基于 nginx/nginx-unprivileged:1.30-alpine，支持 amd64 / arm64
#
# @author Ateng
# @since 2026-11-28
# ==============================================================================

ARG BASE_IMAGE=nginx/nginx-unprivileged:1.30-alpine

# hadolint ignore=DL3006
FROM ${BASE_IMAGE}

# 重新声明全局 ARG 以便在当前阶段 LABEL 与构建指令中引用
ARG BASE_IMAGE
ARG APK_MIRROR=""
ARG TZ=Asia/Shanghai
ARG IMAGE_VERSION=1.30-alpine
ARG BUILD_DATE=unknown
ARG VCS_REF=unknown

USER root

LABEL org.opencontainers.image.title="Nginx Unprivileged Runtime Base Image" \
      org.opencontainers.image.description="基于 nginx/nginx-unprivileged:1.30-alpine 的非特权静态资源基础运行镜像" \
      org.opencontainers.image.authors="Ateng" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.source="https://github.com/atengk/deploy-templates" \
      org.opencontainers.image.version="${IMAGE_VERSION}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.base.name="${BASE_IMAGE}"

ENV TZ=${TZ}

# 1. 可选切换 Alpine APK 镜像源，拉齐安全补丁并安装 tzdata 固化默认时区
# 2. 预建只读模式兼容的 /tmp/app-runtime 与 /tmp/nginx/* 目录并收敛权限至 UID 101，同时剥离 SUID/SGID 位
# hadolint ignore=DL3018
RUN set -eu; \
    if [ -n "${APK_MIRROR}" ]; then \
        sed -i "s|dl-cdn.alpinelinux.org|${APK_MIRROR}|g" /etc/apk/repositories; \
    fi; \
    apk upgrade --no-cache; \
    apk add --no-cache tzdata; \
    ln -snf "/usr/share/zoneinfo/${TZ}" /etc/localtime; \
    echo "${TZ}" > /etc/timezone; \
    mkdir -p \
        /tmp/app-runtime \
        /tmp/nginx/client_temp \
        /tmp/nginx/proxy_temp \
        /tmp/nginx/fastcgi_temp \
        /tmp/nginx/uwsgi_temp \
        /tmp/nginx/scgi_temp; \
    chown -R 101:101 /tmp/app-runtime /tmp/nginx; \
    chmod 0750 /tmp/app-runtime /tmp/nginx; \
    find / -xdev \( -perm -4000 -o -perm -2000 \) -type f -exec chmod a-s {} + || true

USER 101

EXPOSE 8080

STOPSIGNAL SIGQUIT

CMD ["nginx", "-g", "daemon off;"]
