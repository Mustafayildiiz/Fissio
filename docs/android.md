# Android: widget, ikon, paylaşım

Kotlin kodu: `fissio_mobile/android/app/src/main/kotlin/com/example/fissio_mobile/`. Genel mobil kurallar: [mobile.md](mobile.md).

## Derleme

- `applicationId` `app.fissio.mobile`'dır; Kotlin `namespace` bilinçli olarak farklıdır. `compileSdk` en az 37 ve core library desugaring gerekir (`flutter_local_notifications`).
- Düz HTTP yalnızca debug ve profile manifestlerinde açıktır; release yalnızca HTTPS'e bağlanır.
- `allowBackup=false`: finansal veri Google yedeğine girmez.
- Yayın imzası `android/key.properties` ile yapılır (git dışı; örnek `key.properties.example`).

## Başlatıcı ikonu

- `MainActivity` kırmızı ikondur; diğer 6 renk kapalı `activity-alias`'lardır, `MainActivity.kt` açıp kapatır.
- Değişim **yalnızca release/profile** derlemede çalışır: kırmızı dışı ikon `MainActivity`'yi kapatır ve `flutter run`'ı bozar. Gerçek cihazda değişmediği bildirildi (açık sorun).
- **Bütün intent filtreleri ve meta-data 7 girişte de aynı olmalıdır** (MainActivity + 6 alias); başka ikon seçiliyken yalnızca o alias etkindir. `test/android_manifest_test.dart` doğrular.
- İkonları yeniden üretme: `flutter test tool/generate_icons_test.dart`.

## Derin bağlantılar

- `fissio://scan` ve `fissio://import-digital`, `DeepLinkController` ile tüketilir; oturum ve profil hazır olana kadar bekler. Tarama isteğinde `SplashPage` beklemez ve ilk profili seçer.
- `flutter_deeplinking_enabled=false` kalmalıdır; yoksa Flutter bağlantıyı ikinci bir `SplashPage`'e çevirir.
- `MainActivity.onNewIntent` `setIntent` çağırır; bağlantı `singleTop` yeniden açılışta kaybolmasın.

## Widget'lar

Dört widget vardır: `FissioWidgetProvider` (toplam + iki düğme), `FissioScanWidgetProvider`, `FissioDigitalWidgetProvider`, `FissioCombinedWidgetProvider`. Dart tarafı: `lib/services/widget_sync.dart`.

- RemoteViews yalnızca izinli sınıfları açar: layout'ta `<Space>` ve `<View>` kullanma, `FrameLayout` kullan.
- **Yeniden uygulama tuzağı:** host aynı layout'u yeniden şişirmez, eylemleri mevcut görünüme uygular. `WidgetTheming.kt` her temada her özelliği açıkça yazmalı ya da temizlemelidir; yoksa önceki temanın rengi kalır.
- API 31+ gece/gündüz renk çiftini host seçer, uygulama kapalıyken de doğru görünür. Altında `uiMode` ve kare zemin kullanılır.
- Renkler depoya **metin** olarak yazılır (`#AARRGGBB`); Dart int'i 32 bit'e sığmaz.
- Veri: aktif profilin takvim ayı toplamı; yalnızca değişince gönderilir. `fissio_month_key` eskiyse "Yeni ay" ipucu çıkar, geçen ayın toplamı gösterilmez. Uygulama hiç veri yazmadıysa "0,00 ₺".
- Çıkışta widget verisi ve bildirimler temizlenir.

## Paylaşım ve PDF

- PDF, `message/rfc822` ve `text/html` için `SEND`/`VIEW` kabul edilir. `MainActivity.kt` dosyayı MIME türüne göre adlandırıp önbelleğe kopyalar (`fissio/share_intent` kanalı).
- `PdfChannel.kt` (`fissio/pdf`): PdfBox ile metin, `PdfRenderer` ile sayfa görseli.

## Cihazda doğrulanmayanlar

Yayın kontrol listesi `ROADMAP.md`'dedir. Dikkat edilecekler: dosya yöneticileri `.eml`'i çoğu kez `application/octet-stream` olarak gönderir; `singleTop` + boş `taskAffinity` ile uygulama açıkken gelen paylaşım ikinci bir `MainActivity` açabilir.
