# Fiş ayrıştırma ve kategorilendirme

Otorite: Go [`services/expense/internal/receiptparse/`](../services/expense/internal/receiptparse). Cihaz kopyası: Dart [`fissio_mobile/lib/receipt_parser/`](../fissio_mobile/lib/receipt_parser). Kural değişince ikisi ve ortak vektörler birlikte güncellenir, bkz. [testdata/README.md](../testdata/README.md). Bu paketin testleri vektörleri `../../../../testdata` yolundan okur.

## Hat

`Parse` = seçeneksiz `ParseWith`. Sıra: `splitLines` (`fixTurkishGlyphs` dahil) → tutar, tarih, işletme → `extractSummary` → `extractItemsWithBare` → `resolveTotal` → `recoverBareAmounts` → `reconcile` → `applyCategories`.

Dart'ta **olmayanlar:** kategorilendirici (cihazda kategori `Diğer` + inceleme bayrağıdır; cihaz kullanıcının eklediği marka anahtarlarını göremez).

## Satır ve tutar kuralları

- Özet satırları (TOPLAM, ARA TOPLAM, KDV, İNDİRİM, NAKİT, KART, PARA ÜSTÜ…) `summary.go` içinde ayrılır, asla kalem olmaz. Kısa etiketler yalnızca tam kelimeyle eşleşir; yoksa "kart" KARTON SÜT'ü düşürür.
- Miktar satırında (`qtyPrefixRe`) net tutar **en sağdaki** tutardır: OCR satırları x'e göre sıralıdır.
- `reconcile` kalemi yalnızca yineleme kanıtı varsa siler (bitişik aynı kalem). Diğer uyuşmazlıklarda `needs_review` işaretler; kalem uydurmaz.
- Kesin toplam etiketleri (`labeledGrandTotal`: Ödenecek Tutar, Vergiler Dahil, Genel Toplam) kalem toplamıyla ezilmez.
- KDV'siz e-fatura kalemleri (`vatExcludedItems`, etiket şart) uyuşmazlık sayılmaz. Mobil `_withVatLine` farkı ayrı "KDV" kalemi olarak ekler; yoksa kaydedilen tutar KDV kadar eksik kalır.
- `discount_total`: kalem tutarları ≥ 0 olmak zorunda olduğundan mobil `kalemler − discount_total` kaydeder.
- İptal satırları (`cancel.go`, `** İPTAL **`) iptal edilen kalemi düşürür; indirim sayılmaz.
- Ondalıksız tutar yalnızca para birimiyle ve satır **sonunda** kabul edilir (`intCurrencyRe`: `355TRY`, `1.250 TL`). Negatif tutarlı satır indirimdir; adında "indirim" gerekmez.
- Toplam tutarı etiketin üstündeki satırda ya da KDV ile yer değiştirmiş olabilir; ikisi de ele alınır.

## İşletme

- Ürün satırı (`itemRowRe`) işletme olamaz ve başlık orada biter. Başlığı kırpık fişte işletme uydurulmaz.
- Marka listesi Go sözlüğü ile `brands.dart` içinde aynıdır ve `testdata/merchant_brands.json` ile denetlenir; ikisini birlikte güncelle. Marka adını satır sonunda bölme.

## Sayfa birleştirme (`MergePageTexts`)

Sayfa dikişi yalnızca en az 2 ardışık satır eşleşirse atılır. Tutarlar birebir aynı olmalıdır; metinde Levenshtein, Jaro-Winkler ya da soldan kırpılmış son ek eşleşmesi yeter. Dart ikizi: `receipt_parser/merge.dart`.

## Türkçe harfler (`fixTurkishGlyphs`)

PaddleOCR `lang=tr` için `latin_dict.txt` kullanan bir modele gider; bu sözlükte ş/Ş/ğ/Ğ/İ yoktur ama `$` vardır, bu yüzden Ş `$` okunur (`Fİ$`, `KA$AR`). Ayarla düzelmez; düzeltme son işlemdir ve üç dilde aynı tutulur (Python `fix_turkish_glyphs`, `dedupe_blocks`'tan önce). **Rakamdan hemen önceki `$` fiyat sütunu işaretidir, kalmalıdır.** Yüklenen tanıma modeli ve eksik harfler OCR `metadata` içinde (`rec_*`) görünür.

## Kategorilendirme

- 11 sabit kategori vardır. Motor her şeyi `categoryKeyOf(name)` üzerinden `catKey` ile yürütür; `migrateTaxonomy` öncesi eski adlar da çalışır.
- **İşletme:** kullanıcı kuralı (0,98) > başlıkta marka (0,9) > yalnızca gövdede marka (0,6). Markalar kod sözlüğünden ve `categories.keywords` kolonundan gelir (`enrichCats`).
- **Kalem** (`classifyItem`): kullanıcı kuralı > sözlük (tam 0,9 / ek toleranslı önek 0,8 / kısaltma 0,7 / bulanık 0,65) > güvenilir işletmenin kategorisi (0,6) > `Diğer` + `category_review`. Eşitliği güvenilir işletme bozar (ÇAY kafede ve markette farklıdır).
- **Fiş:** güvenilir işletme (≥ 0,85) karma fişte bile kazanır, kalemler kendi kategorisini korur. Değilse tutar × güven ağırlıklı oylama (üst sınır 0,85). `CATEGORY_MIN_CONFIDENCE` (0,5) altı `Diğer` + `category_needs_review` olur; bu bayrak toplam uyuşmazlığındaki `needs_review`'dan ayrıdır.

## Testler

`realreceipts_test.go` gerçek PaddleOCR çıktılarını tutar; iddiaları (ör. BIM Koltuk = 17 kalem) bilinçli ayrıştırıcı davranışını kilitler, geçirmek için gevşetme.

## Para ve harf katlama

Dart'ta para `lib/money.dart` `parseMoney` ile çözülür. Arama, CSV başlığı, kategori ve profil adlarında `toLowerCase` yerine `foldTR` kullanılır (Go `FoldTR`, Python `_fold`).
