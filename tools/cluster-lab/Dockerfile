# One "machine" of the cluster lab (tools/cluster-lab/lab.sh): Ubuntu with the database, its client library and the
# network tools. Servers, configs and client data are mounted, so a new build needs no new image.
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    mariadb-server libmariadb3 libstdc++6 iproute2 iputils-ping netcat-openbsd procps less \
    && rm -rf /var/lib/apt/lists/* /var/lib/mysql && mkdir -p /var/lib/mysql /run/mysqld \
    && chmod 1777 /run/mysqld
