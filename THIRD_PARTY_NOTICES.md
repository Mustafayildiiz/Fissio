# Üçüncü taraf bileşenler

Fissio'nun kendi kodu [LICENSE](LICENSE) dosyasındaki koşullara tabidir. Aşağıdaki bileşenler kendi lisanslarıyla kullanılır. Liste **doğrudan** bağımlılıkları kapsar ve lisanslar paketlerin kendi lisans dosyalarından / üst verilerinden alınmıştır (Aralık 2026). Dolaylı bağımlılıkların tam listesi ve sürümleri `go.sum`, `pubspec.lock` ve `services/ocr/constraints.txt` dosyalarındadır.

## Depoda dağıtılan varlık

| Bileşen | Lisans | Telif |
|---|---|---|
| Archivo yazı tipi (`fissio_mobile/assets/fonts/`) | [SIL Open Font License 1.1](fissio_mobile/assets/fonts/OFL.txt) | Copyright 2020 The Archivo Project Authors |

## Go servisleri (`services/auth`, `services/expense`)

| Paket | Lisans |
|---|---|
| github.com/gin-gonic/gin | MIT |
| github.com/golang-jwt/jwt/v5 | MIT |
| github.com/lib/pq | MIT |
| github.com/ledongthuc/pdf | BSD-3-Clause |
| golang.org/x/crypto, x/net, x/text | BSD-3-Clause |

## OCR servisi (`services/ocr`)

| Paket | Lisans |
|---|---|
| paddlepaddle, paddleocr (ve PP-OCR modelleri) | Apache-2.0 |
| opencv-python-headless | Apache-2.0 |
| numpy | BSD-3-Clause |
| Pillow | MIT-CMU |
| fastapi, pydantic | MIT |
| uvicorn, httpx | BSD-3-Clause |
| python-multipart | Apache-2.0 |
| pytest | MIT |

## Mobil uygulama (`fissio_mobile`)

| Paket | Lisans |
|---|---|
| Flutter SDK; camera, http, crypto, path_provider, url_launcher, flutter_lints | BSD-3-Clause |
| image_picker | BSD-3-Clause ve Apache-2.0 |
| connectivity_plus, device_info_plus, package_info_plus, share_plus | BSD-3-Clause |
| flutter_secure_storage, flutter_local_notifications, home_widget | BSD-3-Clause |
| timezone | BSD-2-Clause |
| cupertino_icons, file_picker, permission_handler, html, lucide_icons_flutter | MIT |
| google_mlkit_text_recognition (eklenti) | MIT |
| Google ML Kit Text Recognition (SDK) | [ML Kit Terms of Service](https://developers.google.com/ml-kit/terms) |
| com.tom-roush:pdfbox-android | Apache-2.0 |

## Altyapı (imaj olarak kullanılır, depoda dağıtılmaz)

PostgreSQL, Caddy, cloudflared ve resmî Go / Python Docker imajları kendi lisanslarıyla kullanılır.
