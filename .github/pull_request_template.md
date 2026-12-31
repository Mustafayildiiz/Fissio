<!-- İlgili issue varsa: Closes #<no> -->

## Yapılanlar
- 

## Test sonuçları
<!-- Yalnızca çalıştırdıklarını yaz; çalıştırmadıklarını da belirt. -->
- Go (`services/auth`, `services/expense`): `go vet ./...`, `go test ./...`
- OCR (`services/ocr`): `python -m pytest tests -q`
- Mobil (`fissio_mobile`): `flutter analyze`, `flutter test`

## Ekran görüntüsü (arayüz değiştiyse)

## Belge çelişkileri
Yok.

## Kontrol listesi
- [ ] Kabul ölçütlerinin hepsi sağlanıyor.
- [ ] Yeni ve değişen davranışın testi var; ilgili testler yeşil.
- [ ] Birden çok dilde yazılmış mantık değiştiyse tüm kopyalar ve `testdata/` güncel.
- [ ] API değiştiyse `docs/openapi.yaml` güncel.
- [ ] Arayüzde boş, yükleniyor ve hata durumları var.
- [ ] Sır, imza anahtarı, fiş fotoğrafı ya da maskelenmemiş kişisel veri yok.
