# dbproxy: one address for the services' database cluster (DB_CLUSTER=cluster).
# HAProxy sends every connection to the node that may take writes: the Patroni
# primary (PostgreSQL), or one synced Galera node at a time (MariaDB).
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends haproxy \
    && rm -rf /var/lib/apt/lists/*
COPY --chmod=755 entrypoint.sh /entrypoint.sh
EXPOSE 3306 5432 8404
ENTRYPOINT ["/entrypoint.sh"]
