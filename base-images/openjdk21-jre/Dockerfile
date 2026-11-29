# syntax=docker/dockerfile:1

# ==============================================================================
# OpenJDK 21 JRE 基础运行镜像（适用于 Spring Boot 应用运行态）
# 默认基于 Debian Bookworm Slim + Eclipse Temurin 21 JRE，支持 amd64 / arm64
#
# @author Ateng
# @since 2026-11-28
# ==============================================================================

ARG BASE_IMAGE=debian:bookworm-slim
ARG JRE_IMAGE=eclipse-temurin:21-jre

# 阶段 1：准备只读权限的 JRE 运行时（在源阶段收敛权限，避免最终层触发 OverlayFS copy-up 膨胀）
# hadolint ignore=DL3006
FROM ${JRE_IMAGE} AS jre-source
RUN chmod -R a+rX,go-w /opt/java/openjdk

# 阶段 2：构建加固版最小运行镜像
# hadolint ignore=DL3006
FROM ${BASE_IMAGE}

# 重新声明全局 ARG 以便在当前阶段 LABEL 与构建指令中引用
ARG BASE_IMAGE
ARG APT_MIRROR=deb.debian.org
ARG UID=10001
ARG GID=10001
ARG USER_NAME=appuser
ARG GROUP_NAME=appgroup
ARG WORK_DIR=/opt/app
ARG TZ=Asia/Shanghai
ARG IMAGE_VERSION=21-bookworm
ARG BUILD_DATE=unknown
ARG VCS_REF=unknown

LABEL org.opencontainers.image.title="OpenJDK 21 JRE Runtime Base Image" \
      org.opencontainers.image.description="基于 Debian Bookworm Slim 与 Eclipse Temurin 21 JRE 的 Spring Boot 生产级基础运行镜像" \
      org.opencontainers.image.authors="Ateng" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.source="https://github.com/atengk/deploy-templates" \
      org.opencontainers.image.version="${IMAGE_VERSION}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.base.name="${BASE_IMAGE}"

# 1. 可选切换 APT 镜像源（兼容 Debian 12 DEB822 与传统 sources.list），拉齐安全补丁并安装最小运行依赖与轻量中英文字体
# 2. 固化时区、zh_CN.UTF-8 区域设置与字体缓存，初始化非 root 用户与读写分离目录，并剥离 SUID/SGID 提权位
# hadolint ignore=DL3005,DL3008,DL3009
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    set -eu; \
    rm -f /etc/apt/apt.conf.d/docker-clean; \
    echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache; \
    if [ "${APT_MIRROR}" != "deb.debian.org" ]; then \
        if [ -f /etc/apt/sources.list.d/debian.sources ]; then \
            sed -i "s|deb.debian.org|${APT_MIRROR}|g" /etc/apt/sources.list.d/debian.sources; \
        fi; \
        if [ -f /etc/apt/sources.list ]; then \
            sed -i "s|deb.debian.org|${APT_MIRROR}|g" /etc/apt/sources.list; \
        fi; \
    fi; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get upgrade -y; \
    DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \
        tini \
        locales \
        tzdata \
        curl \
        ca-certificates \
        fontconfig \
        fonts-dejavu-core \
        fonts-wqy-microhei; \
    update-ca-certificates; \
    ln -snf "/usr/share/zoneinfo/${TZ}" /etc/localtime; \
    echo "${TZ}" > /etc/timezone; \
    sed -i 's/^# *zh_CN.UTF-8 UTF-8/zh_CN.UTF-8 UTF-8/' /etc/locale.gen; \
    grep -q '^zh_CN.UTF-8 UTF-8' /etc/locale.gen || echo 'zh_CN.UTF-8 UTF-8' >> /etc/locale.gen; \
    locale-gen zh_CN.UTF-8; \
    fc-cache -fv; \
    groupadd --gid "${GID}" "${GROUP_NAME}"; \
    useradd --uid "${UID}" --gid "${GROUP_NAME}" --create-home --shell /usr/sbin/nologin "${USER_NAME}"; \
    mkdir -p "${WORK_DIR}/config" "${WORK_DIR}/data" "${WORK_DIR}/logs" "${WORK_DIR}/tmp"; \
    chown root:root "${WORK_DIR}" "${WORK_DIR}/config"; \
    chmod 0755 "${WORK_DIR}" "${WORK_DIR}/config"; \
    chown "${UID}:${GID}" "${WORK_DIR}/data" "${WORK_DIR}/logs" "${WORK_DIR}/tmp"; \
    chmod 0750 "${WORK_DIR}/data" "${WORK_DIR}/logs" "${WORK_DIR}/tmp"; \
    find / -xdev -perm /6000 -type f -exec chmod a-s {} + || true; \
    rm -rf /etc/apt/apt.conf.d/keep-cache /tmp/* /var/tmp/*

# 拷贝只读 JRE 运行时（归属 root:root 防止运行用户篡改，置于系统层之后复用 APT 缓存）
COPY --from=jre-source --chown=root:root /opt/java/openjdk /opt/jdk

ENV JAVA_HOME=/opt/jdk \
    PATH="/opt/jdk/bin:${PATH}" \
    TZ=${TZ} \
    LANG=zh_CN.UTF-8 \
    LC_ALL=zh_CN.UTF-8 \
    XDG_CACHE_HOME=/tmp/.cache

# hadolint ignore=DL3000
WORKDIR ${WORK_DIR}

USER ${UID}:${GID}

STOPSIGNAL SIGTERM

ENTRYPOINT ["/usr/bin/tini", "--"]

CMD ["java", "-version"]
