# The services' shared database, so services2 can take over when services is
# down: MySQL-compatible MariaDB (SERVICES_DB=mysql) or PostgreSQL (pgsql).
#   docker build --build-arg DB_ENGINE=pgsql db
FROM ubuntu:24.04
ARG DB_ENGINE=mysql
ENV DEBIAN_FRONTEND=noninteractive DB_ENGINE=$DB_ENGINE
RUN case "$DB_ENGINE" in \
        mysql) pkgs=mariadb-server ;; \
        pgsql) pkgs=postgresql ;; \
        *) echo "DB_ENGINE: mysql or pgsql" >&2; exit 1 ;; \
    esac \
    && apt-get update && apt-get install -y --no-install-recommends $pkgs \
    && rm -rf /var/lib/apt/lists/* \
    && if [ "$DB_ENGINE" = mysql ]; then mkdir -p /run/mysqld && chown mysql:mysql /run/mysqld; \
       else mkdir -p /run/postgresql && chown postgres:postgres /run/postgresql; fi
COPY --chmod=755 entrypoint.sh /entrypoint.sh
VOLUME /var/lib/galaxynet-db
EXPOSE 3306 5432
ENTRYPOINT ["/entrypoint.sh"]
