#!/usr/bin/env bash
# /opt/<app>/yedekle.sh olarak kurulur. Yedekler /opt/yedekler/<app> altında, son 14 tanesi.
# Veritabanı servisi "db", uygulama servisi "app" adını taşımalı.
set -euo pipefail
umask 077

dizin=$(cd "$(dirname "$0")" && pwd)
APP='' DB_TURU=yok DOSYA_YOLU=''
# shellcheck source=/dev/null
. "$dizin/uygulama.conf"

hedef=/opt/yedekler/$APP
damga=$(date +%Y%m%d-%H%M%S)
mkdir -p "$hedef"
dc() { docker compose -p "$APP" --env-file "$dizin/.env" -f "$dizin/compose.yml" "$@"; }

al() { # AD komut...
  local ad=$1
  shift
  "$@" </dev/null | gzip >"$hedef/$ad.gecici" # exec, klavyeden girileni yutmasın
  mv "$hedef/$ad.gecici" "$hedef/$damga-$ad"
  # shellcheck disable=SC2012
  ls -1 "$hedef"/*-"$ad" | sort -r | tail -n +15 | xargs -r rm -f
}

case $DB_TURU in
  postgres) al db.sql.gz dc exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' ;;
  mysql) al db.sql.gz dc exec -T db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqldump -uroot --single-transaction "$MYSQL_DATABASE"' ;;
  mongo) al db.archive.gz dc exec -T db sh -c 'mongodump --archive -u "$MONGO_INITDB_ROOT_USERNAME" -p "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin' ;;
  yok) ;;
  *) echo "Bilinmeyen DB_TURU: $DB_TURU" >&2; exit 1 ;;
esac

# Yüklenen dosyalar veya SQLite klasörü (uygulama konteyneri içindeki yol).
if [ -n "$DOSYA_YOLU" ]; then
  # Yardımcı konteyner: uygulama çökmüşse ya da imajında tar yoksa da yedek alınır.
  kap=$(dc ps -aq app | head -n 1)
  [ -n "$kap" ] || { echo "app konteyneri yok, dosya yedeği alınamadı" >&2; exit 1; }
  al dosyalar.tar.gz docker run --rm --volumes-from "$kap" alpine tar -C "$DOSYA_YOLU" -cf - .
fi

echo "Yedek tamam: $hedef"
