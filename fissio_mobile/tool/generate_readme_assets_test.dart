// README görsellerini üretir: `docs/img/logo.png` ve `docs/img/kapak.png` (kapak, GitHub "Social preview" için de
// uygundur: 1280×640). Logo `lib/logo.dart` ile aynı kaynaktan çizilir; kapak `docs/img/` altındaki ekran
// görüntülerini kullanır. Çalıştırma (fissio_mobile/ içinde):  flutter test tool/generate_readme_assets_test.dart
// `test/` altında olmadığı için normal `flutter test` çalıştırmasına girmez.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fissio_mobile/logo.dart';
import 'package:fissio_mobile/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _out = '../docs/img';
const _bg = Color(0xFF121110);
final _red = kBrandPalette.firstWhere((p) => p.key == 'red').color;

Future<void> _save(String name, Size size, void Function(Canvas) draw) async {
  final rec = ui.PictureRecorder();
  draw(Canvas(rec));
  final img = await rec.endRecording().toImage(size.width.round(), size.height.round());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  File('$_out/$name').writeAsBytesSync(data!.buffer.asUint8List());
}

Future<ui.Image> _shot(String name) async {
  final codec = await ui.instantiateImageCodec(File('$_out/$name').readAsBytesSync());
  return (await codec.getNextFrame()).image;
}

void _text(Canvas canvas, String text, Offset at, double size, FontWeight weight, Color color, double maxWidth) {
  TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(fontFamily: 'Archivo', fontSize: size, fontWeight: weight, color: color, height: 1.3),
    ),
    textDirection: TextDirection.ltr,
  )
    ..layout(maxWidth: maxWidth)
    ..paint(canvas, at);
}

void _logo(Canvas canvas, Offset at, double size) {
  canvas.save();
  canvas.translate(at.dx, at.dy);
  FissioLogoPainter(color: _red).paint(canvas, Size.square(size));
  canvas.restore();
}

/// Durum çubuğu kırpılır: köşe yuvarlaması saati keserdi.
const _statusBar = 52.0;

void _phone(Canvas canvas, ui.Image img, Offset at, double width) {
  final rect = at & Size(width, width * (img.height - _statusBar) / img.width);
  final r = RRect.fromRectAndRadius(rect, const Radius.circular(22));
  canvas.drawRRect(r.inflate(6), Paint()..color = const Color(0xFF3A3836));
  canvas.save();
  canvas.clipRRect(r);
  canvas.drawImageRect(
    img,
    Rect.fromLTRB(0, _statusBar, img.width.toDouble(), img.height.toDouble()),
    rect,
    Paint()..filterQuality = FilterQuality.high,
  );
  canvas.restore();
}

void main() {
  testWidgets('README görselleri üretilir', (tester) async {
    await tester.runAsync(() async {
      final fonts = FontLoader('Archivo');
      for (final f in ['Regular', 'SemiBold', 'ExtraBold']) {
        fonts.addFont(
          Future.value(ByteData.sublistView(File('assets/fonts/Archivo-$f.ttf').readAsBytesSync())),
        );
      }
      await fonts.load();

      await _save('logo.png', const Size(512, 512), (c) => _logo(c, Offset.zero, 512));

      final shots = [for (final n in ['fis-detayi', 'ozet', 'ozet-koyu']) await _shot('$n.png')];
      await _save('kapak.png', const Size(1280, 640), (c) {
        c.drawRect(const Rect.fromLTWH(0, 0, 1280, 640), Paint()..color = _bg);
        _logo(c, const Offset(72, 128), 112);
        _text(c, 'Fissio', const Offset(68, 258), 88, FontWeight.w800, Colors.white, 460);
        _text(
          c,
          'Fişi çek, gerisini Fissio okusun.',
          const Offset(72, 388),
          27,
          FontWeight.w600,
          Colors.white,
          460,
        );
        _text(
          c,
          'Fişten ve e-faturadan harcama takibi.\nÇevrimdışı da çalışır.',
          const Offset(72, 434),
          22,
          FontWeight.w400,
          const Color(0xFFB5B1AE),
          460,
        );
        _phone(c, shots[0], const Offset(572, 120), 206);
        _phone(c, shots[1], const Offset(800, 64), 206);
        _phone(c, shots[2], const Offset(1028, 120), 206);
      });
    });
  });
}
