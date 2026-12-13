# UnrealIRCd 6 for the GalaxyNet revival (used for the hub AND every leaf)
#
# Build args:
#   UNREAL_URL  source tarball (default: latest stable release)
FROM ubuntu:24.04 AS build
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential pkg-config curl ca-certificates openssl \
        libssl-dev libpcre2-dev libargon2-dev libsodium-dev libc-ares-dev libjansson-dev \
    && rm -rf /var/lib/apt/lists/*
ARG UNREAL_URL=https://www.unrealircd.org/downloads/unrealircd-latest.tar.gz
# UnrealIRCd refuses to build third-party modules as root
RUN useradd -m build && mkdir -p /src /opt/unrealircd && chown build /src /opt/unrealircd
USER build
WORKDIR /src
RUN curl -fsSL "$UNREAL_URL" -o unreal.tar.gz \
    && tar xzf unreal.tar.gz --strip-components=1 && rm unreal.tar.gz
# GalaxyNet's own module(s): built along with UnrealIRCd
COPY --chown=build modules/*.c /src/src/modules/third/
ENV P=/opt/unrealircd
RUN ./configure --enable-ssl --enable-dynamic-linking --with-system-argon2 \
        --with-bindir=$P/bin --with-datadir=$P/data --with-pidfile=$P/data/unrealircd.pid \
        --with-confdir=$P/conf --with-modulesdir=$P/modules --with-logdir=$P/logs \
        --with-cachedir=$P/cache --with-docdir=$P/doc --with-tmpdir=$P/tmp \
        --with-privatelibdir=$P/lib --with-scriptdir=$P --with-controlfile=$P/data/unrealircd.ctl \
        --with-nick-history=2000 --with-permissions=0600 \
    && make -j"$(nproc)" && make install

FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates openssl libssl3t64 libpcre2-8-0 libargon2-1 libsodium23 \
        libc-ares2 libjansson4 python3 \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -r -m -d /opt/unrealircd ircd
COPY --from=build --chown=ircd:ircd /opt/unrealircd /opt/unrealircd
COPY --chmod=755 entrypoint.sh /entrypoint.sh
# Starts as root only to read the mounted secrets; entrypoint.sh drops to 'ircd'
WORKDIR /opt/unrealircd
EXPOSE 6667 6697 7000 7001
ENTRYPOINT ["/entrypoint.sh"]
