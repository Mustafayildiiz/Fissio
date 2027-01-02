<img src="../docs/img/logo.png" alt="Fissio logosu" width="72">

# fissio_mobile

Fissio'nun Flutter mobil uygulaması (Android/iOS). Proje özeti, backend kurulumu ve mimari için kök dizindeki [README.md](../README.md), mobil uygulamanın kuralları için [docs/mobile.md](../docs/mobile.md) dosyasına bakın.

```bash
flutter pub get
flutter run                                   # Android emülatörü: backend http://10.0.2.2:8081 / :8082
flutter run --dart-define=API_HOST=192.168.x.x   # gerçek cihaz
flutter build apk --release --dart-define=API_BASE=https://api.ornek.com   # yayın: tek origin, yalnızca HTTPS
flutter analyze && flutter test               # testler ../testdata altın vektörlerini okur
```

- Düz HTTP yalnızca debug/profile derlemelerinde açıktır (`android/app/src/{debug,profile}/AndroidManifest.xml`).
- Yayın imzası: `android/key.properties` (örnek: `android/key.properties.example`); yoksa release debug anahtarıyla imzalanır.
- README görselleri (`docs/img/logo.png`, `kapak.png`): `flutter test tool/generate_readme_assets_test.dart`; başlatıcı ikonları: `flutter test tool/generate_icons_test.dart`.
- Lisans: tüm hakları saklı, bkz. [LICENSE](../LICENSE) ve [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).
- `dart format` kullanmayın: kod ~100 sütunla yazılmıştır ve formatter yapılandırması yoktur.
