import 'dart:io';

import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:flutter_test/flutter_test.dart';

/// Wording left over from the template the app started from: nothing on
/// screen shows a sample person's address, or speaks of another product.
void main() {
  // What can reach the screen: the screens and their words.
  final List<File> sources = [
    for (final String folder in ['lib/screen_ui', 'lib/lang'])
      ...Directory(folder).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')),
  ];

  test('no screen shows a Gmail address (a hint is words, not someone\'s address)', () {
    final List<String> found = [
      for (final File file in sources)
        if (RegExp(r'[A-Za-z0-9._%+-]+@gmail\.com').hasMatch(file.readAsStringSync())) file.path,
    ];
    expect(found, isEmpty);
  });

  test('no screen speaks of beauty stores', () {
    final List<String> found = [
      for (final File file in sources)
        if (file.readAsStringSync().toLowerCase().contains('beauty')) file.path,
    ];
    expect(found, isEmpty);
  });

  test('the hint of the email boxes and the location text are translated', () {
    for (final Map<String, String> map in [enUS, arAR]) {
      expect(map['Enter email address'], isNotEmpty);
      expect(map['Allow location access to discover stores and services near you.'], isNotEmpty);
    }
  });
}
