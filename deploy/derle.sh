#!/usr/bin/env bash
# Geliştirme bilgisayarında çalışır: imajları depodan derler, git sürümüyle etiketler ve kurulum paketini
# deploy/paket/ altına yazar. Sunucuya dokunmaz. Kullanım: bash deploy/derle.sh  (ayrıntı: docs/deployment.md)
set -euo pipefail

hata() { printf '✗ %s\n' "$*" >&2; exit 1; }

cd "$(dirname "$0")/.."

# Etiket hangi kaynaktan derlendiğini göstermeli; kaydedilmemiş değişiklik varken bu doğru olmaz.
[ -z "$(git status --porcelain -- services db deploy)" ] ||
  hata "services/, db/ ya da deploy/ altında commit edilmemiş değişiklik var"
surum=$(git describe --tags --always)
[[ $surum =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || hata "Git sürümü imaj etiketi olamaz: '$surum'"

platform=linux/amd64
derle() { # AD docker-build-argümanları...
  local ad=$1
  shift
  echo "== $ad:$surum"
  docker build --platform "$platform" -t "$ad:$surum" "$@"
}

# Sırayla: aynı anda derlemek belleği zorlar. Dockerfile'lar deploy/ altında, kaynak services/ ve db/ içinde.
derle fissio-srv-auth services/auth
derle fissio-srv-expense services/expense
derle fissio-srv-ocr-base services/ocr
derle fissio-srv-ocr --build-arg "TABAN=fissio-srv-ocr-base:$surum" deploy/ocr
derle fissio-app deploy/app
derle fissio-srv-db -f deploy/db/Dockerfile db

tunel=cloudflare/cloudflared:latest
docker image inspect "$tunel" >/dev/null 2>&1 || docker pull --platform "$platform" "$tunel"

paket=deploy/paket
rm -rf "$paket"
mkdir -p "$paket"
cp deploy/{compose.yml,uygulama.conf,kur.sh,yedekle.sh,denetle.sh,durum.sh} "$paket/"
if [ -f deploy/env.sabit ]; then cp deploy/env.sabit "$paket/"; fi
printf '%s\n' "$surum" >"$paket/surum"
echo "== paket"
docker save --platform "$platform" \
  "fissio-app:$surum" "fissio-srv-auth:$surum" "fissio-srv-expense:$surum" \
  "fissio-srv-ocr:$surum" "fissio-srv-db:$surum" "$tunel" | gzip >"$paket/imajlar.tar.gz"

echo "✓ $surum hazır: $paket"
