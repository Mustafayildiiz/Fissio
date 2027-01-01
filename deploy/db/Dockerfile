FROM postgres:16-alpine
COPY --chmod=0755 10-roles.sh /docker-entrypoint-initdb.d/10-roles.sh
COPY --chmod=0644 init.sql /docker-entrypoint-initdb.d/init.sql
