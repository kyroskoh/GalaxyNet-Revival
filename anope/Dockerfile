# Anope 2.0 services + the GalaxyNet module (Q, NS, MS, NOVA)
#
# Build args:
#   ANOPE_URL  source tarball (default: Anope 2.0.21 from GitHub)
FROM ubuntu:24.04 AS build
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential cmake curl ca-certificates libssl-dev libmariadb-dev libmariadb-dev-compat libpq-dev \
    && rm -rf /var/lib/apt/lists/*
ARG ANOPE_URL=https://github.com/anope/anope/archive/refs/tags/2.0.21.tar.gz
WORKDIR /src
RUN curl -fsSL "$ANOPE_URL" -o anope.tar.gz \
    && tar xzf anope.tar.gz --strip-components=1 && rm anope.tar.gz
COPY modules/*.cpp /src/modules/third/
# GalaxyNet logs in with AUTH: NS's "this nick is registered" reminder says so
RUN sed -i 's/IDENTIFY \\037password\\037/AUTH \\037nick\\037 \\037password\\037/' /src/include/language.h \
    && grep -q 'AUTH \\037nick' /src/include/language.h
# TLS for the link to the hub (UnrealIRCd refuses plaintext server links from other hosts)
RUN ln -s extra/m_ssl_openssl.cpp /src/modules/m_ssl_openssl.cpp
# MySQL/MariaDB for the shared database of services and services2 (SERVICES_DB=mysql);
# PostgreSQL (SERVICES_DB=pgsql) is modules/m_pgsql.cpp
RUN ln -s extra/m_mysql.cpp /src/modules/m_mysql.cpp
WORKDIR /src/build
RUN cmake -DINSTDIR=/opt/anope -DCMAKE_BUILD_TYPE=RELEASE .. \
    && make -j"$(nproc)" && make install

FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libssl3t64 msmtp libmariadb3 mariadb-client libpq5 postgresql-client \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -r -m -d /opt/anope anope
COPY --from=build --chown=anope:anope /opt/anope /opt/anope
COPY --chmod=755 entrypoint.sh /entrypoint.sh
COPY --chmod=755 sendmail.sh /usr/local/bin/galaxynet-sendmail
COPY --chmod=755 failover.sh /usr/local/bin/galaxynet-failover
# Starts as root only to read the mounted secrets; entrypoint.sh drops to 'anope'
WORKDIR /opt/anope
ENTRYPOINT ["/entrypoint.sh"]
