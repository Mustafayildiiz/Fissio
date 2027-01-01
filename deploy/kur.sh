#!/usr/bin/env bash
# Sunucuda paket klasöründen çalıştırılır: sudo bash kur.sh
# Yanlış girilen bir değeri yeniden sordurmak için: sudo bash kur.sh --yenile TUNNEL_TOKEN
# Tekrar çalıştırmak günceller; parolalar, .env ve veriler korunur.
#
# Paket klasörü:
#   uygulama.conf   APP, RASTGELE, SORULACAK, DB_TURU, DOSYA_YOLU
#   compose.yml     uygulamanın yığını
#   env.sabit       gizli olmayan ayarlar (KEY=DEGER; isteğe bağlı, yoksa .env'deki değerler kalır)
#   surum           imajların git sürümü (derle.sh yazar)
#   imajlar.tar.gz  PC'de derlenen imajlar (isteğe bağlı)
#   yedekle.sh      yedek betiği
set -euo pipefail
umask 077

hata() { printf '✗ %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || hata "Bu betik sudo ile çalıştırılmalı: sudo bash kur.sh"
kaynak=$(cd "$(dirname "$0")" && pwd)

yenile=' '
while [ $# -gt 0 ]; do
  [ "$1" = --yenile ] && [ $# -ge 2 ] || hata "Kullanım: sudo bash kur.sh [--yenile ANAHTAR]..."
  yenile+="$2 "
  shift 2
done

APP='' RASTGELE='' SORULACAK='' DB_TURU=yok DOSYA_YOLU=''
# shellcheck source=/dev/null
. "$kaynak/uygulama.conf"
[[ $APP =~ ^[a-z][a-z0-9-]{1,30}$ ]] || hata "uygulama.conf içindeki APP geçersiz: '$APP'"
[ "$APP" != serverhelm ] || hata "serverhelm adı ayrılmış"

surum=''
[ ! -f "$kaynak/surum" ] || surum=$(tr -d '[:space:]' <"$kaynak/surum")
[[ $surum =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || hata "Pakette geçerli bir 'surum' dosyası yok (deploy/derle.sh ile hazırla)"

hedef=/opt/$APP
env=$hedef/.env
gecmis=$hedef/surumler.log # sağlıklı açılan sürümler; geri almada buradan seçilir
dc() { docker compose -p "$APP" --env-file "$env" -f "$hedef/compose.yml" "$@"; }

# Güncellemeden önce yedek al. Yedek alınamazsa hiçbir şeyi değiştirme.
if [ -f "$env" ] && [ -x "$hedef/yedekle.sh" ] && [ "$DB_TURU$DOSYA_YOLU" != yok ]; then
  echo "Güncelleme öncesi yedek alınıyor..."
  "$hedef/yedekle.sh" || hata "Yedek alınamadı, kurulum durduruldu"
fi

mkdir -p "$hedef"
touch "$env"
chmod 600 "$env"

var_mi() { grep -q "^$1=." "$env"; }
yaz() { # ANAHTAR DEGER  (tek tırnak: compose '$' işaretini yorumlamasın)
  case $2 in *"'"*) hata "$1 değerinde tek tırnak olamaz" ;; esac
  sed -i "/^$1=/d" "$env"
  printf "%s='%s'\n" "$1" "$2" >>"$env"
}

if [ -f "$kaynak/env.sabit" ]; then
  while IFS='=' read -r anahtar deger || [ -n "$anahtar" ]; do
    [[ $anahtar =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    yaz "$anahtar" "${deger%$'\r'}"
  done <"$kaynak/env.sabit"
fi

for anahtar in $RASTGELE; do
  var_mi "$anahtar" || yaz "$anahtar" "$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')"
done

for anahtar in $yenile; do
  [[ " $SORULACAK " == *" $anahtar "* ]] || hata "$anahtar yenilenemez (yalnızca: $SORULACAK)"
done

for anahtar in $SORULACAK; do
  [[ $yenile != *" $anahtar "* ]] && var_mi "$anahtar" && continue
  printf '%s değerini yapıştır ve Enter (ekranda görünmez): ' "$anahtar"
  IFS= read -rs deger || hata "$anahtar okunamadı"
  echo
  deger=${deger//$'\r'/}
  deger=${deger#"${deger%%[![:space:]]*}"} # baştaki ve sondaki boşlukları at
  deger=${deger%"${deger##*[![:space:]]}"}
  [ -n "$deger" ] || hata "$anahtar boş olamaz"
  yaz "$anahtar" "$deger"
done

if [ -f "$kaynak/imajlar.tar.gz" ]; then
  echo "İmajlar yükleniyor..."
  docker load -i "$kaynak/imajlar.tar.gz"
fi
for ad in app srv-auth srv-expense srv-ocr srv-db; do
  docker image inspect "fissio-$ad:$surum" >/dev/null 2>&1 || hata "İmaj yok: fissio-$ad:$surum"
done

# Sürüm etiketinden önce kurulmuş yığın: geri dönülecek etiket "latest".
if [ -f "$hedef/compose.yml" ] && ! var_mi SURUM; then echo "$(date +%F) latest" >>"$gecmis"; fi

# İkisi birlikte değişmeli: compose.yml SURUM olmadan okunamaz, yedek de alınamaz.
yaz SURUM "$surum"
cp "$kaynak/compose.yml" "$hedef/compose.yml"
dc config --quiet || hata "compose.yml veya .env hatalı"

echo "Servisler başlatılıyor..."
if ! dc up -d --wait --wait-timeout 240; then
  dc ps -a
  dc logs --tail 40
  hata "Servisler sağlıklı duruma gelmedi (yukarıdaki kayıtlara bak). Geri alma: docs/deployment.md, sürümler: $gecmis"
fi
echo "$(date +%F) $surum" >>"$gecmis"

if [ "$DB_TURU$DOSYA_YOLU" != yok ]; then
  ilk=hayir
  [ -x "$hedef/yedekle.sh" ] || ilk=evet
  install -m 700 "$kaynak/yedekle.sh" "$hedef/yedekle.sh"
  cp "$kaynak/uygulama.conf" "$hedef/uygulama.conf"
  # Güncellemede yedek yukarıda alındı.
  if [ "$ilk" = evet ]; then
    "$hedef/yedekle.sh" || hata "Uygulama çalışıyor ama yedek alınamadı"
  fi
  mkdir -p /etc/cron.d
  printf '30 4 * * * root %s/yedekle.sh >/var/log/yedek-%s.log 2>&1\n' "$hedef" "$APP" >"/etc/cron.d/yedek-$APP"
  chmod 644 "/etc/cron.d/yedek-$APP"
fi

# Yanlış token ile de konteynerler "çalışıyor" görünür; tünelin bağlandığını ayrıca denetle.
if dc config --services | grep -x tunnel >/dev/null; then
  bagli=hayir
  for _ in $(seq 1 30); do
    if dc logs tunnel 2>&1 | grep -c "Registered tunnel connection" >/dev/null; then
      bagli=evet
      break
    fi
    sleep 2
  done
  if [ "$bagli" = hayir ]; then
    dc logs --tail 15 tunnel
    hata "Tünel Cloudflare'a bağlanamadı. Token yanlışsa: sudo bash kur.sh --yenile TUNNEL_TOKEN"
  fi
fi

dc ps
echo "✓ $APP $surum kuruldu: $hedef"
