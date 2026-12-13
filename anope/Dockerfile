# Anope 2.0 services + the GalaxyNet module (Q, NS, MS, NOVA)
FROM debian:bookworm-slim AS build
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential cmake git ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ARG ANOPE_VERSION=2.0.21
RUN git clone --depth 1 -b "$ANOPE_VERSION" https://github.com/anope/anope.git /src
COPY modules/galaxynet.cpp /src/modules/third/galaxynet.cpp
WORKDIR /src/build
RUN cmake -DINSTDIR=/opt/anope -DCMAKE_BUILD_TYPE=RELEASE .. \
    && make -j"$(nproc)" && make install

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -r -m -d /opt/anope anope
COPY --from=build --chown=anope:anope /opt/anope /opt/anope
COPY --chmod=755 entrypoint.sh /entrypoint.sh
USER anope
WORKDIR /opt/anope
ENTRYPOINT ["/entrypoint.sh"]
