# Anope 2.0 services + the GalaxyNet module (Q, NS, MS, NOVA)
#
# Build args:
#   ANOPE_URL  source tarball (default: Anope 2.0.21 from GitHub)
FROM ubuntu:24.04 AS build
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential cmake curl ca-certificates libssl-dev \
    && rm -rf /var/lib/apt/lists/*
ARG ANOPE_URL=https://github.com/anope/anope/archive/refs/tags/2.0.21.tar.gz
WORKDIR /src
RUN curl -fsSL "$ANOPE_URL" -o anope.tar.gz \
    && tar xzf anope.tar.gz --strip-components=1 && rm anope.tar.gz
COPY modules/galaxynet.cpp /src/modules/third/galaxynet.cpp
# TLS for the link to the hub (UnrealIRCd refuses plaintext server links from other hosts)
RUN ln -s extra/m_ssl_openssl.cpp /src/modules/m_ssl_openssl.cpp
WORKDIR /src/build
RUN cmake -DINSTDIR=/opt/anope -DCMAKE_BUILD_TYPE=RELEASE .. \
    && make -j"$(nproc)" && make install

FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libssl3t64 msmtp \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -r -m -d /opt/anope anope
COPY --from=build --chown=anope:anope /opt/anope /opt/anope
COPY --chmod=755 entrypoint.sh /entrypoint.sh
COPY --chmod=755 sendmail.sh /usr/local/bin/galaxynet-sendmail
# Starts as root only to read the mounted secrets; entrypoint.sh drops to 'anope'
WORKDIR /opt/anope
ENTRYPOINT ["/entrypoint.sh"]
