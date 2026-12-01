# Build: doge transpileert naar Rust, dus de build-stage heeft de Rust-toolchain nodig.
FROM rust:slim AS build
ARG TARGETARCH
WORKDIR /app
COPY .doge-versie ./
# Alleen voor x86_64-linux bestaat een release-binary; elders bouwt cargo dezelfde versie.
RUN set -eu; \
    set -- $(cat .doge-versie); versie="$1"; hash="$2"; \
    arch="${TARGETARCH:-$(dpkg --print-architecture)}"; \
    if [ "$arch" = "amd64" ]; then \
        apt-get update; \
        apt-get install -y --no-install-recommends curl ca-certificates; \
        rm -rf /var/lib/apt/lists/*; \
        asset="doge-v${versie}-x86_64-unknown-linux-gnu.tar.gz"; \
        curl -fsSL -o "/tmp/${asset}" "https://github.com/DogeLanguage/doge/releases/download/v${versie}/${asset}"; \
        echo "${hash}  /tmp/${asset}" | sha256sum -c -; \
        tar -xzf "/tmp/${asset}" -C /usr/local/bin doge; \
        rm "/tmp/${asset}"; \
    else \
        cargo install dogelang --version "$versie" --locked; \
    fi
COPY doge.toml main.doge ./
COPY lib/ lib/
COPY web/ web/
COPY app/ app/
RUN doge build

FROM node:22-slim AS assets
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY build-js.mjs ./
COPY static/ static/
RUN npm run build

FROM debian:stable-slim
# Vaste UID/GID zodat data/ op de host van een gewone gebruiker is (zie README).
ARG UID=1000
ARG GID=1000
RUN groupadd --gid "$GID" boekhond && useradd --uid "$UID" --gid "$GID" --no-create-home --shell /usr/sbin/nologin boekhond
WORKDIR /app
COPY --from=build /app/boekhond /usr/local/bin/boekhond
COPY static/ static/
# static/js/ is gitignored; de gecompileerde JS komt uit de assets-stage.
COPY --from=assets /app/static/js static/js
RUN mkdir -p /app/data && chown "$UID:$GID" /app/data
USER boekhond
VOLUME /app/data
EXPOSE 8085
# Het slim-image heeft geen curl; bash /dev/tcp volstaat. Host 127.0.0.1 is altijd toegestaan.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD ["bash", "-c", "exec 3<>/dev/tcp/127.0.0.1/${POORT:-8085} && printf 'GET /health HTTP/1.1\\r\\nHost: 127.0.0.1\\r\\n\\r\\n' >&3 && read -r regel <&3 && [[ $regel == *' 200 '* ]]"]
CMD ["boekhond"]
