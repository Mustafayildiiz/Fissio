#!/usr/bin/env bash
# sudo bash ~/fissio/denetle.sh : son yedeği geçici bir veritabanına geri yükleyip sayar, sonra siler.
set -euo pipefail
dc() { docker compose -p fissio --env-file /opt/fissio/.env -f /opt/fissio/compose.yml "$@"; }
psq() { dc exec -T db psql -U fissio -v ON_ERROR_STOP=1 -qAt "$@"; }
say="select 'kullanıcı='||(select count(*) from auth.users)||' harcama='||(select count(*) from expense.expenses)"

/opt/fissio/yedekle.sh
# shellcheck disable=SC2012
son=$(ls -1 /opt/yedekler/fissio/*-db.sql.gz | sort | tail -n 1)
psq -d postgres -c 'drop database if exists geri_deneme' -c 'create database geri_deneme' </dev/null
trap 'psq -d postgres -c "drop database if exists geri_deneme" </dev/null' EXIT
gunzip -c "$son" | psq -d geri_deneme >/dev/null
echo "asıl:        $(psq -d fissio -c "$say" </dev/null)"
echo "geri yüklenen: $(psq -d geri_deneme -c "$say" </dev/null)"
echo "son oturum IP'leri (gerçek istemci adresi olmalı, 172.x olmamalı):"
psq -d fissio -c "select ip from auth.sessions order by created_at desc limit 3" </dev/null
