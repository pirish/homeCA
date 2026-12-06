FROM alpine:3.20

LABEL org.opencontainers.image.title="HomeCA" \
      org.opencontainers.image.description="HomeCA Certificate Authority, Web Dashboard, Automation REST API, and Mobile Onboarding Server" \
      org.opencontainers.image.source="https://github.com/pirish/homeCA"

RUN apk add --no-cache \
    bash \
    coreutils \
    curl \
    jq \
    openssl \
    python3 \
    util-linux-misc \
    && addgroup -g 1000 homeca \
    && adduser -D -u 1000 -G homeca -h /var/lib/homeca homeca \
    && mkdir -p /var/lib/homeca \
    && chown -R homeca:homeca /var/lib/homeca

WORKDIR /opt/homeca
COPY bin/ /opt/homeca/bin/
COPY lib/ /opt/homeca/lib/
COPY templates/ /opt/homeca/templates/
RUN chmod +x /opt/homeca/bin/homeca /opt/homeca/lib/web/server.py \
    && ln -s /opt/homeca/bin/homeca /usr/local/bin/homeca

ENV HOMECA_DIR=/var/lib/homeca \
    HOMECA_BIND_HOST=0.0.0.0 \
    HOMECA_BIND_PORT=8080 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

VOLUME ["/var/lib/homeca"]
EXPOSE 8080

USER 1000:1000

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD curl -fsS "http://127.0.0.1:${HOMECA_BIND_PORT}/api/v1/health" >/dev/null || exit 1

ENTRYPOINT ["homeca"]
CMD ["serve", "--host", "0.0.0.0", "--port", "8080"]
