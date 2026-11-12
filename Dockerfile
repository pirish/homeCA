FROM alpine:3.20

RUN apk add --no-cache \
    bash \
    coreutils \
    curl \
    jq \
    openssl \
    python3 \
    util-linux-misc

WORKDIR /opt/homeca
COPY bin/ /opt/homeca/bin/
COPY lib/ /opt/homeca/lib/
RUN chmod +x /opt/homeca/bin/homeca /opt/homeca/lib/web/server.py \
    && ln -s /opt/homeca/bin/homeca /usr/local/bin/homeca

ENV HOMECA_DIR=/var/lib/homeca \
    HOMECA_BIND_HOST=0.0.0.0 \
    HOMECA_BIND_PORT=8080

VOLUME ["/var/lib/homeca"]
EXPOSE 8080

ENTRYPOINT ["homeca"]
CMD ["serve", "--host", "0.0.0.0", "--port", "8080"]
