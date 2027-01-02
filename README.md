<p align="center">
  <img src="docs/img/kapak.png" alt="Fissio: fişten ve e-faturadan harcama takibi" width="100%">
</p>

<p align="center">
  <img src="docs/img/logo.png" alt="Fissio logosu" width="96">
</p>

<h1 align="center">Fissio</h1>

<p align="center">
  Fişin fotoğrafını çekin; Fissio mağazayı, tarihi, toplamı ve ürünleri okuyup<br>
  kategorilere ayırsın, harcamanızı tek ekranda göstersin.
</p>

<p align="center">
  <a href="https://github.com/Mustafayildiiz/Fissio/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Mustafayildiiz/Fissio/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <a href="LICENSE"><img alt="Lisans: tüm hakları saklı" src="https://img.shields.io/badge/lisans-t%C3%BCm%20haklar%C4%B1%20sakl%C4%B1-EC3013"></a>
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-mobil-02569B?logo=flutter&logoColor=white">
  <img alt="Go 1.27" src="https://img.shields.io/badge/Go-1.27-00ADD8?logo=go&logoColor=white">
  <img alt="Python 3.11" src="https://img.shields.io/badge/Python-3.11-3776AB?logo=python&logoColor=white">
  <img alt="PostgreSQL 16" src="https://img.shields.io/badge/PostgreSQL-16-4169E1?logo=postgresql&logoColor=white">
</p>

## Ekran görüntüleri

| Özet | Tarama sonucu | Fiş detayı | Fişler |
|:---:|:---:|:---:|:---:|
| <img src="docs/img/ozet.png" alt="Özet ekranı: toplam harcama, kategoriler ve bütçeler" width="200"> | <img src="docs/img/tarama-sonucu.png" alt="Tarama sonucu: okunan kalemler ve toplam uyuşmazlığı uyarısı" width="200"> | <img src="docs/img/fis-detayi.png" alt="Fiş detayı: kalemler ve toplam" width="200"> | <img src="docs/img/fisler.png" alt="Aylara göre gruplanmış fiş listesi" width="200"> |
| **Bütçeler** | **Sabit giderler** | **E-posta aktarımı** | **Koyu tema** |
| <img src="docs/img/butceler.png" alt="Kategori bütçeleri: yüzde 80 uyarısı ve aşım" width="200"> | <img src="docs/img/sabit-giderler.png" alt="Yaklaşan ödemeler ve aylık sabit gider tahmini" width="200"> | <img src="docs/img/e-posta-aktarimi.png" alt="Kişiye özel e-posta yönlendirme adresi ve kurulum rehberi" width="200"> | <img src="docs/img/ozet-koyu.png" alt="Özet ekranının koyu teması" width="200"> |

<sub>Görüntüler Android emülatöründe çalışan uygulamadan alınmıştır; hesap, işletmeler ve fişler kurgusaldır. Tarama sonucu ekranında okunamayan bir kalem yüzünden toplam uyuşmuyor ve uygulama kontrol istiyor.</sub>

## Özellikler

**Fiş okuma**
- Uygulama içi kamera ya da galeri; uzun fişler için en fazla 6 sayfa. Okunamayan sayfa tek başına yeniden taranır.
- Sunucuda PaddleOCR, cihazda Google ML Kit. "Otomatik" modda bağlantı varsa sunucu, yoksa cihaz okur.
- Mağaza, tarih, toplam, kalem, KDV ve indirim ayrıştırılır. Kalemler toplamı tutmuyorsa uygulama kontrol ister.
- 11 kategoriye otomatik ayırır ve düzeltmelerinizden öğrenir.

**Dijital fiş ve e-fatura**
- E-fatura PDF'i, `.eml` ve HTML sipariş özeti "Paylaş → Fissio" ile cihazda okunur.
- Her profilin kendine özel bir e-posta adresi vardır; Gmail/Outlook'tan yönlendirilen faturalar kendiliğinden kaydedilir.
- Sipariş özeti ile sonradan gelen resmi fatura tek fişte birleşir, aynı belge ikinci kez eklenmez.

**Bütçe takibi**
- Kategori bazlı ve toplam aylık bütçe; %80'de uyarı, %100'de aşım bildirimi.
- Sabit ve değişken faturalar için aylık tahmin, yaklaşan ve geciken ödeme hatırlatması.
- Dört Android ana ekran widget'ı: aylık toplam, fiş tarama ve dijital fiş kısayolları.

**Gizlilik ve veri**
- Çevrimdışı çalışır; fişler cihazda sıraya alınır ve bağlantı gelince eşitlenir.
- Eşitlemeyi kapatırsanız fotoğraf da okunan metin de telefondan çıkmaz.
- E-posta doğrulama kodu, cihaz ve oturum yönetimi, kalıcı hesap silme.
- JSON yedek, CSV dışa ve içe aktarma. Hesap başına 8 profile kadar ayrı harcama defteri.
- Açık ve koyu tema, vurgu rengi, isteğe bağlı profil başına tema.

## Nasıl çalışır?

```mermaid
flowchart LR
  A[Flutter uygulaması] -->|JWT| B[Auth]
  A -->|görsel veya metin| C[Expense]
  A -->|ML Kit| M[Cihaz içi OCR]
  C -->|iç ağ| E[OCR: PaddleOCR]
  B <-->|iç API| C
  B --> D[(PostgreSQL)]
  C --> D
  G[Gmail / Outlook] -->|yönlendirme adresi| R[Cloudflare Email Routing]
  R --> W[Cloudflare Email Worker]
  W -->|HTTPS + X-Webhook-Secret| C
```

| Bileşen | Teknoloji | Görev |
|---|---|---|
| [`fissio_mobile/`](fissio_mobile) | Flutter | Kamera, cihaz içi OCR, çevrimdışı kuyruk, widget'lar |
| [`services/auth`](services/auth) | Go, gin | Kayıt, OTP, JWT, oturumlar, hesap silme |
| [`services/expense`](services/expense) | Go, gin | Fiş ayrıştırma, harcamalar, bütçeler, dijital fiş, e-posta webhook'u |
| [`services/ocr`](services/ocr) | Python, FastAPI, PaddleOCR | Görselden metin; yalnızca Docker iç ağından erişilir, görseli saklamaz |
| Veritabanı | PostgreSQL 16 | `auth` ve `expense` şemaları; yalnızca Docker iç ağından erişilir |

- Servisler birbirinin veritabanı şemasına dokunmaz; oturum doğrulama ve hesap silme, dışarı açılmayan ve `INTERNAL_TOKEN` ile korunan iç API'lerden geçer.
- Ayrıştırma mantığı sunucuda Go, cihazda Dart ile yazılmıştır. İkisi de [`testdata/`](testdata) altındaki ortak örneklerle sınanır.

## Hızlı başlangıç

**Gerekenler:** Docker, mobil uygulama için [Flutter](https://docs.flutter.dev/get-started/install) 3.47 ve bir Android emülatörü ya da cihaz.

### Backend

```bash
git clone https://github.com/Mustafayildiiz/Fissio.git
cd Fissio
cp .env.example .env        # varsayılanlar geliştirme için yeterli
docker compose up --build
```

- Sağlık kontrolü: <http://localhost:8081/health> (auth) ve <http://localhost:8082/health> (expense)
- `SMTP_HOST` boşken doğrulama kodu e-posta yerine günlüğe yazılır: `docker compose logs auth | grep DEV-OTP`
- OCR'a doğrudan erişmek için `docker-compose.override.yml` içinde `ocr` servisine `ports: ["127.0.0.1:8083:8080"]` ekleyin.

### Mobil

```bash
cd fissio_mobile
flutter pub get
flutter run                                      # emülatör: backend 10.0.2.2 üzerinden bulunur
flutter run --dart-define=API_HOST=192.168.x.x   # gerçek cihaz
```

### E-posta ile fiş aktarımı (isteğe bağlı)

`.env` içinde `INBOUND_EMAIL_DOMAIN` ve `INBOUND_WEBHOOK_SECRET` dolunca açılır. Cloudflare Email Worker kurulumu, yerel geliştirme için tünel ve hata teşhisi: [docs/cloudflare-email-worker.md](docs/cloudflare-email-worker.md).

## Yayına alma

Üretim tarifi [`deploy/`](deploy) klasöründedir: Docker Compose, Caddy ve Cloudflare Tunnel.

```bash
bash deploy/derle.sh        # imajları depodan derler, git sürümüyle etiketler, deploy/paket/ hazırlar
# paketi sunucuya kopyalayın, sonra sunucuda:
sudo bash kur.sh            # kurar ya da günceller; önce yedek alır
```

- Tek adres sunulur (`/auth/*` → auth, gerisi → expense); sunucuda dışarı port açılmaz, TLS Cloudflare'de biter.
- Parolalar ve imza anahtarları kurulumda üretilir; `APP_ENV=production` iken servisler zayıf sırlarla başlamaz.
- Kurulum, geri alma ve yedek adımları: [docs/deployment.md](docs/deployment.md).
- Mobil: `flutter build apk --release --dart-define=API_BASE=https://api.ornek.com`. Release derlemesi düz HTTP'ye bağlanamaz. İmzalama için örnek: [`key.properties.example`](fissio_mobile/android/key.properties.example).

## Testler

```bash
# Go (PostgreSQL'li testler FISSIO_TEST_DATABASE_URL yoksa atlanır)
(cd services/auth && go test -count=1 ./...)
(cd services/expense && go test -count=1 ./...)

# OCR (imaj içinde)
docker build -t fissio-ocr services/ocr
docker run --rm -v "$(pwd)/services/ocr:/app" -v "$(pwd)/testdata:/testdata" -v "$(pwd)/docs:/docs" \
  -w /app fissio-ocr python -m pytest tests/ -q -p no:cacheprovider

# Mobil
(cd fissio_mobile && flutter analyze && flutter test)
```

> `FISSIO_TEST_DATABASE_URL` yalnızca atılabilir bir veritabanını göstermelidir (adında "test" geçmeli): testler şemaları siler. auth ve expense testlerini aynı anda çalıştırmayın.

Aynı testler her push ve PR'da [GitHub Actions](.github/workflows/ci.yml) üzerinde çalışır.

## Belgeler

| Belge | İçerik |
|---|---|
| [docs/openapi.yaml](docs/openapi.yaml) | API sözleşmesi; rotalar testlerle doğrulanır |
| [ROADMAP.md](ROADMAP.md) | Fazlar, riskler, kabul kriterleri, açık işler |
| [docs/deployment.md](docs/deployment.md) | Yayına alma, geri alma ve yedek |
| [docs/cloudflare-email-worker.md](docs/cloudflare-email-worker.md) | E-posta aktarımının kurulumu ve teşhisi |
| [testdata/README.md](testdata/README.md) | Ortak test örnekleri |
| [AGENTS.md](AGENTS.md) | Geliştirme kuralları, komutlar ve modül belgelerinin dizini |

## Durum

Çekirdek ürün, hesap ve eşitleme, bütçeler ve dijital fiş aktarımı çalışıyor; uygulama henüz mağazalarda değil. Açık kalan başlıca işler:

- Türkçe harfleri daha iyi okuyan hazır bir OCR modelinin denenmesi (`custom` motoru şimdilik yer tutucu).
- iOS şimdilik kapsam dışı: kaynak kod depoda, derlenip doğrulanmadı.
- Gerçek bir GİB e-Arşiv PDF'iyle doğrulama ve e-posta aktarımının üretim adresinde doğrulanması.
- Ürün bazlı fiyat takibi, garanti ve iade hatırlatmaları (planlandı).

Fissio, Yazılım Mühendisliğinde Gelişmeler (YMG) dersi kapsamında başlayan bir projedir.

## Lisans

Copyright © 2026 Mustafa YILDIZ. **Tüm hakları saklıdır.** Kod inceleme amacıyla herkese açıktır; kullanmak, kopyalamak, değiştirmek ya da dağıtmak için yazılı izin gerekir. Ayrıntılar: [LICENSE](LICENSE). Üçüncü taraf bileşenler kendi lisanslarına tabidir: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

<details>
<summary><b>English</b></summary>

**Fissio** is a personal finance app that turns receipts into expenses. Take a photo of a receipt and it extracts the merchant, date, total and line items, assigns categories and tracks your budgets. It also reads e-invoice PDFs, `.eml` files and HTML order summaries, and can import invoices forwarded to a private e-mail address.

- **Mobile:** Flutter, with on-device OCR (Google ML Kit), an offline queue and Android home screen widgets. The interface is in Turkish.
- **Backend:** two Go services (auth, expense), a Python/FastAPI OCR service running PaddleOCR, and PostgreSQL, all started with `docker compose up --build`.
- **Privacy:** with cloud sync turned off, neither photos nor recognised text leave the phone.

The app is not in the stores yet. The screenshots above use fictional data.

Copyright © 2026 Mustafa YILDIZ. All rights reserved. The source is public for review only; see [LICENSE](LICENSE).
</details>
