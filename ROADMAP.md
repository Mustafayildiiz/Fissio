# Akıllı Fiş İşleme ve Mikro Harcama Yönetimi: Yol Haritası

> Son güncelleme: 2026-12-31 (plan denetimi kararları; iş sırası Bölüm 7'de). Faz 0-9 çekirdek ürün, Faz 10 sonradan eklenen hesap/senkron/kişisel finans katmanı, Faz 15 çok kanallı dijital fiş ve e-posta aktarımı, Bölüm 7 ise gelecek fazlardır. Geliştirme kuralları ve modül belgeleri için `AGENTS.md`, API sözleşmesi için `docs/openapi.yaml`.

## 1. Proje Özeti
Kullanıcı fişi **uygulama içi kamerayla** (canlı önizleme, hizalama kılavuzu, flaş ve dokunarak odak) veya galeriden çeker; uzun fişler için 6 sayfaya kadar çekim yapılır. Görsel, cihazdaki ML Kit ile (**cihaz içi OCR**) ya da ayrı bir **OCR servisine** (Python/FastAPI, PaddleOCR) işlenir. Sunucu servisi görseli saklamaz; 1 MB'ı aşan yüklemeler okunurken bellekteki geçici alana (`tmpfs`) taşar. Hibrit yönlendirme: bulut eşitleme kapalıysa fotoğraf hiç cihazdan çıkmaz; açıkken çevrimiçiyse sunucu OCR'ı, çevrimdışıyken cihaz OCR'ı kullanılır. Çıkan ham metin **Go** backend'inde ayrıştırılır (tutar, tarih, işletme, kalemler, kategori), kullanıcı sonucu onaylar veya düzenler, kayıt **PostgreSQL**'e (çevrimdışıysa önce cihazdaki kuyruğa) yazılır. Ana ekranda haftalık/aylık özet, kategori dağılımı, aylık bütçeler ve tekrarlayan giderler gösterilir.

```mermaid
flowchart LR
  A[Flutter App] -->|JWT| B[Auth Service]
  A -->|görsel veya metin| C[Expense Service]
  A -->|ML Kit| M[Cihaz içi OCR]
  C -->|OCR_SERVICE_URL| E[OCR Service]
  E --> P[PaddleOCR]
  E --> Q[PP-OCRv5 denemesi - planlı]
  B -->|internal API| C
  C -->|internal API| B
  B --> D[(PostgreSQL: auth şeması)]
  C --> D2[(PostgreSQL: expense şeması)]
  G[Gmail / Outlook: Fwd veya filtre] -->|yönlendirme adresi| R[Cloudflare Email Routing]
  R -->|catch-all| W[Cloudflare Email Worker]
  W -->|HTTPS + X-Webhook-Secret| T[Cloudflare Tunnel]
  T -->|üretim: Caddy, geliştirme: 8082| C
```

**E-posta aktarımı (Faz 15) akışı:** Kullanıcı sipariş/fatura mailini kendine özel `alias@INBOUND_EMAIL_DOMAIN` adresine iletir. Cloudflare Email Routing mailı catch-all kuralıyla Worker'a verir (SPF/DKIM/DMARC Cloudflare'de doğrulanır). Worker ham MIME'ı `POST /webhooks/inbound-email?rcpt=...` ile expense servisine gönderir; servis alias'tan kullanıcıyı bulur, UBL-XML > PDF > HTML > metin önceliğiyle ayrıştırır, `DecideMerge` ile yinelenen/birleşen fişi karara bağlar ve sonucu `expense.inbound_history`'ye yazar. Worker hata verse bile maili reddetmez (gönderene "teslim edilemedi" gitmesin); nedenler Worker günlüğünde ve uygulamadaki "Son Aktarılan E-Postalar" listesinde görünür.

**Üretim:** Backend üretim sunucusunda, Cloudflare tüneli arkasında `https://api.fissio.dev` adresinde çalışır (2026-12-28). Worker bu adrese gönderir.

**Geliştirme ortamı:** Üretim Worker'ının `FISSIO_API_BASE` değeri ve üretim tüneli geliştirme için **değiştirilmez**; yoksa gerçek kullanıcıların mailleri geliştirme bilgisayarına gider. Webhook örnek bir `.eml` ile doğrudan yerel servise gönderilerek denenir; uçtan uca deneme gerekirse ayrı bir Worker ve ayrı bir alt alan adı kullanılır. Rehber: `docs/cloudflare-email-worker.md`.

**OCR motoru stratejisi**
- Strategy + Factory Registry deseni üç katmanda aynı biçimde uygulanır: OCR servisi (`services/ocr/ocr/`), Expense servisi (`internal/scan`, `ocr_engine.go`), mobil uygulama (`lib/ocr/ocr_engine.dart`).
- Sunucu motoru seçimi: istek parametresi `?engine=`, `X-OCR-Engine` başlığı veya `OCR_ENGINE` ortam değişkeni (varsayılan `paddleocr`). Değerler: `paddleocr`, `custom`.
- Ortak yanıt biçimi: `raw_text`, `blocks`, `confidence`, `engine`, `model_version`, `elapsed_ms`.
- `custom` motoru şu an yer tutucudur (stub). Model hazır olunca yalnızca `custom_engine.py` içindeki model yükleme ve çıkarım kısmı değişir; o zamana dek seçenek uygulamada gizlidir ve expense `custom` isteğini `paddleocr` ile işler (Bakım B3). Geri almak için: `ocr_engine.go` içindeki `engineRedirects` ve `ocr_engine.dart` içindeki `kHiddenOcrEngines`.
- Tercihler ekranında "Fiş okuma" modu (Otomatik / Sunucu / Cihaz) seçilir; "Sunucu OCR motoru" seçici yalnızca birden çok kullanılabilir motor varsa görünür. Seçimler cihazda saklanır.

**Mimari kararlar**
- Monorepo yapısı: `/fissio_mobile` (Flutter), `/services/auth`, `/services/expense`, `/services/ocr`, `docker-compose.yml` (geliştirme), `/deploy` (üretim; bkz. `docs/deployment.md`).
- DB ve OCR portu dışarı açılmaz, yalnızca Docker iç ağından erişilir (NFR-3). Tek `docker-compose up` ile tüm backend ayağa kalkar (NFR-4).
- Auth ve Expense servisleri JWT'yi (isteğe bağlı EdDSA) kendi içinde doğrular; oturumun canlılığı auth'un **internal API**'si ile sorgulanır, hesap silme expense'in internal API'sini çağırır. Servisler birbirinin şemasına SQL çalıştırmaz.
- Veri modeli: `auth.users/sessions/refresh_tokens/email_otps`; `expense.profiles` → `expenses` (`profile_id`, `client_uid`), `categories`, `category_rules`, `budgets`, `receipt_images`. Fiş fotoğrafları fişe bağlı ve hesaba özel saklanır (fiş silinince silinir); OCR servisi görsel saklamaz.
- **Çevrimdışı-öncelikli mobil**: bulut eşitleme varsayılan AÇIK; ağ hatasında fiş/profil/fotoğraf/bütçe cihaz kuyruğuna alınır ve bağlantı gelince idempotent yüklenir; son sunucu verisi önbelleklenir; çakışma 409 `conflict`. Eşitleme kapalıyken sunucuya hiçbir şey yazılmaz.
- Çok dilde yazılmış mantık (ayrıştırma, tekrarlayan gider serisi, OCR satır kurma) Go/Dart/Python'da çoğaltılır ve `testdata/` altındaki ortak altın vektörlerle sınanır.

## 2. Fazlar

| Faz | Süre | Çıktı | İlgili gereksinimler | Durum |
|---|---|---|---|---|
| 0. Hazırlık | 2-3 gün | Repo, Docker iskeleti, API sözleşmesi (OpenAPI), Figma/wireframe | NFR-4 | Büyük ölçüde tamam |
| 1. Altyapı ve Auth | 1 hafta | Postgres, Auth servisi (OTP'li kayıt/giriş, bcrypt, JWT, oturumlar), JWT middleware | FR-1.1 - 1.4, NFR-3 | Tamam |
| 2. Fiş ayrıştırma motoru | 1-1,5 hafta | `POST /receipts/parse`: tutar, tarih, işletme, kalemler, kategori, mutabakat, örnek fiş test seti | FR-3.1, 3.2 | Tamam |
| 3. Harcama CRUD ve rapor | 1 hafta | `/expenses` CRUD, `/reports/summary?period=week\|month` | FR-4.1 - 4.3 | Tamam |
| 4. Flutter temel | 1 hafta | Giriş/kayıt ekranları, token saklama (secure storage), API istemcisi, navigasyon | FR-1 | Tamam |
| 5. Kamera ve OCR | 1 hafta | **Uygulama içi kamera**, izin akışı, OCR servisi (PaddleOCR), cihaz içi OCR, motor soyutlaması | FR-2.1 - 2.4, NFR-1, NFR-2 | Tamam (SRS'ten sapmalar Bölüm 5'te; NFR-1 ve sunucu süre ölçümü açık) |
| 5b. OCR motoru iyileştirme | Önce kısa deneme | Hazır PP-OCRv5 Latin modelini denemek; eğitim kararı sonuca bağlı | FR-2 | Bekliyor |
| 6. Önizleme/override ve liste | 1 hafta | Onay ekranı, düzenleme, kaydet, harcama listesi, güncelle/sil | FR-3.3, 3.4, FR-4.2 | Büyük ölçüde tamam |
| 7. Analiz ekranı | 4-5 gün | Haftalık/aylık özet, kategori dağılımı, boş durum | FR-4.3, UC-03 | Tamam (grafik kütüphanesi kullanılmadı) |
| 8. Hata yönetimi ve test | 1 hafta | İzin reddi, okunamayan fiş modalı, ağ hatası, birim/entegrasyon/widget testleri | Bölüm 8 | Tamam (E2E senaryo açık) |
| 9. Cilalama ve teslim | 3-4 gün | Dokümantasyon, demo videosu, sunum, gerçek fişlerle son test | Tümü | Sürüyor (README, ekran görüntüleri ve lisans tamam; video, sunum ve son test açık) |
| 10. Hesap, senkron ve kişisel finans | - | OTP'li hesap, profil izolasyonu, offline-first, bütçe, tekrarlayan gider, widget, veri aktarımı | - | Tamam |
| 15. Dijital fiş ve e-posta aktarımı | - | PDF/.eml/HTML/UBL-XML okuma, akıllı birleştirme, kullanıcıya özel yönlendirme adresi, Cloudflare Email Worker, aktarım geçmişi, duraklatma | - | Uygulandı; canlı e-posta akışı 2026-11-23'te doğrulandı (üretim adresinde e-posta akışı ve GİB PDF doğrulaması açık) |

Fazlar sonradan netleşen ihtiyaçlara göre genişlemiştir; Faz 10 ilk plana dahil değildi.

## 3. Faz Detayları

### Faz 0: Hazırlık
- [x] Git reposu ve klasör yapısı
- [x] OpenAPI sözleşmesi (`docs/openapi.yaml`): rota tabloları sözleşmeyle `TestRoutesMatchOpenAPISpec` (auth, expense) ve `test_openapi_contract.py` (ocr) ile doğrulanır
- [ ] Flutter, Go ve Docker kurulumu; Android emülatörü veya fiziksel cihaz
- [ ] 15-20 gerçek Türk fişi örneği topla (BİM, Migros, A101, Opet, Shell). Kişisel bilgileri maskele. (Gerçek PaddleOCR çıktıları `realreceipts_test.go` içinde mevcut; 9 etiketli fotoğraf yalnızca yerelde, `services/ocr/eval/receipts/` altında ve git dışında.) Yalnızca kendi fişlerimiz ya da izin alınmış fişler kullanılır; metin depoya girmeden önce maskelenir; ölçüm için sunucuya kopyalanan fotoğraflar iş bitince silinir.

### Faz 1: Altyapı ve Auth
- [x] `docker-compose.yml`: postgres (portu dışarı açma), auth, expense, ocr. `healthcheck` ve `depends_on` ekle.
- [x] Şema migrasyonları (`migrate()` her serviste; `db/init.sql` yalnızca şemaları açar)
- [x] Auth: 6 haneli e-posta OTP doğrulaması (SMTP ya da geliştirme için log), şifre sıfırlama (kodla), `bcrypt` (DefaultCost = 10), 15 dk access JWT + 30 gün rotasyonlu refresh token, cihaz/oturum yönetimi (uzaktan çıkış, tüm cihazlardan çıkış), KVKK hesap silme
- [x] Gin JWT middleware (her serviste ayrı `jwt.go`, paylaşılan paket değil; hata kodu sözleşmesi `contract_test.go` ile korunur)
- [x] Birim testleri: yinelenen e-posta, yanlış kod/şifre, süresi dolmuş token (`unit_test.go`, `auth_pg_test.go`)

### Faz 2: Ayrıştırma motoru (projenin çekirdeği)
- [x] **Tutar**: `TOPLAM`, `TOPLAM TUTAR`, `GENEL TOPLAM`, `TUTAR` etiketlerinden sonra `*?\d+[.,]\d{2}` biçimi. Türkçe ondalık virgülünü ve binlik noktasını normalize et. Etiket bulunamazsa en büyük tutarı adaylık olarak kullan. `KDV` satırlarını hariç tut.
- [x] **Tarih**: `dd.MM.yyyy`, `dd/MM/yyyy`, `dd-MM-yy`
- [x] **İşletme**: İlk anlamlı satırlar. Bilinen markalar sözlüğü ile birleştir.
- [x] **Kategori**: 11 sabit kategori, hibrit işletme + kalem sınıflandırması, kullanıcıya özel öğrenilen kurallar. Türkçe büyük/küçük harf normalizasyonu (İ/ı) ve OCR hatalarına tolerans.
- [x] Yanıtta alan başına `confidence` ve `needs_manual` bayrağı dön. Tutar bulunamazsa bu bayrak Bölüm 8'deki modalı tetikler.
- [x] Kalemler, özet satırları (KDV, indirim, ara toplam), toplam mutabakatı (`reconcile`) ve çok sayfalı fiş birleştirme (`MergePageTexts`)
- [x] Tablo tabanlı testler: altın vektörler (`testdata/parse/*.json`) ve gerçek PaddleOCR çıktıları (`realreceipts_test.go`); Go ve Dart aynı vektörleri okur

### Faz 3: Harcama CRUD ve raporlama
- [x] CRUD uçları, her sorguda `user_id` filtresi (başka kullanıcının veriye erişimini engelle)
- [x] Sayfalama ve tarih filtresi; artımlı eşitleme (`?since=`, `/expenses/ids`)
- [x] Rapor: `GROUP BY category` ile haftalık/aylık toplamlar ve yüzde dağılımı
- [x] Tutar için `NUMERIC(12,2)` kullan

### Faz 4-5: Flutter, kamera ve OCR
- [x] State management: düz `ChangeNotifier` (`app_state.dart`), tek HTTP istemcisi (`api.dart`), `flutter_secure_storage`
- [x] **Uygulama içi kamera** (`camera` paketi, `ScanCameraPort` arkasında): canlı önizleme, yarı saydam hizalama çerçevesi, flaş (Kapalı/Otomatik/Sürekli fener), dokunarak odak, 6 sayfaya kadar çoklu çekim + küçük resim şeridi + sayfa silme, "Taramayı başlat" düğmesi, galeri ve manuel giriş geçişi
- [x] Kamera izni reddedilirse çökmek yerine yedek ekran: "Ayarlardan izin ver" (`permission_handler`), galeriden seç, manuel gir
- [x] Kamera yaşam döngüsü: arka plana alınınca kaynak bırakılır, dönünce yeniden açılır; donanım bir port arkasında olduğundan testlerde `MissingPluginException` oluşmaz
- [x] OCR servisi: FastAPI, `/ocr/extract`, PaddleOCR (PP-OCRv4 mobile, `OCR_LANG=tr`); girdi sınırları ve eşzamanlılık kontrolü
- [x] Strategy + Factory Registry: OCR servisi, Expense servisi ve mobil istemcide aynı desen
- [x] **Cihaz içi OCR** (ML Kit) + hibrit yönlendirme (Otomatik / Sunucu / Cihaz)
- [x] Geçici görüntü dosyasını okuduktan sonra `finally` bloğunda sil; galeri orijinaline dokunma (`readAndDelete`, `picked_image_test.dart`) (FR-2.3)
- [ ] Baş aşağı okunan tutarlar: PaddleOCR açı sınıflandırıcısı kısa tutar kutularını bazen ters çeviriyor (`*89,90` → `06'68*`, `%08` → `80%`), kalem düşüyor. 2026-12-04'te sentetik fişin yeniden sıkıştırılmış kopyalarıyla görüldü.
  - [ ] `OCR_USE_ANGLE_CLS` ayarını compose ile servise geçir; sınıflandırıcı eşiğini `config.py`'ye ekle; ikisi için `evaluate.py`'ye deney kolu ve ters okunan tutar sayacı ekle
  - [ ] Yeni örnekleri mevcut 9 fişten ayrı bir sette tut: sentetik fişin 20 yeniden sıkıştırılmış kopyası (önce hatanın görüldüğü doğrulanır) ve gerçekten 180° dönük bir fiş
  - Kabul: mevcut 9 fişte (`--receipts` ile sabit, aynı ayarlarla) toplam 6/9 ve kalem 174/202 gerilemez; 20 kopyada ters okunan tutar 0; 180° dönük fişte toplam doğru
- [ ] OCR süresini ölç: üretim sunucusunda, sayfa başına, model ısındıktan sonra, 9 fişin her biri 5 kez. Hedef: p95 < 3 sn; medyan da raporlanır. Yalnızca süre, motor ve sayfa sayısı loglanır; fiş metni loglanmaz.
- [x] OCR servisinin görseli kalıcı saklamadığını ve loglamadığını test et. Test **1 MB'tan büyük** görselle yapılır (küçük görsel zaten bellekte kalır): `services/ocr/tests/test_upload_privacy.py`

### Faz 5b: OCR motoru iyileştirme
Karar (2026-12-31): 9 etiketli fiş değerlendirmeye yeter, model eğitmeye yetmez. Önce Türkçe harfleri (ş, ğ, İ) destekleyen hazır model denenir.
- [ ] Taban: açı işi (Faz 4-5) bittikten sonra bugünkü motoru aynı 9 fişte yeniden ölç
- [ ] Türkçe harf ölçüsü: `evaluate.py` adları karşılaştırırken ş/ğ/İ'yi s/g/i'ye çevirdiği için bu harflerdeki düzelmeyi göstermez. Elle doğrulanmış kısa bir ad listesiyle, harf çevirmeden karakter doğruluğu ölç
- [ ] Deneme: üretime dokunmadan ayrı bir konteynerde, PaddleOCR 3.x ile `latin_PP-OCRv5_mobile_rec`. Değerlendirme için 3.x bağdaştırıcısı yazılır; satır kurma ve yinelenen ayıklama aynı kalır
  - Devam: toplam ve kalem tabandan kötü değil, en az biri ya da Türkçe harf doğruluğu daha iyi, süre p95 < 3 sn
  - Dur: değilse 5b askıya alınır; eğitim verisi toplamak ayrı bir karar olur
- [ ] Sonucu belgele (doğruluk, süre, model sürümü). "Devam" çıkarsa PaddleOCR 2.x'ten 3.x'e geçiş ve motorun kimliği (`paddleocr` yerine mi, `custom` olarak mı) ayrı kararlaştırılır
- "Custom OCR" seçeneği gizli (Bakım B3); motor `custom` olarak gelirse yeniden açılır
- [x] Tercihler ekranında sunucu OCR motoru seçici, seçim cihazda kalıcı (`pref_ocr_engine`)
- [x] Seçilen motoru OCR isteğiyle (`engine` parametresi) gönder (yanıttaki `engine`/`model_version` OCR `metadata` ile istemciye iletilir, fişe kaydedilmez)

### Faz 6-7: Kullanıcı arayüzü
- [x] Önizleme formu: tutar, tarih, kategori, işletme adı ve kalemler tek ekranda (`receipt_form_page.dart`); fotoğraflar fişe eklenir
- [x] Liste ekranı: aya göre gruplu liste, detay, düzenleme, silme.
- [ ] Liste ekranı: kaydırarak silme
- [x] Ana ekran/analiz: hafta/ay seçici, toplam ve önceki dönemle karşılaştırma, kategori dağılımı çubukları, boş durum ekranı (`home_page.dart`, `stats.dart`)

### Faz 8: Hata yönetimi ve test
- [x] Kamera izni reddedildi → yedek ekran, ayarlar bağlantısı, galeri ve manuel yolları (`scan_camera_test.dart`)
- [x] OCR boş veya tutar bulunamadı → "Fiş net okunamadı, bilgileri manuel girmek ister misiniz?" modalı
- [x] Ağ hatası → fiş cihaz kuyruğuna alınır, başlıkta küçük çevrimdışı rozeti gösterilir, bağlantı gelince otomatik yüklenir (SRS 7. madde için çözüm: kullanıcı veri kaybetmez)
- [x] 401 yanıtı → sessiz token yenileme; yenileme reddedilirse otomatik çıkış
- [x] Test: Go birim ve PG'li entegrasyon testleri, OCR pytest, Flutter widget/birim testleri (`flutter test`), mimari sözleşme testleri, CI (`.github/workflows/ci.yml`)
- [ ] 1-2 uçtan uca senaryo otomasyonu (şu an docker yığınında elle doğrulanıyor)

### Faz 10: Hesap, senkron ve kişisel finans
- [x] E-posta OTP ile doğrulanan hesap, şifre sıfırlama, oturum/cihaz yönetimi (`sessions_page.dart`), hesap silme (auth ↔ expense internal API, ertelenen silme süpürücüsü)
- [x] Hesap bazlı profil izolasyonu: `User → Profiles → Receipts`, profil avatarları, hesap/profil arası erişim 404
- [x] Varsayılan bulut senkronu + tam offline-first mimari: kuyruk, okuma önbelleği, çevrimdışı düzenleme/silme, çakışma (409), üstel geri çekilme, disk görsel önbelleği
- [x] Cihaz içi ML Kit OCR + hibrit yönlendirme; cihaz tarafı ayrıştırıcı (Dart) altın vektörlerle Go ile eşitlenir
- [x] Kategori bazlı ve toplam aylık bütçe limitleri (%80 uyarı, %100 aşım bildirimi)
- [x] Sabit/değişken tekrarlayan gider projeksiyonu (seri tekilleştirme, ödenen/kalan, 3 aylık ortalama), hatırlatma bildirimleri
- [x] Android ana ekran widget'ları (4 adet): aylık toplam + "Fiş tara" + "Dijital fiş"; yalnızca "Fiş tara"; yalnızca "Dijital fiş"; ikili kısayol. Tercihler > Widget renk teması (Sistem / Açık / Koyu / Marka) hepsine uygulanır (iOS kaynağı yazıldı, doğrulanmadı)
- [x] Dijital fiş / e-fatura (PDF) içe aktarma: metin katmanı cihazda okunur (OCR yok), taranmış PDF OCR hattına düşer; "Paylaş → Fissio" (Android) ve `fissio://import-digital`; mükerrer engeli yalnızca ETTN UUID / `VKN_FaturaNo` ile (`document_no`, 409 `duplicate_document`)
- [x] Tercihler > "Fiş detayında OCR motorunu göster" anahtarı (varsayılan açık)
- [x] OCR/ayrıştırma kalitesi (9 yeni gerçek fiş): satır çiftlerinden eğim kestirimi (kıvrık kağıt), iptal/iade satırları, tutara yapışık TL, tarihe yapışık saat, KDV+toplam yer değişimi, KDV'siz e-fatura mutabakatı, başlığı kırpık fişte işletme uydurmama
- [x] JSON/CSV içe/dışa aktarım (Veri Yönetimi)
- [x] Marka paleti, tema ve uygulama ikonu seçimi; ilk kullanım tanıtım rehberi; destek/hakkında/gizlilik sayfaları
- [x] Üretim sertleştirmesi: DB rolleri, EdDSA JWT, zayıf sır kontrolü, Caddy ile tek origin (TLS Cloudflare'de), hız/eşzamanlılık sınırları
- [x] Mimari sözleşme testleri: OpenAPI rota testleri, hata kodu sözleşmesi (`contract_test.go`), Go/Dart/Python altın vektörleri

## 4. Riskler

| Risk | Etki | Önlem |
|---|---|---|
| OCR kalitesi düşük (buruşuk, soluk termal fiş) | Yüksek | Uygulama içi kamerada çekim rehberi çerçevesi, flaş/fener ve dokunarak odak (uygulandı), çok sayfalı çekim, manuel giriş yedeği |
| Fiş şablonlarının çeşitliliği | Orta | Test seti büyüt, kuralları veri odaklı tut, kullanıcıya özel öğrenilen kurallar |
| PaddleOCR sunucuda ağır çalışır (CPU süresi, imaj boyutu, bellek) | Orta | Mobile model varyantı, çıkarım kilidi + işçi süreçleri, bellek sınırı, ölçüm ve loglama, gerekirse GPU seçeneği (`OCR_USE_GPU`) |
| Yeni OCR modeli bugünkü kaliteyi geçemez | Orta | Varsayılan motor PaddleOCR kalır; önce 9 fişlik deneme, geçme ve durma ölçütleri Faz 5b'de |
| Görselin ağ üzerinden OCR servisine gitmesi (gizlilik) | Orta | Bulut eşitleme kapalıyken cihaz OCR'ı zorunlu (fotoğraf cihazdan çıkmaz), servis içi ağ, OCR servisi görseli saklamaz (geçici dosya bellekte, `tmpfs`) |
| Fiş fotoğraflarının sunucuda saklanması (KVKK/gizlilik) | Orta | Yalnızca sahibinin JWT'siyle erişim (sahiplik JOIN ile doğrulanır), fiş silinince CASCADE ile silinir, hesap silmede tüm veri temizlenir, jpeg/png/webp dışı reddedilir; veri büyürse dosya sistemi/nesne depolamaya taşınır (Bölüm 7) |
| Kamera/izin farklılıkları (cihaz, işletim sistemi sürümü) | Orta | Donanım `ScanCameraPort` arkasında; açılamazsa yedek ekran (galeri/manuel), her cihazda gerçek kamera elle doğrulanmalı |
| JWT sırrının kod içinde kalması | Orta | `.env` ve compose değişkenleri; `APP_ENV=production` zayıf sırları reddeder; isteğe bağlı EdDSA anahtar çifti |
| Mantığın Go/Dart/Python'da çoğaltılması (sapma riski) | Orta | `testdata/` altın vektörleri, kaynak-gerçek tablosu (`AGENTS.md`), sözleşme testleri |
| Worker değişkenleri deploy'da silinebilir, sır uyuşmayabilir ya da sunucu kapalıyken mail işlenmez | Orta | Worker mail reddetmez, mail kullanıcının kutusunda kalır; her Worker deploy'unda Variables kontrolü (`docs/cloudflare-email-worker.md`) |
| Kapsam büyümesi | Orta | Çoklu para birimi gibi özellikler bu sürümün dışında; yeni fikirler Bölüm 7'de sıralı |

## 5. SRS'te Netleştirilmesi Gereken Noktalar
1. **Servis ayrımı**: Tek Postgres, ayrı şemalar (`auth`, `expense`); servisler birbirinin şemasına dokunmaz, internal API ile konuşur. (Karar verildi)
2. **API gateway**: Üretimde Caddy ile tek origin (`/auth/*` → auth, diğerleri → expense). Geliştirmede istemci iki porta bağlanır. (Karar verildi)
3. **Refresh token**: uygulandı (15 dk access + 30 gün tek kullanımlık refresh, DB'de hash'li; bkz. `docs/auth.md`).
4. **Ham metin saklama**: `raw_text` veritabanında saklanmaz, yalnızca yanıtta döner. (Karar verildi)
5. **Kategori listesi**: 11 sabit kategori ile başlandı; kullanıcıya özel kurallar ve anahtar kelimeler öğrenilir. Kullanıcı kategori ekleyemez. (Karar verildi)
6. **Platform**: Android. iOS kapsam dışı (2026-12-31): derleme ve doğrulama Mac gerektirir; mevcut iOS kaynakları depoda kalır. (Karar verildi)
7. **Ağ hatasında kayıt**: Çözüldü: fiş çevrimdışı kuyruğa alınır, form verisi kaybolmaz.

### SRS'ten sapmalar
SRS ilk tasarımı anlatır. Ürün aşağıdaki kurallardan bilinçli olarak ayrılır.

| SRS kuralı | Üründeki karar | Gerekçe | Doğrulama |
|---|---|---|---|
| Kapsam 1.2, FR-2.3, NFR-2: görsel sunucuya gitmez ve saklanmaz | Eşitleme açıkken (varsayılan) fotoğraf sunucuda okunur ve fişle birlikte hesaba özel saklanır; eşitleme kapalıyken cihazdan çıkmaz | Daha iyi okuma, cihazlar arası erişim | Erişim yalıtımı `isolation_pg_test.go` |
| FR-2.2: metin ML Kit ile çıkarılır | Hibrit: çevrimiçiyken sunucu OCR'ı, çevrimdışıyken ML Kit | Okuma doğruluğu beklentisi | Sunucu: `services/ocr/eval`; ML Kit ile karşılaştırma yapılmadı |
| NFR-1: ML Kit ortalaması < 1,5 sn | Kural geçerli, ölçülmedi; sunucu OCR'ı için ayrıca < 3 sn hedefi var | - | Açık: gerçek cihazda ölçülecek (yayın kontrolü) |
| Bölüm 7-8: internet zorunlu, ağ kesintisinde kuyruğa alınmaz | Çevrimdışı çalışır, fiş kuyruğa alınır | Kullanıcı veri kaybetmesin | `app_state_test.dart` |
| FR-2.4: istemci ham metni JSON olarak iletir | Cihaz OCR'ında geçerli; sunucu OCR'ında istemci görsel gönderir | Hibrit OCR | OpenAPI sözleşme testleri |
| Bölüm 2: Android / iOS | Yalnızca Android | iOS derlemesi Mac gerektirir | - |
| SRS'te yok: Faz 10 ve 15 | Uygulandı | Sonradan eklenen ihtiyaçlar | Faz maddelerindeki testler |
| SRS'te yok: Faz 13 ve 14 | Planlandı: FR-5 (ürün fiyat takibi), FR-6 (garanti ve iade takibi) | Yeni özellikler | Faz maddelerindeki kabul ölçütleri |

## 6. Kabul Kriterleri
- [ ] `docker-compose up` ile servisler ek ayar olmadan çalışır; dışarıdan Postgres ve OCR portuna bağlanılamaz. (Yığın doğrulandı; temiz makinede son kontrol açık)
- [x] Fiş çekimi (uygulama içi kamera) → önizleme → kayıt akışı çalışır.
- [x] Fiş fotoğrafları yalnızca fişe bağlı ve hesaba özel saklanır: OCR servisi saklamaz (geçici dosya bellekte, `tmpfs`), fiş silinince fotoğrafları da silinir, başka kullanıcı erişemez, cihazdaki geçici dosya silinmiştir (galeri orijinaline dokunulmaz).
- [x] Uzun fişler için birden fazla fotoğraf (uygulama içi kamerada peş peşe çekim veya galeriden çoklu seçim) tek fiş olarak taranır; fotoğraflar fiş detayında görüntülenir.
- [ ] OCR süresi ölçülür ve hedef değerin altındadır (sunucu tarafı).
- [x] Tercihler'den OCR modu (Otomatik/Sunucu/Cihaz) ve sunucu motoru (PaddleOCR/Özel OCR) seçilebilir, seçilen motor OCR isteğinde kullanılır. (Özel motor hâlâ stub; tek motor kaldığı için motor seçici gizli, Bakım B3)
- [x] Haftalık ve aylık özetler doğru toplamları gösterir (`stats_test.dart`, `reports/summary` testleri).
- [x] Bölüm 8'deki hata senaryoları çalışır (kamera izni reddi, okunamayan fiş, ağ hatası/çevrimdışı, oturum süresi dolması).

## 7. Sıradaki İşler ve Gelecek Fazlar
İş sırası (2026-12-31 kararı); her madde ayrı bir PR olarak ele alınır:
1. Bakım (B1-B5, bu sırayla)
2. Yayın kontrol listesi ve v1.0.x sürümü
3. OCR süre ölçümü, baş aşağı okunan tutarlar (Faz 4-5), ardından hazır model denemesi (Faz 5b)
4. Faz 13a, Faz 14, Faz 13b

Fırsat oldukça: E2E akışı, kaydırarak silme, temiz makinede kurulum denemesi, Faz 9'un kalanları. Ertelenen: Faz 11 (somut bir ihtiyaç doğana kadar) ve Faz 12'nin toplu taşıması (Faz 13-14 dokundukça parça parça ayrılır). Kapsam dışı: iOS.

### Bakım
- [x] **B1. Bağımlılıklar (PR 12):** Go ≥ 1.26, `golang.org/x/net` ≥ 0.62.0, desteklenen bir Alpine sürümü. Kabul: CI'da `govulncheck` temiz, testler yeşil, `AGENTS.md`'deki eski sürüm sabitleme kuralı güncel
- [x] **B2. Dağıtım dosyaları:** üretimde kullanılan, sır içermeyen dosyaları `deploy/` altına al. Kabul: tek geçerli dağıtım tarifi kalır (`deploy/`, `docs/deployment.md`; eski `docker-compose.prod.yml` ve kök `Caddyfile` kaldırıldı), imajlar git sürümüyle etiketlenir
- [x] **B3. Custom OCR seçeneği:** çalışan bir model gelene dek gizle; kayıtlı `custom` tercihi `paddleocr` sayılsın
- [x] **B4. OCR geçici dosyası ve loglar:** hem geliştirme hem `deploy/` compose'unda OCR için boyut sınırlı `/tmp` `tmpfs` (1 MB'ı aşan yüklemeler geçici dosyaya taşar) ve tüm servislere log boyutu/dosya sınırı. Kabul: 1 MB üstü görselle test; `app.py`'deki "diske yazılmaz" açıklamaları gerçeğe uygun
- [x] **B5a. Gizlilik metni:** sunucudaki yedeklerin ve istek kayıtlarının saklama sınırı gerçek ayarlarla aynı (`deploy/yedekle.sh`: son 14 yedek; log boyut sınırı)
- [ ] **B5b. Dış yedek (ertelendi, 2027-01-02):** haftalık, otomatik, şifreli dış yedek; son 4 kopya tutulur. Yapılınca gizlilik metnine dış kopyaların süresi eklenir. Kabul: dış kopyadan bir geri yükleme başarılı

### Yayın kontrol listesi (v1.0.x)
Yeni özelliklerden önce, B3 ve B5a'yı içeren **yeni** bir APK ile gerçek bir Android cihazda tamamlanır; ardından bu sürüm yayımlanır (Custom OCR seçeneği yayındaki v1.0.0'da duruyor).
- [ ] Release APK ile `https://api.fissio.dev` üzerinden kayıt, giriş, tarama ve eşitleme
- [ ] Uygulama içi kamera: flaş/fener, odak, ön plan-arka plan geçişi
- [ ] Ana ekran widget'ları ve renk temaları
- [ ] `.eml` ve PDF paylaşımı; gerçek bir GİB e-Arşiv PDF'i
- [ ] ML Kit süresi: ortalama < 1,5 sn (NFR-1)
- [ ] E-posta aktarımı üretim adresinde (bkz. Diğer açık işler)
- [ ] Android geliştirici doğrulaması: Play dışı dağıtım için kayıt gereği ve tarihi kontrol edilir

### Faz 11: Go servisleri arası ortak modül sadeleştirmesi (ertelendi)
Karar (2026-12-31): kopya kod küçük ve sözleşme testleriyle korunuyor; ihtiyaç doğana kadar yapılmaz.

Bugün `auth` ve `expense` ayrı `go.mod` dosyalarıdır; `jwt.go` (token doğrulama), hata kodu sözleşmesi, ortam değişkeni okuma yardımcıları (`envint`), CORS/internal-token ara katmanları iki yerde kopyadır ve yalnızca `contract_test.go` ikilisiyle senkron tutulur.
- [ ] Ortak paketi belirle (JWT doğrulama, hata kodları, config yardımcıları, internal-token middleware) ve `go.work` + ortak `internal`/`pkg` modülü ile tek kaynağa indir
- [ ] Kopya testleri (`contract_test.go`, `envint_test.go`, `accesskeys_test.go`) tek yerde birleştir; davranış değişmediğini mevcut testlerle kanıtla
- [ ] Docker imajlarının ortak modülü derleme bağlamına alması (`.dockerignore`, katman önbelleği)

### Faz 12: `ledger` / `media` paket ayrımı (expense) (ertelendi)
Karar (2026-12-31): toplu taşıma yapılmaz; Faz 13-14 dokundukça parça parça ayrılır.

`package main` içinde ~2.500 satır handler/DB/gin birbirine bağlı; saf mantık (`receiptparse`, `scan`) zaten ayrıldı, kalan kısım ertelendi.
- [ ] `internal/ledger`: harcamalar, profiller, bütçeler, tekrarlayan giderler, kurallar, raporlar (HTTP'den bağımsız servis katmanı + depo arayüzü)
- [ ] `internal/media`: fiş fotoğrafları ve avatarlar, `BlobStore` arayüzü (Postgres `bytea` uygulaması; ileride dosya sistemi/nesne depolama)
- [ ] Taşıma sırasında davranış korunur: `isolation_pg_test`, `integration_pg_test`, OpenAPI rota testi yeşil kalır

### Faz 13: Ürün bazlı fiyat değişimi ve enflasyon takibi
Bugün kalemler `{name, amount, category_id}` olarak saklanır. Miktar ve birim fiyat saklanmadığı, ham metin de tutulmadığı için geçmiş fişler sonradan doldurulamaz. Bu yüzden faz ikiye bölündü (2026-12-31).

**13a. Miktar ve birim fiyatı sakla (erken yapılır)**
- [ ] Önce veri kararı (Faz 14 ile ortak), kısa bir tasarım notu olarak:
  - Kalemlere kalıcı kimlik (`uid`). Kimlik göndermeyen eski uygulama için eşleştirme: ad + tutar + sıra; eşleşme belirsizse ne olacağı yazılır
  - Alanın gönderilmemesi "koru", `null` "temizle" anlamına gelir mi; bugün ikisi de "koru"
  - Miktarın birimi (adet, kg, g, l) saklanır
- [ ] Ayrıştırıcıdaki miktar satırlarından miktar, birim ve birim fiyatı çıkar (Go otorite, Dart ikizi, ortak altın vektörler)
- [ ] Alanları isteğe bağlı olarak kalemlerde sakla: OpenAPI, toplu yükleme, e-posta aktarımı, fiş birleştirme, JSON yedeği ve eşitleme kapalı kullanım dahil
- [ ] Eski uygulama sürümü bir fişi düzenlediğinde, eşleşen kalemlerin yeni alanları korunur (aynı ad ve tutarda iki kalem içeren fiş dahil, test ile)

**13b. Eşleştirme ve grafik**
- [ ] Önce kendi dışa aktarılan verinle ad eşleştirmeyi elle dene; sonuç yetersizse faz durur
- [ ] Kalem adı normalizasyonu hesaplanan bir anahtarla başlar; `expense.products` tablosu ancak gerekirse eklenir
- [ ] Mobil: ürün fiyat geçmişi grafiği, zam uyarısı, kişisel enflasyon göstergesi
- [ ] Gizlilik: yalnızca kullanıcının kendi verisi; eşitleme kapalıyken cihaz içi hesaplama

### Faz 14: Garanti ve iade süresi takibi
Karar (2026-12-31): garanti fişe değil **ürüne (kaleme)** bağlıdır; aynı fişteki iki ürünün süresi farklı olabilir.
- [ ] Kalem düzeyinde isteğe bağlı "garanti bitişi" ve "iade son günü" (OpenAPI, toplu yükleme, fiş birleştirme ve JSON yedeği dahil)
- [ ] Koruma, temizleme ve eski sürüm davranışı Faz 13a'daki ortak veri kararına uyar (test ile)
- [ ] Süreler düzenlenebilir öneridir, kesin hukuki bilgi olarak gösterilmez. Yeni ürün garantisi ve mesafeli satıştaki cayma süresi mevzuat tam metninden teyit edilir; cayma süresi mağaza alışverişine önerilmez
- [ ] Yaklaşan bitişler listesi ve bildirimler (`planReminders` yalnızca tekrarlayan giderler içindir; ayrı bir planlayıcı gerekir)
- [ ] Fiş fotoğrafına garanti belgesi olarak kolay erişim

### Faz 15: Çok kanallı dijital fiş, akıllı birleştirme ve e-posta aktarımı (uygulandı)
Dijital fiş yalnızca PDF değildi; Yemeksepeti/Trendyol/Google Play/Spotify gibi platformlar HTML e-posta gövdesinde sipariş özeti, günler sonra e-Arşiv PDF'i yollar.
- [x] HTML → temiz metin (Go `internal/digital` otorite, Dart ikizi), "İlet" önsözü temizliği, `.eml`/MIME ayrıştırma (PDF > HTML > düz metin; zip içi PDF), ortak altın vektörler (`testdata/`)
- [x] `order_id` + türetilmiş `has_official_invoice` (`document_no`'dan); mükerrer reddi (409 `duplicate_order`), ön özet + resmi fatura birleştirme (`DecideMerge`: sunucuda `POST /expenses`, `/expenses/bulk`, webhook; cihazda aynı karar), aynı gün iki sipariş asla birleşmez
- [x] Kullanıcıya özel yönlendirme adresi + `POST /webhooks/inbound-email` (`X-Webhook-Secret`), Gmail onay kodu yakalama (fiş değildir), alias başına limit, hesap silme temizliği
- [x] Android/iOS paylaşım hedefleri: PDF + `.eml` + HTML; offline-first cihaz içi işleme
- [x] Hibrit onboarding: ilk açılışta opsiyonel e-posta adımı (yalnızca senkron açık + sunucuda yapılandırılmışsa); Ayarlar'da iki bağımsız rehber (Uygulama Rehberi / E-Posta Kurulum Sihirbazı) + "Yeni" rozeti + ana sayfa kartı
- [x] E-posta aktarım geçmişi (`expense.inbound_history`, son 50), `last_status`/`last_received_at` her mailde güncellenir, UBL-XML eki desteği, duraklat/devam, bağlantı testi, Gmail filtresi rehberi
- [x] **Canlı doğrulama (2026-11-23):** gerçek Cloudflare Email Routing + Email Worker + Gmail yönlendirmesi + Gmail onay maili uçtan uca çalıştı (`inbound_history`: `saved/created`, `ignored/gmail_confirmation`; 21 ve 23 Kasım). Email Routing Activity Log'da SPF/DKIM/DMARC/ARC = pass
- [x] **Olay (2026-11-23) ve çıkarılan dersler:** mailler "Handled" görünüp fişe dönüşmedi. Kök neden: Worker yeniden deploy edilirken `FISSIO_API_BASE` ve `INBOUND_WEBHOOK_SECRET` değişkenleri silinmişti (Worker günlüğü: `tanımlı değil; mail işlenmedi (ret yok)`); ardından sır Cloudflare'e farklı girildi (`webhook sırrı reddedildi (401)`); ayrıca Quick Tunnel süreci çalışmıyordu. Düzeltme: değişkenler yeniden girildi, yeni sır üretildi (`.env` ve Worker'da aynı), tünel yeniden açıldı. Worker'a zararsız bir `fetch` işleyicisi eklendi (tarayıcıdan açılınca "Handler does not export a fetch()" hatası yerine 200 döner). Ders: her deploy sonrası Variables sayfası kontrol edilmeli; sır `openssl`/PowerShell ile üretilen düz hex olmalı
- [ ] Gerçek bir GİB e-Arşiv PDF'iyle sunucu PDF okuma doğrulaması (CID/ToUnicode fontlar), cihazda `.eml` paylaşım teslimi
- [x] Kalıcı Cloudflare Tunnel: üretim sunucusunda, `api.fissio.dev` (2026-12-28)

### Diğer açık işler
- [ ] E-posta aktarımını üretim adresinde doğrula: Worker `https://api.fissio.dev` adresine bakıyor (2026-12-31); kalan: `INBOUND_WEBHOOK_SECRET` sunucudakiyle aynı ve gerçek bir sipariş maili `expense.inbound_history`'de satır oluşturuyor
- [ ] Liste ekranında kaydırarak silme; E2E senaryo otomasyonu (önce compose üzerinde tek bir API akışı: kayıt, OTP, tarama, kaydetme, silme)
