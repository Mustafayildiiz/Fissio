# Yayına alma

Üretimin tek tarifi [`deploy/`](../deploy) klasörüdür. Kökteki `docker-compose.yml` yalnızca geliştirme içindir.

```
Cloudflare Tunnel → app (Caddy, düz HTTP :8080) → /auth/* auth
                                                → gerisi  expense → ocr
                                                  db (PostgreSQL)
```

Sunucuda hiçbir port dışarı açılmaz; TLS Cloudflare'de biter. Cloudflare panelinde tünelin servis adresi `http://app:8080` olmalıdır.

| Dosya | Görev |
|---|---|
| `compose.yml` | Üretim yığını |
| `app/`, `db/`, `ocr/` | İmaj tarifleri; kaynak `services/` ve `db/` klasörlerinden gelir |
| `derle.sh` | **Geliştirme bilgisayarında:** imajları derler, paketi hazırlar |
| `kur.sh` | **Sunucuda:** kurar ve günceller |
| `yedekle.sh`, `denetle.sh`, `durum.sh` | Yedek, yedeği deneme, servis durumu |
| `uygulama.conf` | Betiklerin ayarları: hangi sır üretilir, hangisi sorulur |
| `.env.example` | Bütün değişkenlerin değersiz listesi |

## Derleme

Gizli olmayan ayarlar (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_FROM`, `INBOUND_EMAIL_DOMAIN`) için `deploy/env.sabit` dosyasını `ANAHTAR=DEGER` biçiminde hazırla (git dışındadır; güncellemede yoksa sunucudaki değerler kalır). Sonra, commit edilmiş bir kaynakta:

```bash
bash deploy/derle.sh
```

- Etiket `git describe --tags --always` çıktısıdır (ör. `v1.0.0-14-g1a2b3c4`); hangi kaynaktan derlendiğini gösterir. Kaydedilmemiş değişiklik varsa betik durur.
- `main`'e birleşmiş bir commit'ten derle; dalda oluşan sürüm birleştirmeden sonra geçmişte kalmayabilir.
- Paket `deploy/paket/` altına yazılır: imajlar, betikler ve `surum` dosyası. Git'e girmez.

## Kurulum ve güncelleme

Önce sunucudaki eski paket klasörünü sil ki önceki sürümden dosya kalmasın, sonra yenisini kopyala:

```bash
ssh KULLANICI@SUNUCU 'rm -rf ~/fissio'
scp -r deploy/paket KULLANICI@SUNUCU:fissio
ssh -t KULLANICI@SUNUCU 'sudo bash ~/fissio/kur.sh'
```

`kur.sh` güncellemede önce yedek alır, alamazsa hiçbir şeyi değiştirmez. Parolalar, `/opt/fissio/.env` ve veriler korunur. Servisler sağlıklı açılınca sürüm `/opt/fissio/surumler.log` dosyasına eklenir. Yanlış girilen bir sırrı değiştirmek için: `sudo bash ~/fissio/kur.sh --yenile TUNNEL_TOKEN`.

Ardından kontrol et: `https://<alan-adı>/health` ve `sudo bash ~/fissio/durum.sh`.

## Geri alma

Eski imajlar kendi sürüm etiketleriyle sunucuda durur. `surumler.log` içinden önceki sürümü seç:

```bash
sudo cat /opt/fissio/surumler.log
sudo sed -i "s/^SURUM=.*/SURUM='ESKI_SURUM'/" /opt/fissio/.env
sudo docker compose -p fissio --env-file /opt/fissio/.env -f /opt/fissio/compose.yml up -d --wait
```

- Sürüm etiketlerine ilk geçişten önceki imajların etiketi `latest`'tir; günlükte de öyle görünür.
- `compose.yml` iki sürüm arasında değiştiyse eskisini de geri koy: `git show ESKI_SURUM:deploy/compose.yml`.
- İmajı geri almak veritabanı şemasını geri almaz. Şema geriye uyumlu değilse yedekten dönmek gerekir.
- Yeni sürüm doğrulanınca gereksiz eski imajları tek tek sil: `sudo docker image rm fissio-srv-ocr:ESKI_SURUM` (OCR imajı 2 GB'tan büyüktür). Son çalışan sürümü sakla.

**`docker compose down -v` kullanma: veritabanını siler.**

## Günlükler ve geçici dosyalar

- Her servis en çok 3 × 10 MB günlük tutar (`compose.yml`, `x-log`); altı servis toplamı 180 MB. Dolunca en eski dosya silinir. Bu bir **boyut** sınırıdır, süre değil: az yazan bir serviste kayıtlar aylarca kalabilir. Konteyner yeniden oluşturulunca (güncelleme) eski günlüğü silinir.
- OCR'ın `/tmp` klasörü bellektedir (`tmpfs`, 256 MB, 4 GB'lık `mem_limit` içinde). Dolarsa OCR 503 döner ve günlüğe "Geçici yükleme alanı dolu" yazar; servis çalışmaya devam eder. Sunucuda takas alanı (swap) açıksa bellek sayfaları oraya yazılabilir.

## Yedek

`yedekle.sh` her gün 04:30'da çalışır ve `/opt/yedekler/fissio` altında son 14 yedeği tutar. Yedekler aynı disktedir. Yedeğin geri yüklenebildiğini denemek için (geçici bir veritabanına yükler, sayar, siler):

```bash
sudo bash ~/fissio/denetle.sh
```

Yedekten dönmek için önce yığın kurulu olmalıdır: yedek veritabanı rollerini içermez, roller ilk kurulumda oluşur. Bu işlem bugünkü verinin yerine yedeği koyar; önce `yedekle.sh` ile güncel bir kopya al.

```bash
dc() { sudo docker compose -p fissio --env-file /opt/fissio/.env -f /opt/fissio/compose.yml "$@"; }
dc stop app auth expense
sudo gunzip -c /opt/yedekler/fissio/YEDEK-db.sql.gz | dc exec -T db psql -U fissio -d fissio -v ON_ERROR_STOP=1 -q
dc up -d --wait
```
