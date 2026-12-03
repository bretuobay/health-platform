// Run `make icons` from the repo root. Generated assets are committed.
// Same approach as Baobab web UI's scripts/favicons/generate.mjs: one outlined
// monogram, Emerald colours, an asymmetric mark, and platform-specific padding.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

const _size = 64.0, _radius = 24.0, _bottomLeft = 6.0;

// PlusJakartaSans-Bold.ttf's N outline (OFL, bundled in ../fonts), y inverted
// for screen coordinates. Matches BrandMark's font; no installed font or
// runtime font download is needed. Font units: 1000/em, cap height 745.
const _capHeight = 745.0, _xMin = 72.0, _xMax = 669.0;
const _outline = [
  ui.Offset(72, 0), ui.Offset(72, -745), ui.Offset(178, -745),
  ui.Offset(533, -267), ui.Offset(533, -745), ui.Offset(669, -745),
  ui.Offset(669, 0), ui.Offset(562, 0), ui.Offset(208, -487), ui.Offset(208, 0),
];

String _hex(ui.Color color) => '#${color.toARGB32().toRadixString(16).substring(2)}';

({double scale, double x, double baseline}) _placement(double cap) {
  final scale = _size * cap / _capHeight;
  return (scale: scale, x: (_size - (_xMax - _xMin) * scale) / 2 - _xMin * scale,
      baseline: (_size + _size * cap) / 2);
}

String _svg() {
  final light = BaobabPalette.light, dark = BaobabPalette.dark;
  final glyph = _placement(.5);
  final path = 'M${_outline.map((p) => '${p.dx} ${p.dy}').join('L')}Z';
  const mark = 'M$_radius 0H${_size - _radius}'
      'A$_radius $_radius 0 0 1 $_size $_radius'
      'V${_size - _radius}A$_radius $_radius 0 0 1 ${_size - _radius} $_size'
      'H$_bottomLeft A$_bottomLeft $_bottomLeft 0 0 1 0 ${_size - _bottomLeft}'
      'V$_radius A$_radius $_radius 0 0 1 $_radius 0Z';
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">'
      '<style>@media (prefers-color-scheme: dark){'
      '.bg{fill:${_hex(dark.primary)}}.fg{fill:${_hex(dark.primaryForeground)}}}</style>'
      '<path class="bg" fill="${_hex(light.primary)}" d="$mark"/>'
      '<path class="fg" fill="${_hex(light.primaryForeground)}" '
      'transform="translate(${glyph.x} ${glyph.baseline}) scale(${glyph.scale})" d="$path"/>'
      '</svg>\n';
}

Future<Uint8List> _png(int pixels, {bool square = false, double cap = .5}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(pixels / _size);
  final paint = ui.Paint()..color = BaobabPalette.light.primary;
  const bounds = ui.Rect.fromLTWH(0, 0, _size, _size);
  if (square) {
    canvas.drawRect(bounds, paint);
  } else {
    canvas.drawRRect(ui.RRect.fromRectAndCorners(bounds,
        topLeft: const ui.Radius.circular(_radius), topRight: const ui.Radius.circular(_radius),
        bottomRight: const ui.Radius.circular(_radius), bottomLeft: const ui.Radius.circular(_bottomLeft)), paint);
  }
  final glyph = _placement(cap);
  canvas.translate(glyph.x, glyph.baseline);
  canvas.scale(glyph.scale);
  final path = ui.Path()..addPolygon(_outline, true);
  canvas.drawPath(path, paint..color = BaobabPalette.light.primaryForeground);
  final picture = recorder.endRecording();
  final image = await picture.toImage(pixels, pixels);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

// ICO directory with PNG entries, as used by the Baobab web generator.
Future<Uint8List> _ico() async {
  const sizes = [16, 32, 48];
  final images = await Future.wait(sizes.map((s) => _png(s)));
  final header = ByteData(6 + 16 * sizes.length)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, sizes.length, Endian.little);
  var offset = header.lengthInBytes;
  for (var i = 0; i < sizes.length; i++) {
    final entry = 6 + 16 * i;
    header
      ..setUint8(entry, sizes[i])
      ..setUint8(entry + 1, sizes[i])
      ..setUint16(entry + 4, 1, Endian.little)
      ..setUint16(entry + 6, 32, Endian.little)
      ..setUint32(entry + 8, images[i].length, Endian.little)
      ..setUint32(entry + 12, offset, Endian.little);
    offset += images[i].length;
  }
  return (BytesBuilder()..add(header.buffer.asUint8List())..add(images.expand((bytes) => bytes).toList())).takeBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('generate matching web icon families for both apps', () async {
    final root = Directory.current.parent.parent;
    if (!File('${root.path}/packages/nkwa_ui/pubspec.yaml').existsSync()) {
      throw StateError('Run make icons from the repo root.');
    }
    final outputs = <String, List<int>>{
      'favicon.svg': utf8.encode(_svg()),
      'favicon.png': await _png(32),
      'favicon.ico': await _ico(),
      // Platforms apply their own corner masks to these full-bleed icons.
      'apple-touch-icon.png': await _png(180, square: true, cap: .42),
      'icons/Icon-192.png': await _png(192),
      'icons/Icon-512.png': await _png(512),
      // Keep the glyph inside the central 80% safe-zone circle.
      'icons/Icon-maskable-192.png': await _png(192, square: true, cap: .34),
      'icons/Icon-maskable-512.png': await _png(512, square: true, cap: .34),
    };
    final check = Platform.environment['NKWA_ICONS_CHECK'] == '1';
    for (final app in ['clinic', 'patient']) {
      for (final entry in outputs.entries) {
        final file = File('${root.path}/apps/$app/web/${entry.key}');
        if (check) {
          expect(file.existsSync(), isTrue, reason: 'Missing ${file.path}; run make icons');
          expect(await file.readAsBytes(), orderedEquals(entry.value), reason: 'Stale ${file.path}; run make icons');
        } else {
          await file.parent.create(recursive: true);
          await file.writeAsBytes(entry.value);
        }
      }
    }
  });
}
