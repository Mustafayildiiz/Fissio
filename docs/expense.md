# Expense servisi

Kod: [`services/expense/`](../services/expense) (Go, gin, doğrudan `database/sql`). Uç noktalar: [openapi.yaml](openapi.yaml). Ayrı konular: [receipt-parsing.md](receipt-parsing.md), [digital-receipts.md](digital-receipts.md), [budgets-recurring.md](budgets-recurring.md), [auth.md](auth.md#iç-api-auth--expense).

## Yerleşim

| Yer | İçerik |
|---|---|
| `package main` | HTTP, veritabanı, profil, fiş, toplu yükleme, görsel, avatar, bütçe, tekrarlayan gider, e-posta webhook'u |
| `internal/receiptparse` | Saf ayrıştırma ve kategorilendirme; veritabanı ve HTTP bilmez |
| `internal/digital` | Saf dijital fiş mantığı (HTML, PDF, MIME, UBL, birleştirme kararı) |
| `internal/scan` | OCR istemcisi, motor seçimi, sayfa birleştirme, sınırlar |

`ledger`/`media` paket ayrımı bilinçli olarak ertelendi (`ROADMAP.md`, Faz 12).

## Veri modeli ve yalıtım

- **Kullanıcı → Profiller → Fişler.** Her sorgu `user_id` ile sınırlanır; başka hesabın ya da profilin kaydı 404 döner.
- `user_id` taşıyan her yeni `expense.*` tablosu `internal.go` içindeki `userOwnedTables` listesine eklenir; unutulursa `TestPGUserOwnedTablesAreAllPurged` kırılır. Sıra önemlidir: `inbound_history`, `expenses`'tan önce gelir.
- `GET /profiles`, hesabın hiç profili yoksa danışma kilidi altında "Kişisel" profilini açar. Fişte `profile_id` verilmezse varsayılan (en eski) profil kullanılır.
- Kullanılmayan eski metin kolonu `profile_id_legacy` adıyla durur; eski satırların `client_uid` değeri `srv-<id>` biçimindedir.
- Kalemler JSONB içinde yalnızca `{name, amount, category_id}` olarak saklanır (`itemsForStorage`). `raw_text` saklanmaz.

### Profil kuralları

- Hesap başına en çok 8 profil (`maxProfilesPerUser`) → 409 `profile_limit`. Sınırı önceden aşmış hesaplara dokunulmaz.
- Ad karşılaştırması `profileNameKey` ile yapılır (`FoldTR` + boşluk sadeleştirme) → 409 `duplicate_profile_name`. Postgres `lower()` kullanma: İ/I için güvenilir değildir.
- Aynı `client_uid` ile tekrar gelen istek, sınır ve ad kontrolünden **önce** 200 döner (çevrimdışı kuyruk tekrarları).
- Avatar profile aittir (`PUT|GET|DELETE /profiles/:id/avatar`, en çok 1 MB, tür içerikten anlaşılır). `avatar_version` yoksa 0'dır, her yüklemede artar ve istemci `?v=` ile önbelleği kırar.

## Fiş yazma

- `POST /expenses`, `client_uid` üzerinden idempotenttir: kayıt varsa 200 ile onu döner.
- `POST /expenses/bulk` (en çok 500 fiş, 10 MB) çevrimdışı kuyruk ve yedekten içe aktarma içindir. Her fiş kendi `SAVEPOINT`'inde yazılır: veritabanının reddettiği tek satır o kalemi `error` yapar, toplu isteği 500'e düşürmez. Kalem sonuçları: `created|skipped|merged|error`.
- `validate()` NUL ve denetim karakterlerini temizler.
- **PUT kısmi alanları korur:** `ocr_engine`, `document_no` ve `order_id` `COALESCE` ile yazılır; göndermeyen istemci değeri silmez.
- `ocr_engine` boş olabilir; biçimi `^[a-z0-9_-]{1,32}$`, küçük harfe çevrilir.
- Çakışma: `PUT` içindeki `base_updated_at` güncel değilse 409 `conflict`. Artımlı yenileme: `GET /expenses?since=` ve silinenler için `GET /expenses/ids`.
- Fiş fotoğrafları `expense.receipt_images` içinde `bytea` olarak durur; sahiplik fişin `user_id`'si ile JOIN yapılarak denetlenir.

## Tarama (`POST /receipts/scan`)

- Tekrarlanan `file` alanları tek uzun fişin sayfalarıdır: en çok 6 sayfa, sayfa başına 5 MB. Sayfalar OCR'dan geçer, `MergePageTexts` ile birleşir ve bir kez ayrıştırılır.
- Sınırlar: 2 sayfa paralel, sayfa başına 30 sn + 1 yeniden deneme, toplam 90 sn; kullanıcı başına 2 eşzamanlı tarama ve dakikada 30 istek (aşılırsa 429).
- Kısmi başarıda yanıt `failed_pages` ve `page_texts` taşır. Hepsi başarısızsa 502 `ocr_unavailable` döner; iç hata ayrıntısı istemciye verilmez.
- OCR `metadata` alanı istemciye iletilir.

## Öğrenilen kategori kuralları

- `POST/PUT /expenses`, fiş ve kalem düzeyinde `suggested_category_id` kabul eder. Kaydedilen `category_id`'den farklıysa `collectRuleUpdates` aynı işlemde `expense.category_rules`'a kullanıcıya özel kural yazar (en çok 2000, en eskisi silinir).
- Anahtarlar `receiptparse.MerchantKey` ve `receiptparse.NormalizeKey` ile üretilir; `loadRules` kuralları `ParseWith`'e verir.

## Çalışma ayarları

- Bağlantı havuzu `DB_MAX_OPEN_CONNS`; CORS `CORS_ALLOWED_ORIGINS` (geliştirmede `*`, üretimde kapalı); ters vekil `TRUSTED_PROXIES`.
- `http.Server` zaman aşımları `main.go` içindedir. Webhook'a bekleten bir sınır (semafor) ekleme, nedeni [digital-receipts.md](digital-receipts.md#webhook) içinde.
