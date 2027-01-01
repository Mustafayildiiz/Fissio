import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

import '../api.dart';
import '../receipt_parser/normalize.dart' show fixTurkishGlyphs;
import '../receipt_parser/merge.dart';
import '../receipt_parser/parser.dart';
import 'ocr_engine.dart';

/// Tanıyıcının döndürdüğü tek bir metin satırı ve görüntüdeki konumu.
class RecognizedLine {
  const RecognizedLine(this.text, this.rect, {this.corners});
  final String text;
  final Rect rect;

  /// Döndürülmüş köşe noktaları (sol-üst, sağ-üst, sağ-alt, sol-alt); yoksa satır eğimi tahmin edilemez.
  final List<Offset>? corners;
}

/// Cihaz içi metin tanıma sınırı: gerçek uygulamada ML Kit, testlerde sahte.
abstract class TextRecognizerPort {
  Future<List<RecognizedLine>> recognize(Uint8List page);
}

/// Google ML Kit (Latin) ile cihaz içinde tanır; ağ gerekmez ve görsel cihazdan çıkmaz.
class MlKitTextRecognizerPort implements TextRecognizerPort {
  @override
  Future<List<RecognizedLine>> recognize(Uint8List page) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}${Platform.pathSeparator}fissio_ocr_${DateTime.now().microsecondsSinceEpoch}.jpg');
    await file.writeAsBytes(page, flush: true);
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final result = await recognizer.processImage(InputImage.fromFilePath(file.path));
      return [
        for (final b in result.blocks)
          for (final l in b.lines)
            RecognizedLine(
              l.text,
              l.boundingBox,
              corners: l.cornerPoints.length >= 4
                  ? [for (final p in l.cornerPoints) Offset(p.x.toDouble(), p.y.toDouble())]
                  : null,
            ),
      ];
    } finally {
      await recognizer.close();
      try {
        await file.delete();
      } catch (_) {}
    }
  }
}

/// Dikey konuma göre değişen satır eğimi s(y) (Python `postprocess.local_slope_fn`'in aynısı; ortak vektörler
/// `testdata/rows.json`). Kağıt eğik/kıvrıksa eğim sayfa boyunca değişir: her konum için en yakın [neighbors] uzun
/// satırın (genişlik >= 2 x yükseklik) üst kenar eğiminin ortancası kullanılır. Yeterli örnek yoksa 0.
double Function(double) localSlopeFn(List<RecognizedLine> lines, {double maxSlope = 0.3, int neighbors = 7}) {
  final samples = <({double y, double slope})>[];
  for (final l in lines) {
    final c = l.corners;
    if (c == null || c.length < 4) continue;
    final x0 = c[0].dx, y0 = c[0].dy, x1 = c[1].dx, y1 = c[1].dy;
    final ys = c.map((p) => p.dy);
    final minY = ys.reduce((a, b) => a < b ? a : b), maxY = ys.reduce((a, b) => a > b ? a : b);
    final height = (maxY - minY) < 1.0 ? 1.0 : (maxY - minY);
    if ((x1 - x0).abs() < 2 * height) continue;
    samples.add((y: (minY + maxY) / 2.0, slope: (y1 - y0) / (x1 - x0)));
  }
  if (samples.length < 3) return (_) => 0.0;
  samples.sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.slope.compareTo(b.slope));

  return (double y) {
    // Python sorted() kararlıdır; Dart sort() değil: eşit uzaklıkta özgün sıra korunur.
    final order = List<int>.generate(samples.length, (i) => i)
      ..sort((i, j) {
        final c = (samples[i].y - y).abs().compareTo((samples[j].y - y).abs());
        return c != 0 ? c : i.compareTo(j);
      });
    final near = [for (final i in order.take(neighbors)) samples[i].slope]..sort();
    final n = near.length;
    final median = n.isOdd ? near[n ~/ 2] : (near[n ~/ 2 - 1] + near[n ~/ 2]) / 2.0;
    return median < -maxSlope ? -maxSlope : (median > maxSlope ? maxSlope : median);
  };
}

/// Satır grubu girdisi (Python `postprocess.RowEntry`): satır, eğim düzeltmeli y, x_min, yükseklik, x merkezi,
/// ham y merkezi ve kararlı sıralama için özgün sıra.
typedef _RowEntry = ({RecognizedLine line, double y, double x, double right, double h, double xc, double yRaw, int i});

/// Python `postprocess._text_height`: 4 köşeli kutuda sol ve sağ kenar yüksekliklerinin ortalaması (eğik ve uzun
/// kutunun dış çerçevesi yazının iki katı olabilir, satır toleransı satır aralığını aşar); köşe yoksa çerçeve.
double _textHeight(RecognizedLine l) {
  final c = l.corners;
  final double h;
  if (c != null && c.length == 4) {
    h = ((c[3].dy - c[0].dy) + (c[2].dy - c[1].dy)) / 2.0;
  } else if (c != null && c.length > 4) {
    final ys = [for (final p in c) p.dy]..sort();
    h = ys.last - ys.first;
  } else {
    h = l.rect.height;
  }
  return h < 1.0 ? 1.0 : h;
}

/// Python `postprocess._same_column`: yatayda dar olanın yarısından çok örtüşen, düşeyde ayrı iki kutu alt alta iki
/// satırdır; birleşemez.
bool _sameColumn(_RowEntry a, _RowEntry b) {
  if ((a.yRaw - b.yRaw).abs() <= 0.3 * math.min(a.h, b.h)) return false;
  final overlap = math.min(a.right, b.right) - math.max(a.x, b.x);
  return overlap > 0.5 * math.min(a.right - a.x, b.right - b.x);
}

/// Python `postprocess.group_receipt_rows`'un aynısı: y_adj = y - s(y)·x ile eğim düzeltilir, (y_adj, x_min)
/// sırasına dizilir ve satırın ortalama y'sine yeterince yakın (eşik = max(8, 0.55 x ort. yükseklik)) parçalar
/// son üç satırdan en yakınına eklenir; aynı sütundaki iki kutu aynı satıra giremez.
List<List<_RowEntry>> _groupRows(List<RecognizedLine> items, double Function(double) slopeAt) {
  final entries = <_RowEntry>[];
  for (var i = 0; i < items.length; i++) {
    final l = items[i];
    final c = l.corners;
    final double minX, maxX, minY, maxY;
    if (c != null && c.length >= 4) {
      minX = c.map((p) => p.dx).reduce((a, b) => a < b ? a : b);
      maxX = c.map((p) => p.dx).reduce((a, b) => a > b ? a : b);
      minY = c.map((p) => p.dy).reduce((a, b) => a < b ? a : b);
      maxY = c.map((p) => p.dy).reduce((a, b) => a > b ? a : b);
    } else {
      minX = l.rect.left;
      maxX = l.rect.right;
      minY = l.rect.top;
      maxY = l.rect.bottom;
    }
    final yRaw = (minY + maxY) / 2.0;
    final xc = (minX + maxX) / 2.0;
    entries.add((
      line: l,
      y: yRaw - slopeAt(yRaw) * xc,
      x: minX,
      right: maxX,
      h: _textHeight(l),
      xc: xc,
      yRaw: yRaw,
      i: i,
    ));
  }
  // Python: sort(key=(y_center, x_min)) kararlı → eşitlikte özgün sıra.
  entries.sort((a, b) {
    var c = a.y.compareTo(b.y);
    if (c == 0) c = a.x.compareTo(b.x);
    return c != 0 ? c : a.i.compareTo(b.i);
  });

  final rows = <List<_RowEntry>>[];
  for (final e in entries) {
    List<_RowEntry>? best;
    var bestMiss = 0.0;
    for (final row in rows.skip(math.max(0, rows.length - 3))) {
      final miss = (e.y - row.fold<double>(0, (s, r) => s + r.y) / row.length).abs();
      final avgH = row.fold<double>(0, (s, r) => s + r.h) / row.length;
      if (miss > math.max(8.0, avgH * 0.55) || (best != null && miss >= bestMiss)) continue;
      if (row.any((r) => _sameColumn(r, e))) continue;
      best = row;
      bestMiss = miss;
    }
    if (best == null) {
      rows.add([e]);
    } else {
      best.add(e);
    }
  }
  return rows;
}

double _median(List<double> v) {
  final s = [...v]..sort();
  final n = s.length;
  return n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2.0;
}

/// Python `postprocess._nearest_median`: y'ye en yakın [neighbors] örneğin eğim ortancası.
double Function(double) _nearestMedian(List<({double y, double slope})> samples, int neighbors) {
  final pts = [...samples]..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.slope.compareTo(b.slope));
  return (double y) {
    final order = List<int>.generate(pts.length, (i) => i)
      ..sort((i, j) {
        final c = (pts[i].y - y).abs().compareTo((pts[j].y - y).abs());
        return c != 0 ? c : i.compareTo(j);
      });
    return _median([for (final i in order.take(neighbors)) pts[i].slope]);
  };
}

/// Python `postprocess.edge_slope_fn`'in aynısı: yatayda kıvrık kağıtta ad ve tutar sütunları farklı yöne eğiktir.
/// Adın SAĞ ucundan tutar sütununun kendi eğimiyle ilerlenir, SOL ucu o noktaya en yakın uzak kutu eşlenir; eğim
/// eşlenen merkezlerden ölçülür. Sağ yarıda ya da eşleşmede 3'ten az örnek varsa [base] aynen döner.
double Function(double) edgeSlopeFn(
  List<RecognizedLine> items,
  double Function(double) base, {
  int neighbors = 7,
  double maxSlope = 0.3,
  double minAspect = 2.0,
  double minSpan = 8.0,
  double tolerance = 0.5,
}) {
  final boxes = <({double xl, double xr, double yl, double yr, double xc, double yc, double h})>[];
  for (final l in items) {
    final c = l.corners;
    if (c == null || c.length != 4) continue;
    final xl = (c[0].dx + c[3].dx) / 2.0, xr = (c[1].dx + c[2].dx) / 2.0;
    if (xr <= xl) continue;
    final xs = [for (final p in c) p.dx]..sort(), ys = [for (final p in c) p.dy]..sort();
    boxes.add((
      xl: xl,
      xr: xr,
      yl: (c[0].dy + c[3].dy) / 2.0,
      yr: (c[1].dy + c[2].dy) / 2.0,
      xc: (xs.first + xs.last) / 2.0,
      yc: (ys.first + ys.last) / 2.0,
      h: _textHeight(l),
    ));
  }
  if (boxes.isEmpty) return base;
  final middle = (boxes.map((b) => b.xl).reduce(math.min) + boxes.map((b) => b.xr).reduce(math.max)) / 2.0;
  final right = [
    for (final b in boxes)
      if (b.xl >= middle && b.xr - b.xl >= minAspect * b.h) (y: b.yc, slope: (b.yr - b.yl) / (b.xr - b.xl)),
  ];
  if (right.length < 3) return base;
  final rightSlope = _nearestMedian(right, neighbors);

  final samples = <({double y, double slope})>[];
  for (final a in boxes) {
    if (a.xl >= middle) continue;
    final gapSlope = rightSlope(a.yc);
    double? bestMiss;
    var bestX = 0.0, bestY = 0.0;
    for (final c in boxes) {
      if (c.xl < middle || c.xl < a.xr || c.xc - a.xc < minSpan * a.h) continue;
      final miss = (a.yr + gapSlope * (c.xl - a.xr) - c.yl).abs();
      if (bestMiss == null || miss < bestMiss) {
        bestMiss = miss;
        bestX = c.xc;
        bestY = c.yc;
      }
    }
    if (bestMiss == null || bestMiss > tolerance * a.h) continue;
    final slope = (bestY - a.yc) / (bestX - a.xc);
    if (slope.abs() <= maxSlope) samples.add((y: (a.yc + bestY) / 2.0, slope: slope));
  }
  return samples.length >= 3 ? _nearestMedian(samples, neighbors) : base;
}

/// Python `postprocess._SLOPE_OFFSETS`.
const _slopeOffsets = [0.0, -0.025, 0.025, -0.05, 0.05];

/// Python `postprocess.receipt_rows`'un aynısı: birkaç başlangıç eğimi denenir, EN AZ satır veren hizalama seçilir
/// (bir satır kaymış hizalama baştaki tutarı ve sondaki etiketi eşsiz bırakır). Eşitlikte satır içi sapması küçük
/// olan, sonra ilk aday kazanır.
List<List<_RowEntry>> _receiptRows(List<RecognizedLine> items) {
  final base = localSlopeFn(items);
  final edge = edgeSlopeFn(items, base);
  List<List<_RowEntry>>? best;
  var bestSpread = 0.0;
  for (final start in [base, for (final d in _slopeOffsets) (double y) => edge(y) + d]) {
    final rows = _groupRows(items, refineSlopeFn(items, start));
    final spread = _rowSpread(rows);
    if (best == null || rows.length < best.length || (rows.length == best.length && spread < bestSpread - 1e-9)) {
      best = rows;
      bestSpread = spread;
    }
  }
  return best!;
}

/// Python `postprocess._row_spread`: çok parçalı satırlarda satır ortalamasından sapma (yazı yüksekliğine oran).
double _rowSpread(List<List<_RowEntry>> rows) {
  var sum = 0.0, n = 0;
  for (final row in rows) {
    if (row.length < 2) continue;
    final avgY = row.fold<double>(0, (s, r) => s + r.y) / row.length;
    for (final e in row) {
      sum += (e.y - avgY).abs() / e.h;
      n++;
    }
  }
  return n == 0 ? 0.0 : sum / n;
}

/// Python `postprocess.refine_slope_fn`'in aynısı: eğimi satır ÇİFTLERİNDEN (en sol ad - en sağ tutar, aralarında
/// >= [minSpan] x yükseklik) yeniden kestirir; konuma göre en yakın [neighbors] ölçümün ortancası. Kıvrık fişte tek
/// kutunun üst kenar eğimi gerçek satır eğimini hafife alır ve sağ sütun bir satır kayar. >= 3 geniş satır yoksa
/// [base] aynen döner.
double Function(double) refineSlopeFn(
  List<RecognizedLine> items,
  double Function(double) base, {
  int iterations = 3,
  int neighbors = 7,
  double maxSlope = 0.3,
  double minSpan = 8.0,
}) {
  var fn = base;
  for (var it = 0; it < iterations; it++) {
    final samples = <({double y, double slope})>[];
    for (final row in _groupRows(items, fn)) {
      if (row.length < 2) continue;
      // Python sorted(key=x_center) kararlı: eşit x merkezinde özgün sıra.
      final ordered = [...row]..sort((a, b) {
          final c = a.xc.compareTo(b.xc);
          return c != 0 ? c : a.i.compareTo(b.i);
        });
      final left = ordered.first, right = ordered.last;
      final height = _median([for (final e in row) e.h]);
      final dx = right.xc - left.xc;
      if (dx < minSpan * height) continue;
      final slope = (right.yRaw - left.yRaw) / dx;
      if (slope.abs() <= maxSlope) samples.add((y: (left.yRaw + right.yRaw) / 2.0, slope: slope));
    }
    if (samples.length < 3) break;
    fn = _nearestMedian(samples, neighbors);
  }
  return fn;
}

/// ML Kit satırlarını fiş satırlarına dizer: aynı hizadaki parçalar (kalem adı solda, tutar sağda) tek satırda
/// soldan sağa birleşir. Sunucudaki `PaddleOcrEngine._reconstruct_receipt_lines`'in aynısıdır (ortak vektörler
/// `testdata/rows.json`): satır merkezi yerel eğimle düzeltilir (y_adj = y - s(y)·x; birkaç başlangıç eğimi denenir,
/// en az satır veren seçilir), satır toleransı satırın ortalama yüksekliğine göre belirlenir (en az 8 px).
List<String> reconstructRows(List<RecognizedLine> lines) {
  final items = lines.where((l) => l.text.trim().isNotEmpty).toList();
  if (items.isEmpty) return [];
  final rows = _receiptRows(items);
  return [
    for (final row in rows)
      (row..sort((a, b) {
            final c = a.x.compareTo(b.x);
            return c != 0 ? c : a.i.compareTo(b.i);
          }))
          .map((e) => e.line.text.trim())
          .join(' '),
  ];
}

/// Cihaz içi OCR + çevrimdışı ayrıştırma. Sunucuya hiçbir istek atmaz.
///
/// Çok sayfalı fişte sayfa metinleri dikiş birleştirmeyle (`mergePageTexts`, sunucuyla aynı) tek metne iner.
class OnDeviceOcrEngine implements OcrEngine {
  OnDeviceOcrEngine({TextRecognizerPort? recognizer, this.otherCategoryId, DateTime Function()? clock})
    : _recognizer = recognizer ?? MlKitTextRecognizerPort(),
      _clock = clock ?? DateTime.now;

  final TextRecognizerPort _recognizer;
  final DateTime Function() _clock;

  /// `Diğer` kategorisinin kimliği (kategori motoru çevrimdışıyken kullanılmaz); bilinmiyorsa null.
  final int? Function()? otherCategoryId;

  static const name = 'ondevice';

  @override
  String get engineName => name;

  @override
  String get modelVersion => 'mlkit-text-recognition-latin';

  @override
  Future<ScanResult> scan(List<Uint8List> pages) async {
    if (pages.isEmpty || pages.any((p) => p.isEmpty)) {
      throw ApiException('Görsel verisi boş olamaz.');
    }
    final sw = Stopwatch()..start();
    final texts = <String>[];
    final blocks = <OcrTextBlock>[];
    try {
      for (final page in pages) {
        // Ham metin de normalize edilir ($ → Ş/ş; fiyat işaretleri korunur): form ve ayrıştırıcı aynı metni görür.
        final rows = reconstructRows(await _recognizer.recognize(page)).map(fixTurkishGlyphs).toList();
        texts.add(rows.join('\n'));
        blocks.addAll([for (final r in rows) OcrTextBlock(text: r, confidence: 0)]);
      }
    } catch (_) {
      // ML Kit/PlatformException, eksik eklenti (masaüstü/simülatör), geçici dosya hatası: tarama ekranı yalnızca
      // ApiException gösterir; ağ hatası olmadığı için sunucuya düşülmez, kullanıcı mesajı görür.
      throw ApiException('Fiş cihazda okunamadı. Fotoğrafı yeniden çekmeyi ya da bilgileri elle girmeyi deneyin.');
    }
    // Sayfa dikişlerindeki çakışan satırlar sunucudaki gibi (en az 2 ardışık satır) birleştirilir.
    final raw = mergePageTexts(texts);
    final ocr = OcrResult(
      rawText: raw,
      blocks: blocks,
      engine: engineName,
      modelVersion: modelVersion,
      elapsedMs: sw.elapsedMilliseconds.toDouble(),
      pageTexts: texts,
    );
    final parsed = parseReceiptText(raw, now: _clock()).toParsedReceipt(otherCategoryId: otherCategoryId?.call());
    return (ocr: ocr, parsed: parsed);
  }
}
