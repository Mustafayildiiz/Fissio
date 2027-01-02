# Dijital fiş ve e-posta aktarımı

Saf mantık: Go [`services/expense/internal/digital/`](../services/expense/internal/digital) (otorite), Dart `receipt_parser/{html_text,digital_ids,eml,digital_receipt}.dart`. Webhook: `services/expense/inbound*.go`. Worker kurulumu, geliştirmede deneme ve 5.7.1 teşhisi: [cloudflare-email-worker.md](cloudflare-email-worker.md).

## Kaynak önceliği

- **Sunucu (webhook):** UBL-TR XML eki (zip içindeki dahil) > PDF metin katmanı > HTML > düz metin. Bir mail tek fiştir; bozuk kaynakta sıradakine düşülür. Doğrudan PDF eki en çok 5.
- **Cihaz:** PDF metin katmanı > PDF sayfalarının OCR'ı > HTML.
- Sunucuda taranmış (metinsiz) PDF OCR'a **gönderilmez**; Go'da PDF'ten görsel üretimi yoktur, bilinçlidir.
- PDF okuma `recover()` ile sarılı ve boyut sınırlıdır.

### UBL

- `ParseUBL` ad alanından bağımsızdır, DTD/XXE'yi reddeder, yalnızca TRY kabul eder. `ocr_engine="xml"`, `document_no` = ETTN (`cbc:UUID`), `order_id` = biçime uyarsa `OrderReference/ID`.
- KDV'siz satırlarda `PayableAmount` ile kalem toplamının farkı ayrı "KDV" kalemi olur; 0,05 TL altı yuvarlama sayılır, satır eklenmez (`ublRoundingToleranceCents`).

### HTML tabloları

- `HTMLTableItems` yalnızca sunucudadır; ortak `HTMLToText`'i değiştirmez. Yalnızca özet satırları elenir, Teslimat ve Poşet kalem kalır.
- Tablo toplamı fiş tutarıyla 0,05 TL içinde uyuşursa genel ayrıştırıcıya tercih edilir (`preferTableItems`).
- Kalem bulunamazsa fiyatsız ürün satırları için net toplam tek kaleme yazılır; kalem fiyatı uydurulmaz.

### Satıcı adı (`ChooseMerchant`, yalnızca webhook yolu)

Etiketli satır (Restoran, Satıcı, Mağaza…) > cümleye benzemeyen ayrıştırıcı sonucu > iletilen mailin özgün göndereni > gönderen adı > gönderen alan adı. Gmail ve Hotmail gibi kişisel sağlayıcılar asla satıcı olmaz. Koda marka adı gömme.

## Kimlikler ve mükerrerlik

- `document_no` yalnızca "ETTN" etiketli UUID ya da `VKN_FaturaNo`'dur. Etiketsiz UUID satıcı kimliği olabilir; kısa fiş, sipariş ve Z numarası **asla** kullanılmaz.
- `order_id` yalnızca etiketli sipariş kodudur ("Sipariş No", "Order ID"…); fatura numarası ya da ETTN olamaz.
- `has_official_invoice`, `document_no`'dan türetilen salt okunur kolondur. PUT ile `document_no` temizlenemez; farklı değer 409 `document_locked` döner. Böylece bayat önbellekten gelen PUT bir ETTN'yi diğeriyle ezemez.
- Yinelenen kayıt: 409 `duplicate_document` / `duplicate_order`; toplu yüklemede o kalem `error` olur.

## Birleştirme kararı (`DecideMerge`)

Ortak vektör `testdata/merge_decision.json`.

- **A, mükerrer:** aynı `document_no`; aynı `order_id` ve aynı tür; resmî kaydı olan siparişin sonradan gelen özeti.
- **B, birleştir:** yalnızca **resmî** gelen belge, **tek** resmî olmayan adaya. Eşleşme `order_id` ile; yoksa aynı işletme, aynı kuruş, ±3 gün ve kalem benzerliği ≥ 0,5.
- **C, asla:** farklı `order_id`, gelen özet ya da iki ve daha çok aday. Fişte saat saklanmadığı için aynı gün iki sipariş belirsizdir.

Karar `POST /expenses` (`status:"merged"`), `/expenses/bulk` ve webhook'ta çalışır.

- Birleştirme yalnızca `document_no`, boş `order_id`, `amount`, boş `ocr_engine` ve hedefte hiç yoksa kalemleri yazar. İşletme, tarih, kategori ve nota dokunmaz.
- Gelen `client_uid` hedefin `merged_client_uids` dizisine eklenir; aynı istek tekrar gelirse aynı hedefi `merged` olarak döner, ikinci güncelleme olmaz.
- Mobil aynı işlevle yerelde karar verir. `_fromDraft` `orderId` taşımak **zorundadır**; eksik alan yerel tekilleştirmeyi sessizce kapatır. `SyncService`, `merged` sonucunu başarı sayar ve üstüne PUT atmaz.
- Eşitleme kapalıyken buluttaki özet salt okunurdur: resmî fatura yerel kaydedilir, eşitleme açılınca **sunucu** birleştirir.

## Yönlendirme adresi

- Adres profile aittir: `expense.inbound_aliases` anahtarı `(user_id, profile_id)`. Onay ve geçmiş tabloları da profile bağlıdır, hepsi profille birlikte silinir (`ON DELETE CASCADE`).
- Uçlar profili `?profile_uid=` (yoksa `?profile_id=`) ile alır; verilmezse en eski profil. Sunucu "aktif profil" bilmez. `PUT /inbound-address` hedef değiştirmez, profilin adresini oluşturur ya da döner.
- `INBOUND_EMAIL_DOMAIN` boşsa özellik kapalıdır ve uç `200 {enabled:false}` döner. Üretimde güçlü `INBOUND_WEBHOOK_SECRET` yalnızca alan adı doluyken zorunludur.
- `rotate` tek işlemde yeni adres üretir, Gmail onaylarını siler, duraklatmayı ve son aktarım durumunu sıfırlar; geçmiş ve fişler kalır.
- `migrateInbound` eski kullanıcı bazlı şemayı yerinde çevirir ve tekrar çalışınca bir şey yapmaz (`TestPGInboundMigrationLegacy`).

## Webhook

`POST /webhooks/inbound-email`, JWT yerine `X-Webhook-Secret` ister (boş sır herkesi reddeder). JSON, multipart ve ham MIME kabul eder; üretimdeki Worker ham MIME gönderir.

- Alıcı önce **zarftan** okunur: otomatik iletmede `To:` kullanıcının kendi adresidir. Sonra `Delivered-To`, `X-Original-To`, `To`, `Cc`. Büyük/küçük harf ve `+etiket` önemsizdir.
- Yalnızca yanlış sır (401), boyut aşımı (413) ve sunucu içi hata (5xx) hata döner. Bilinmeyen adres, okunamayan mail ve mükerrer 200'dür; yoksa sağlayıcı yeniden gönderir.
- Sıra: adres çözülür → duraklatılmışsa `ignored:paused` → `too_large` bildirimi → saatlik sınır (adres başına 60) → Gmail onayı → fiş.
- Adresi geçerli her çıkış `finishInbound` üzerinden gider; `last_status` ve `last_received_at` güncellenir, geçmişe satır yazılır. İstisnalar: Gmail onay maili ve duraklatma son aktarımı ilerletmez.
- Hata biçimi `failed:<kod>`; geçmişteki neden gerçek hatanın ilk 160 karakteridir. 413 ve okunamayan gövdede `?rcpt=` geçerliyse `recordEarlyReject` yine geçmişe yazar.
- `client_uid`, önsözü atılmış gövdenin (UBL'de fatura kimliğinin) özetidir: aynı mailin iki kez iletilmesi yeni fiş açmaz.
- Geçmiş profil başına son 50 satırdır; gövde ve ek saklanmaz.
- **Kilit tuzağı:** mükerrer yolunda açık `tx` mevcut fiş satırını kilitler; geçmişe başka bağlantıdan yazmak (FK) kilitlenir. Önce `tx.Rollback()`.
- **Eşzamanlılık semaforu bilinçli olarak yoktur:** bekleme `ReadTimeout`'u tüketir ve mail sessizce kaybolur.
- Cloudflare Worker asla hata fırlatmaz: yakalanmamış hata maili gönderene ret ile döndürür. base64/JSON yolu büyük mailde 413 riski taşır.

### Gmail onay maili

Tutar ayrıştırmadan **önce** denenir (`DetectGmailConfirmation`) ve hiçbir zaman fiş olmaz. Gönderen `forwarding-noreply@google.com` ise ya da doğrulanmış bir bağlantı varsa onay sayılır. Diğer google.com gönderenlerinde yalnızca **etiketli** kod kabul edilir. Kod isteğe bağlıdır; yalnızca bağlantı da gelebilir.

Geçerli bağlantı yalnızca https + `mail-settings.google.com/mail/…` ya da `mail.google.com/mail/vf-…`'dir (Go `validGmailLink` = Dart `isTrustedConfirmationLink`). Bütün `*.google.com`'a genişletme: `www.google.com/url?q=` açık yönlendirmedir.

### Hata bildirimi

- Aktarım başarısız ya da yok sayılmışsa (mükerrer ve Gmail onayı hariç) kullanıcıya e-posta gider. **Dış göndericiye asla yanıt verilmez.**
- Karar eşzamanlıdır (`inbound_settings.notify_failures`, kullanıcı başına saatte 5), gönderim kuyrukludur (`notify.go`, 64'lük kanal, dolarsa düşer).
- auth ucu bu türe özeldir, genel bir mail rölesi değildir; yalnızca doğrulanmış ve silinmeyen hesaba gönderir.
- Mail konusu saldırgan denetimindedir: `defangLinks` bağlantıları kaldırır, en çok 120 karakter. İç hata metni gönderilmez.

## Mobil sihirbaz (`email_setup_wizard.dart`)

- `AppState.inbound` yalnızca aktif profilin adresini döndürür. `_inboundGen` her değişikliğin başında ve sonunda artar; `loadInbound` eski nesil yanıtı atar.
- `emailImportAvailable` = eşitleme açık ve sunucuda etkin. Henüz eşitlenmemiş profilde istek atılmaz (`inboundNeedsSync`).
- Bağlı sayılma ölçütü yalnızca `InboundAddress.active`'dir. Yoklama 5 sn, bağlanınca 30 sn (`kConnectedPollInterval`); uygulama arka plandayken durur.
- Yok sayılan mailin nedeni `emailLastStatusMessage` ile, geçmiş rozeti `emailHistoryBadge` ile Türkçeye çevrilir. Yeni durum kodu eklersen ikisini ve `openapi.yaml`'ı güncelle.
- `EmailImportCard`; tanıtımın e-posta adımı, sihirbaz ya da kart bir kez görülünce bir daha çıkmaz.
- **Testte sihirbaz açıkken `pumpAndSettle` kullanma:** bekleme göstergesi hiç durmaz.

## Cihazda dosya okuma

`AppState.readDigitalReceipt` uzantıya göre dağıtır (`.pdf/.eml/.html/.htm`). Metin katmanı yerelde ayrıştırılır; eşitleme açık ve çevrimiçiyse yalnızca **metin** `/receipts/parse`'a gider. Taranmış PDF sayfaları `scanAndParseReceipt`'e girer. Android'de paylaşım ve PDF kanalı: [android.md](android.md#paylaşım-ve-pdf).

`runDigitalImport` kendi `DialogRoute`'unu `finally` içinde kaldırır. `ShellPage`, bir akış açıkken bekleyen içe aktarmayı tüketmez; akış kapanınca işler.

## Doğrulanmayanlar

Gerçek bir GİB e-Arşiv PDF'inin sunucuda okunması (`ledongthuc/pdf`, CID/ToUnicode yazı tipleri) ve cihazda `.eml` paylaşımı. Canlı e-posta akışı 2026-11-23'te doğrulandı; güncel durum `ROADMAP.md`'dedir.
