# 快速级（quickstart）源码构建 Dockerfile：继承自建 JRE 基础运行镜像，极简配置与单端口 8080 运行
ARG BASE_IMAGE_REGISTRY=docker.io
ARG BASE_JRE_IMAGE=ghcr.io/atengk/openjdk21-jre:21-bookworm

FROM --platform=$BUILDPLATFORM ${BASE_IMAGE_REGISTRY}/library/maven:3.9.9-eclipse-temurin-21-noble AS builder

# 可选传入国内 Maven 镜像地址，例如 https://maven.aliyun.com/repository/public
ARG MAVEN_MIRROR_URL=""
ARG APP_VERSION=0.1.0-SNAPSHOT

WORKDIR /build

COPY app/pom.xml ./
COPY app/src ./src

RUN set -eu; \
    if [ -n "${MAVEN_MIRROR_URL}" ]; then \
        printf '<settings><mirrors><mirror><id>custom-mirror</id><mirrorOf>*</mirrorOf><url>%s</url></mirror></mirrors></settings>\n' "${MAVEN_MIRROR_URL}" > /tmp/maven-settings.xml; \
        mvn -B -ntp -s /tmp/maven-settings.xml clean package -DskipTests "-Dapp.version=${APP_VERSION}"; \
    else \
        mvn -B -ntp clean package -DskipTests "-Dapp.version=${APP_VERSION}"; \
    fi

# 阶段 2：基于自建 OpenJDK 21 JRE 基础运行镜像（内置非 root 10001、tini、curl 与中文区域），保留单端口极简启动
# hadolint ignore=DL3006
FROM ${BASE_JRE_IMAGE}

LABEL org.opencontainers.image.title="spring-boot-jar-quickstart" \
      org.opencontainers.image.description="Spring Boot 3 快速级参考应用镜像（自建 JRE 底座、单端口 8080）" \
      org.opencontainers.image.licenses="MIT"

ENV SERVER_PORT=8080

WORKDIR /opt/app

COPY --from=builder --chown=root:root --chmod=0444 /build/target/app.jar /opt/app/app.jar

USER 10001:10001

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD curl -fsS "http://127.0.0.1:${SERVER_PORT:-8080}/actuator/health" || exit 1

ENTRYPOINT ["/usr/bin/tini", "--", "java", "-jar", "/opt/app/app.jar"]
