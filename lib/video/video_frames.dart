import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

/// Кадр відео з чверті, середини й трьох чвертей ([n] = 1…3): YouTube готує їх сам.
String frameUrl(String id, int n) => 'https://i.ytimg.com/vi/$id/mq$n.jpg';

const _w = 32, _h = 18;

/// Наскільки кадри відрізняються (0–255). У ролика «картинка й еквалайзер» — майже ні.
double frameDifference(Uint8List a, Uint8List b) {
  var sum = 0;
  for (var i = 0; i < a.length; i += 4) {
    for (var k = 0; k < 3; k++) {
      sum += (a[i + k] - b[i + k]).abs();
    }
  }
  return sum / (a.length / 4 * 3);
}

/// Найбільша різниця між трьома кадрами або null, якщо їх не вдалося отримати.
Future<double?> motionOf(String id) async {
  try {
    final f = await Future.wait([for (var n = 1; n <= 3; n++) _pixels(frameUrl(id, n))]);
    final d = [frameDifference(f[0], f[1]), frameDifference(f[1], f[2]), frameDifference(f[0], f[2])];
    return d.reduce((a, b) => a > b ? a : b);
  } catch (_) {
    return null;
  }
}

/// Нижче цього — нерухома картинка, а не відео.
const minMotion = 14.0;

Future<Uint8List> _pixels(String url) async {
  final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
  if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
  final codec = await ui.instantiateImageCodec(r.bodyBytes, targetWidth: _w, targetHeight: _h);
  final image = (await codec.getNextFrame()).image;
  try {
    return (await image.toByteData())!.buffer.asUint8List();
  } finally {
    image.dispose();
    codec.dispose();
  }
}
