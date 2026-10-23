/// Test-only helpers for apps using the design system. Not exported from
/// `nkwa_ui.dart` (uses dart:io); import from widget tests only.
library;

import 'dart:io';

import 'package:flutter/services.dart';

/// Loads the bundled app fonts and Material Icons into the test engine so
/// screenshots and contrast checks render real glyphs (the default test font
/// draws boxes). Run from an app directory inside the repo.
Future<void> loadRealFonts() async {
  var dir = Directory.current;
  while (!Directory('${dir.path}/packages/nkwa_ui/fonts').existsSync()) {
    if (dir.parent.path == dir.path) throw StateError('packages/nkwa_ui/fonts not found above ${Directory.current.path}');
    dir = dir.parent;
  }
  final fonts = '${dir.path}/packages/nkwa_ui/fonts';
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '${Platform.environment['HOME']}/sdk/flutter';
  Future<ByteData> bytes(String path) async => ByteData.sublistView(Uint8List.fromList(File(path).readAsBytesSync()));
  final loaders = {
    'packages/nkwa_ui/Inter': ['Inter-Regular', 'Inter-Medium', 'Inter-SemiBold', 'Inter-Bold'].map((f) => '$fonts/$f.ttf'),
    'packages/nkwa_ui/PlusJakartaSans': ['PlusJakartaSans-SemiBold', 'PlusJakartaSans-Bold'].map((f) => '$fonts/$f.ttf'),
    'MaterialIcons': ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'],
  };
  for (final MapEntry(key: family, value: files) in loaders.entries) {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(bytes(f));
    }
    await l.load();
  }
}
