# OCR

Kod: [`services/ocr/`](../services/ocr) (Python 3.11, FastAPI, PaddleOCR PP-OCRv4 mobile). Metnin ayrıştırılması: [receipt-parsing.md](receipt-parsing.md). Cihaz OCR'ı: [mobile.md](mobile.md#tarama-ve-cihaz-içi-ocr). Açık OCR işleri `ROADMAP.md` Faz 4-5 ve 5b'dedir.

## Motor soyutlaması

- Aynı Strategy + Factory deseni üç katmandadır: OCR servisi (`services/ocr/ocr/`), expense (`internal/scan/ocr_engine.go`), mobil (`lib/ocr/ocr_engine.dart`). Yeni motor üçüne de eklenir; Go fabrikası Python'daki bütün takma adları kabul eder.
- Ortak yanıt: `raw_text`, `blocks`, `confidence`, `engine`, `model_version`, `elapsed_ms`.
- Seçim: `?engine=`, `X-OCR-Engine` ya da `OCR_ENGINE`.
- `custom` yer tutucudur. Mobilde `kHiddenOcrEngines` gizler, kayıtlı tercih `effectiveOcrEngine` ile `paddleocr` sayılır; expense `engineRedirects` ile `paddleocr`'a yönlendirir.

## Güvenlik ve sınırlar

- **Serviste kimlik doğrulama yoktur, portu asla dışarı açma.** Expense `http://ocr:8080` üzerinden ulaşır. Yerel hata ayıklama için `docker-compose.override.yml` içine `ports: ["127.0.0.1:8083:8080"]` ekle. CORS yalnızca `OCR_CORS_ORIGINS` verilirse açılır.
- Görsel sınırı 15 MB ve `OCR_MAX_IMAGE_PIXELS` (25 MP); eşzamanlı çıkarım `OCR_MAX_CONCURRENT`.
- FastAPI gövdeyi `limit_request_size` çalışmadan **önce** okur; bu kontrol belleği korumaz.

## Geçici dosya

- `/ocr/extract` (base64 JSON) bellekte kalır. `/ocr/extract/upload` (multipart, expense bunu kullanır) 1 MB üstünü geçici dosyaya taşırır; iki compose dosyası da `/tmp`'yi 256 MB `tmpfs` yapar (`mem_limit`'e dahildir). Dosya okunur okunmaz, çıkarımdan önce kapatılır.
- Dolu `/tmp` FastAPI'nin varsayılan 400'ü yerine 503 döner; expense yeniden dener.
- `tempfile.gettempdir()` açılışta sabitlenir; yoksa `/tmp` doluyken Python diskteki `/var/tmp`'ye düşer.

## Eşzamanlılık

**Paddle tahmincisi iş parçacığı güvenli değildir:** eşzamanlı `.ocr()` bütün süreci SIGSEGV ile düşürür. Çıkarım `_infer_lock` ile sıralanır; paralellik `OCR_WORKERS` (varsayılan 2 süreç) ile sağlanır, bellek buna göre ayrılmıştır (`mem_limit: 4g`).

## İmaj

`app` kullanıcısıyla (root değil) çalışır, modeller `/home/app/.paddleocr` volume'undadır, bağımlılıklar `constraints.txt` ile sabittir. Kod imaja `COPY` ile girer: değişiklik ancak imaj yeniden derlenince çalışan servise yansır.

## Son işlem ve satır kurma

- `det_db_score_mode=slow` bilinçlidir: `fast` sık ve kıvrık satırları tümüyle düşürür.
- Sıra: harf düzeltme → `dedupe_blocks` (üst üste binen aynı metin kutuları ve tam satır kutusunun içindeki parçalar) → `_reconstruct_receipt_lines`.
- Satır kurma eğim düzeltmelidir: `receipt_rows` birkaç başlangıç eğimi dener ve **en az satır** vereni tutar; aynı sütundaki iki kutu asla aynı satıra girmez. Eğim önce kutu kenarından, sonra satır çiftlerinden (en sol ad ↔ en sağ tutar, `refine_slope_fn`) kestirilir: kıvrık kâğıtta kutu eğimi gerçeği hafife alır.
- Dart ikizi: `reconstructRows` / `refineSlopeFn`; ortak vektör `testdata/rows.json`.

## Kalite ölçümü

- Betik: `services/ocr/eval/evaluate.py` (kullanım dosyanın başında). Etiketli fotoğraflar `services/ocr/eval/receipts/` altında ve git dışındadır.
- Üretimle aynı hat ölçülür: dedupe açık, `--preprocess warp`, `OCR_VERSION=PP-OCRv4` ve model volume'u bağlı. Ortam verilmezse farklı model iner ve sayılar değişir.
- Son ölçüm (2027-01, 9 fiş): toplam 8/9, kritik 15/19, kalem 177/202. `trendyolgo` için `total` ölçütü `--` görünür: tutar etiketin üst satırındadır, ölçüt yalnızca aynı satıra bakar; ayrıştırıcı doğru okur.
- Büyütme, algılama sınırı ve CLAHE denemeleri iyileştirmedi.
- **`blocks_*.json` dökümlerini (`eval/dump_blocks.py`) asla commit'leme, `git add -f` ile de:** gerçek fişlerdeki kişisel veriyi maskesiz içerir; biri 2026-12-04'te git geçmişinden silinmek zorunda kaldı.

## Testler

Testler paddleocr istemez ama numpy ve opencv ister; imaj içinde çalıştırma komutu `AGENTS.md`'dedir. `/testdata` ya da `/docs` bağlanmazsa ilgili testler sessizce atlanır.
