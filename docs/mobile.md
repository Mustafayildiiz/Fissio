# Mobil uygulama

Kod: [`fissio_mobile/lib/`](../fissio_mobile/lib) (Flutter). Durum düz `ChangeNotifier` ile tutulur (`app_state.dart`), ağır bir çatı yoktur. Ayrı konular: [android.md](android.md) (widget, ikon, paylaşım), [budgets-recurring.md](budgets-recurring.md), [digital-receipts.md](digital-receipts.md), [receipt-parsing.md](receipt-parsing.md).

## Ağ ve oturum

- `api.dart` tek HTTP istemcisidir. İstemci OCR'ı doğrudan çağırmaz, expense üzerinden gider. Adres: geliştirmede `API_HOST` (emülatörde `10.0.2.2`), yayında tek origin `--dart-define=API_BASE=https://…`.
- Token'lar `flutter_secure_storage` içindedir; **parola saklanmaz**.
- Access token sessizce yenilenir: tek uçuş, 401'den sonra bir yeniden deneme. Süre dolmadan da yenilenir (`ensureFresh`), çünkü `Image.network` `authHeaders`'ı eşzamanlı okur.
- **Geçici sunucu hatası oturumu düşürmez:** yenileme yalnızca 400/401/403'te oturumu bitirir; ağ hatası, 5xx ve 429 yeniden fırlatılır. Çıkış kararı yalnızca `ApiException.sessionRejected` ile verilir.
- Çıkış ve giriş `_resetMemory()` ile belleği temizler. Hesap silmede bellek, yerel veriden **önce** temizlenir; yoksa geç kalan gönderim veriyi geri yazar.

## Eşitleme ve çevrimdışı çalışma

Anahtar `sync_enabled:<userId>`, varsayılan açık.

- **Açık:** ağ hatasında fiş, profil, fotoğraf ve bütçe `SyncState.pending` olarak cihaz kuyruğuna girer; `SyncService.flush()` idempotent yükler. 4xx doğrulama hataları kuyruğa alınmaz.
- **Kapalı:** sunucuya hiçbir şey yazılmaz (`localOnly`) ve OCR her zaman cihazdadır: fotoğraf da metin de telefondan çıkmaz. Buluttaki fişler salt okunurdur. Açılınca yereller kuyruğa, kapatılınca bekleyenler yerele döner.
- Gönderim sırası: profiller → avatarlar → `/expenses/bulk` ve fotoğraflar → çevrimdışı düzenleme ve silmeler → bütçeler. Reddedilen fiş kuyrukta hata bilgisiyle kalır, diğerleri sürer; reddedilen toplu istek tek tek denenir. Fotoğraf 5 denemeden sonra bırakılır (`maxImageFailures`). Hesap ya da anahtar değişirse gönderim durur.
- Görünen bulut listesi = `LocalSnapshot.cloudExpenses` önbelleği + `pendingEdits` − `pendingDeletes`. Önbellek ve `ImageDiskCache` görselleri çıkışta silinir, gönderilmemiş veri kalır; hesap silinince o da silinir. Yerel fişlerin kimliği negatiftir.
- `refresh()` içindeki ağ hatası `error` değil `offline` durumudur. Bağlantı gelince `offline` elle temizlenmez; `refresh()` sonucu belirler. Rozet: `pages/sync_status_badge.dart`.
- 409 `conflict` alan çevrimdışı düzenleme korunur, kullanıcı Veri Yönetimi'nden çözer.
- Gönderim, kategori önbelleği boşsa önce kategorileri çeker; `category_id` asla boş gitmez.
- Bilinen sınır: eşitleme kapalıyken açılan profilin adı sunucudakiyle aynıysa, eşitleme açılınca sonuç `partial` kalır.

### Kilit tuzakları

- `AppState._exclusive` **Completer kuyruğu kalmalıdır**; Future zinciri `runAsync` ile FakeAsync karışınca testleri kilitler. İçinden tekrar çağrılmaz.
- `flushNow` her durumda `_refreshIfNeeded` ile biter: eşzamanlı ikinci çağrı `nothing` görebilir.
- `SyncService.flush` `_rerun`: ikinci geçişin `nothing` sonucu ilkinin `done` sonucunu ezmemelidir.
- `refresh()` yalnızca **henüz başlamamış** yenilemeye katılır, çalışana katılmaz.
- Gönderim geri çekilmesi 60 sn'den 15 dk'ya üsteldir; yalnızca ilerleme olduysa yeniden indirilir.

## Açılış

- `restoreSession`, yerelde profil ve kategori varsa doğrulamayı **beklemeden** döner; iş `restoreSettled`'dadır. Oturum geçersizse `onSessionExpired` bir kez çalışır.
- `ShellPage.initState` yenilemeyi `Future.microtask` ile başlatır; eşzamanlı `notifyListeners` "setState during build" hatası verir.
- Gün ya da ay değişince dinleyiciler uyandırılır (`_checkDayRollover`); aylık toplamlar eski ayda kalmaz.
- `FileLocalStore` büyük JSON'u (`kIsolateJsonThreshold`, 64 KB) ayrı isolate'te çözer.
- Debug açılışındaki "Skipped N frames" normaldir; ölçüm için `--profile` kullan.

## Tarama ve cihaz içi OCR

- `OcrMode` auto: çevrimiçiyse sunucu, değilse cihaz; sunucu çağrısı ağ hatası verirse cihaza düşer. Cihaz OCR'ında eşitleme açık ve çevrimiçiyse yalnızca metin `/receipts/parse`'a gider.
- Fişe yazılan motor **dönen** sonuçtan gelir (`storedOcrEngineId`, `ondevice` → `mlkit`), istenenden değil.
- Kamera `ScanCameraPort` arkasındadır; `MissingPluginException` dahil her eklenti hatası yedek ekrana düşer (ayarlar, galeri, manuel).
- **Yaşam döngüsü:** izin penceresi de `inactive` üretir; bu yüzden `inactive` yalnızca hazır kamerayı bırakır; `paused/hidden/detached` açılırken de bırakır. `resumed`, izin reddinden sonra yalnızca kullanıcı "Ayarlardan izin ver"e dokunduysa yeniden açar. `_openSeq` geç gelen `open()` sonucunu atar.
- Kamera üst katmanları, odak katmanının **kardeşi** olmalıdır; üstteki `GestureDetector` erişilebilirlik düğümlerini tek düğümde birleştirir.
- Fotoğraflar kaydedilene kadar bellektedir (`ReceiptDraft.pendingImages`).

## Profil ve tema

- Profiller sunucudadır (`Profile.id` = `client_uid`), en çok 8 (`kMaxProfiles`). Ad ve sayı kuralları yerelde de denetlenir; `profileNameKey` Go ile ikizdir.
- Profil başına tema `pref_profile_themes` içinde tek JSON'dur; geçiş eşzamanlıdır. `accent`, `themeMode`, `logoOverride` ve `widgetTheme` her zaman etkin değeri verir; ortak değerler `_shared` içindedir.
- **Başlatıcı ikonu her zaman ortak temayı izler, profili değil** (kullanıcı kararı). Uygulama içi logo profili izler.
- Renkler yalnızca `FissioColors` (`context.c`) ve `kBrandPalette` üzerinden; varsayılan vurgu `#EC3013`. Yazı tipi Archivo, ikonlar Lucide.

## Arayüz kuralları

- Mesajlar `showMessage` / `showError` ile gösterilir (`toast.dart`, ekranın üstünde). **`SnackBar` kullanma.**
- Tarih seçici sınırları `pickableToday()`, `kPickerFirstDate` ve `clampPickerDate()` ile verilir; "şimdi + 1 gün" yarını seçtirir.
- Ana sayfa kartları `HomeCard` + `ThemeController.homeCardOrder` ile sıralanır; toplam bloğu ve `EmailImportCard` bu listede değildir.
- Tanıtım yalnızca **kayıttan** sonra kendiliğinden açılır. Ayarlar'daki rehber satırı her zaman görünür. Rehber `Navigator.pop()` ile kapanır; `maybePop` kendi `PopScope`'una takılır.
- E-posta adımının olup olmayacağı rehber açılmadan kararlaştırılır (`includeEmailStep`); adım sayısı akış ortasında değişmez.

## Yasal metinler

- `InfoTexts.privacy` ve `InfoTexts.terms` (`pages/info_page.dart`) koddaki davranışı anlatır: saklanan alanlar, geçmiş ve yedek sınırları, IP kaydı, üçüncü taraflar. Testleri `support_page_test.dart`.
- Veri sorumlusu yalnızca "Fissio" ve `supportEmail` olarak yazılır, unvan ve adres yoktur (kullanıcı kararı). Destek adresinin tek kaynağı `app_info.dart`'tır.
- Kayıtta iki ayrı onay vardır; metin sona kaydırılmadan kabul edilemez. Gizlilik kutusu bilinçli olarak "okudum" der: KVKK aydınlatması rıza değildir.

## Veri aktarımı

`data/data_transfer.dart`: JSON (`fissio-backup` v1) ve CSV (`;` + BOM). İçe aktarma ayırıcıyı kendisi bulur, `client_uid` **ya da** içerik parmak iziyle tekilleştirir. Toplu yükleme gövdesi `bulkBody` içindedir.

## Test tuzakları

- Testler `AppState` ve `ApiClient`'ı sahtelerle kurar (`test/support/`). `FakeBackend.hold["METHOD /path"]` yanıtı geciktirir (yarış testleri).
- Gerçek asenkron G/Ç gereken kurulum `tester.runAsync` içinde yapılır.
- `test/flutter_test_config.dart` her testte kamerayı `FakeScanCameraPort` ile değiştirir; gerçek eklenti FakeAsync'te hiç yanıt vermez ve `pumpAndSettle` zaman aşımına uğrar.
- Global `themeController`'ın güvenli depolaması da testte yanıt vermez: `unawaited(themeController.setX())`.
- Destek SSS tembel listedir; testte uzun bir ekran boyu ver.
- **`pdfrx`/`pdfium_dart` ekleme:** native-assets kancası C derleyicisi olmayan makinede `flutter test`'i kırar.

## iOS

Kapsam dışıdır (`ROADMAP.md`). Depodaki iOS kaynağı (uygulama, `ios/FissioWidget/`) derlenip doğrulanmadı; Share Extension yoktur. Podfile üretilirse `permission_handler` için `PERMISSION_CAMERA=1` makrosu, widget bağlantısı için `?homeWidget` sorgusu gerekir.
