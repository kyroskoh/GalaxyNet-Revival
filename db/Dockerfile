# The services' shared database, so services2 can take over when services is
# down: MySQL-compatible MariaDB (SERVICES_DB=mysql) or PostgreSQL (pgsql).
# One server (the db service), or a node of a cluster (DB_NODE_ID set:
# PostgreSQL with Patroni and etcd, or MariaDB Galera; see cluster.sh).
#   docker build --build-arg DB_ENGINE=pgsql db
FROM ubuntu:24.04
ARG DB_ENGINE=mysql
ENV DEBIAN_FRONTEND=noninteractive DB_ENGINE=$DB_ENGINE
RUN case "$DB_ENGINE" in \
        mysql) pkgs="mariadb-server galera-4 rsync lsof iproute2 python3" ;; \
        pgsql) pkgs="postgresql patroni etcd-server etcd-client python3-psycopg2" ;; \
        *) echo "DB_ENGINE: mysql or pgsql" >&2; exit 1 ;; \
    esac \
    && apt-get update && apt-get install -y --no-install-recommends $pkgs \
    && rm -rf /var/lib/apt/lists/* \
    && if [ "$DB_ENGINE" = mysql ]; then mkdir -p /run/mysqld && chown mysql:mysql /run/mysqld; \
       else mkdir -p /run/postgresql && chown postgres:postgres /run/postgresql; fi
COPY --chmod=755 entrypoint.sh /entrypoint.sh
COPY --chmod=755 cluster.sh /usr/local/bin/galaxynet-db-cluster
COPY --chmod=755 health.py /usr/local/bin/galaxynet-db-health
VOLUME /var/lib/galaxynet-db
EXPOSE 3306 5432 4444 4567 4568 9200 8008 2379 2380
ENTRYPOINT ["/entrypoint.sh"]
