import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `setState(() => _future = load())` returns the new Future from its
/// callback: Flutter's setState then throws "setState() callback argument
/// returned a Future" in debug builds, before it marks the widget for a
/// rebuild, so the screen keeps showing its old answer (found on the F6
/// phone test, 17 Nov 2026: the main wallet buttons did not follow a region
/// change, and Finance screens did not reload on Retry). Release builds skip
/// that check, which is how it went unseen. Write a block body instead:
/// `setState(() { _future = load(); });`.
///
/// This scans lib/ for an arrow callback that assigns a field declared as a
/// Future in the same file, or calls a function of that file that returns
/// one. It cannot see types declared in other files.
void main() {
  test('no setState callback returns a Future', () {
    // The type may hold records (with named fields too) or function types; it never holds `=` or `;` and stays on one line.
    final RegExp futureField = RegExp(r'\bFuture(?:Or)?<[^;=\n]*?>\??\s+(\w+)\s*[=;]');
    // A declared Future, or a declaration marked async (even `void f() async` returns a Future).
    final RegExp futureFunction = RegExp(r'\bFuture(?:Or)?<[^;=\n]*?>\??\s+(\w+)\s*\(|^\s*(?:static\s+)?(?:[\w<>?,]+\s+)?(\w+)\s*\([^()]*\)\s*async\b', multiLine: true);
    // Also an element of a map or list of Futures: `_done[id] = Future.value(true)` (carpool, 10 Dec 2026).
    final RegExp arrowAssign = RegExp(r'setState\(\s*\(\)\s*=>\s*([\w.]+)(?:\[[^\]]*\])?\s*(?:\?\?)?=(?!=)');
    final RegExp arrowCall = RegExp(r'setState\(\s*\(\)\s*=>\s*(?:[\w.]+\.)?(\w+)\s*\(');
    final RegExp reference = RegExp(r'setState\(\s*(\w+)\s*\)');
    final List<String> found = [];
    for (final FileSystemEntity entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final String source = entity.readAsStringSync();
      if (!source.contains('setState(')) continue;
      final Set<String> fields = {for (final m in futureField.allMatches(source)) m.group(1)!};
      final Set<String> functions = {for (final m in futureFunction.allMatches(source)) (m.group(1) ?? m.group(2))!};
      final List<String> lines = source.split('\n');
      for (int i = 0; i < lines.length; i++) {
        final String line = lines[i];
        for (final m in arrowAssign.allMatches(line)) {
          final String target = m.group(1)!.split('.').last;
          if (fields.contains(target)) found.add('${entity.path}:${i + 1}: assigns the Future field $target');
        }
        for (final m in arrowCall.allMatches(line)) {
          if (functions.contains(m.group(1))) found.add('${entity.path}:${i + 1}: returns ${m.group(1)}(), a Future');
        }
        for (final m in reference.allMatches(line)) {
          if (functions.contains(m.group(1))) found.add('${entity.path}:${i + 1}: passes ${m.group(1)}, which returns a Future');
        }
      }
    }
    expect(found, isEmpty, reason: 'write a block body, setState(() { ... });');
  });
}
