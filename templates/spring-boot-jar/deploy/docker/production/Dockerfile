# 生产级（production）Dockerfile：Maven 依赖缓存、Spring Boot 分层解包、自建加固 JRE 基础运行镜像与 4 层启动入口脚本
ARG BASE_IMAGE_REGISTRY=docker.io
ARG BASE_JRE_IMAGE=ghcr.io/atengk/openjdk21-jre:21-bookworm

FROM --platform=$BUILDPLATFORM ${BASE_IMAGE_REGISTRY}/library/maven:3.9.9-eclipse-temurin-21-noble AS builder

# 可选传入国内 Maven 镜像地址，例如 https://maven.aliyun.com/repository/public
ARG MAVEN_MIRROR_URL=""
ARG APP_VERSION=0.1.0-SNAPSHOT

WORKDIR /build

COPY app/pom.xml ./

# 预先离线缓存依赖（利用 BuildKit 挂载缓存加速重复构建）
RUN --mount=type=cache,target=/root/.m2/repository \
    set -eu; \
    if [ -n "${MAVEN_MIRROR_URL}" ]; then \
        printf '<settings><mirrors><mirror><id>custom-mirror</id><mirrorOf>*</mirrorOf><url>%s</url></mirror></mirrors></settings>\n' "${MAVEN_MIRROR_URL}" > /tmp/maven-settings.xml; \
        mvn -B -ntp -s /tmp/maven-settings.xml dependency:go-offline; \
    else \
        mvn -B -ntp dependency:go-offline; \
    fi

COPY app/src ./src

# 编译打包并使用 Spring Boot 3 工具模式分层解包
RUN --mount=type=cache,target=/root/.m2/repository \
    set -eu; \
    if [ -n "${MAVEN_MIRROR_URL}" ]; then \
        printf '<settings><mirrors><mirror><id>custom-mirror</id><mirrorOf>*</mirrorOf><url>%s</url></mirror></mirrors></settings>\n' "${MAVEN_MIRROR_URL}" > /tmp/maven-settings.xml; \
        mvn -B -ntp -s /tmp/maven-settings.xml package -DskipTests "-Dapp.version=${APP_VERSION}"; \
    else \
        mvn -B -ntp package -DskipTests "-Dapp.version=${APP_VERSION}"; \
    fi; \
    java -Djarmode=tools -jar /build/target/app.jar extract --layers --destination /build/extracted; \
    chmod -R a+rX /build/extracted

# 阶段 2：基于自建加固版 OpenJDK 21 JRE 基础运行镜像（内置非 root 10001、tini、curl、中文区域与读写分离目录）
# hadolint ignore=DL3006
FROM ${BASE_JRE_IMAGE}

LABEL org.opencontainers.image.title="spring-boot-jar-production" \
      org.opencontainers.image.description="Spring Boot 3 生产级参考应用镜像（自建 JRE 底座、非 root 10001、tini + entrypoint.sh、8081 管理端口隔离）" \
      org.opencontainers.image.licenses="MIT"

WORKDIR /opt/app

# 按变更频率由低到高依次复制分层构建产物，归属 root:root 防止运行用户篡改
COPY --from=builder --chown=root:root /build/extracted/dependencies/ ./
COPY --from=builder --chown=root:root /build/extracted/spring-boot-loader/ ./
COPY --from=builder --chown=root:root /build/extracted/snapshot-dependencies/ ./
COPY --from=builder --chown=root:root /build/extracted/application/ ./

# 拷贝容器通用启动入口脚本
COPY --chown=root:root --chmod=0755 deploy/docker/production/entrypoint.sh /opt/app/entrypoint.sh

ENV SERVER_PORT=8080 \
    MANAGEMENT_SERVER_PORT=8081 \
    TOMCAT_BASEDIR=/opt/app/tmp/tomcat \
    SPRING_CONFIG_ADDITIONAL_LOCATION="optional:file:/opt/app/config/" \
    DEFAULT_JVM_OPTS="-XX:+UseContainerSupport -XX:InitialRAMPercentage=25.0 -XX:MaxRAMPercentage=75.0 -XX:+UseG1GC -XX:+ExitOnOutOfMemoryError -Djava.awt.headless=true -Dfile.encoding=UTF-8 -Duser.timezone=Asia/Shanghai -Djava.security.egd=file:/dev/./urandom" \
    JAVA_AGENT_OPTS="" \
    JAVA_OPTS="" \
    APP_OPTS="" \
    GC_LOG_ENABLED="true" \
    OOM_DUMP_ENABLED="true" \
    DEBUG_ENABLED="false"

USER 10001:10001

EXPOSE 8080 8081

STOPSIGNAL SIGTERM

HEALTHCHECK --interval=30s --timeout=5s --start-period=25s --retries=3 \
    CMD curl -fsS --max-time 3 "http://127.0.0.1:${MANAGEMENT_SERVER_PORT:-8081}/actuator/health/readiness" || exit 1

ENTRYPOINT ["/usr/bin/tini", "--", "/opt/app/entrypoint.sh"]
