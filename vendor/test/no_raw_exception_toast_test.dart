import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 17 Dec 2026: the Stripe catch-alls showed `exception:<error> <stack trace>`
/// to the user. A failure is shown through TransactionGuard.show (a
/// translated message), never as the raw exception.
///
/// 21 Dec 2026: the Stripe sheets were set up with `customFlow: true`. Then
/// flutter_stripe's presentPaymentSheet() only lets the customer choose a
/// card (FlowController.presentPaymentOptions): nothing is charged until
/// confirmPaymentSheetPayment(), which no app calls, yet every checkout took
/// the sheet's return as paid (wallet credited, order placed, plan saved).
/// Without it the sheet charges the card itself, and throws a
/// StripeException when the customer cancels or the payment fails.
/// The gift card's Stripe checkout also told a refused payment in English
/// to every customer ("Something went wrong, please contact admin." without
/// .tr).
///
/// The same file in the customer, driver, store and provider apps.
void main() {
  // The Dart files of lib/, by path: their lines, `//` comment lines blank.
  final Map<String, List<String>> code = {
    for (final FileSystemEntity f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart'))
        f.path: [for (final String line in f.readAsLinesSync()) line.trimLeft().startsWith('//') ? '' : line],
  };

  test('no toast shows a raw exception', () {
    final RegExp raw = RegExp(r"""(showToast\(|refused:)\s*["']exception:""");
    final List<String> found = [];
    code.forEach((path, lines) {
      for (int i = 0; i < lines.length; i++) {
        if (raw.hasMatch(lines[i])) found.add('$path:${i + 1}');
      }
    });
    expect(found, isEmpty);
  });

  test('no Stripe payment sheet uses customFlow: true', () {
    // Anything but `customFlow: false` (or no customFlow at all).
    final RegExp customFlow = RegExp(r'customFlow:\s*([^,)\s]+)');
    final List<String> found = [];
    code.forEach((path, lines) {
      for (int i = 0; i < lines.length; i++) {
        final String? value = customFlow.firstMatch(lines[i])?[1];
        if (value != null && value != 'false') found.add('$path:${i + 1} customFlow: $value');
      }
    });
    expect(found, isEmpty);
  });

  test('the Stripe payment catch-alls show no raw error', () {
    // showToast(e.toString()), showToast("$e"), refused: e.toString()...
    final RegExp raw = RegExp(r"""(showToast\(|refused:\s*)(\w+\.toString\(\)|["']\$\{?\w+\}?["'])""");
    final List<String> sheets = [];
    final Set<String> found = {};
    code.forEach((path, lines) {
      final List<_Function> functions = _functions(lines);
      for (int i = 0; i < lines.length; i++) {
        if (!lines[i].contains('presentPaymentSheet(')) continue;
        sheets.add('$path:${i + 1}');
        expect(functions.any((f) => f.from < i && i <= f.to), isTrue, reason: 'the scan finds no function around $path:${i + 1}');
      }
      // A function named after Stripe (stripeMakePayment,
      // displayStripePaymentSheet...) whole; any other one from its
      // presentPaymentSheet() to its end.
      for (final _Function f in functions) {
        final int sheet = lines.indexWhere((l) => l.contains('presentPaymentSheet('), f.from);
        final int from = f.name.toLowerCase().contains('stripe') ? f.from : (sheet >= 0 && sheet <= f.to ? sheet : f.to + 1);
        for (int i = from; i <= f.to; i++) {
          if (raw.hasMatch(lines[i])) found.add('$path:${i + 1}');
        }
      }
    });
    expect(sheets, isNotEmpty, reason: 'the scan reads the Stripe sheets');
    expect(found, isEmpty);
  });

  test('the Stripe payment functions toast only translated texts', () {
    // showToast("Something went wrong, please contact admin.") without .tr.
    final RegExp untranslated = RegExp(r"""showToast\(\s*("[^"]*"|'[^']*')\s*[,)]""");
    final Set<String> found = {};
    code.forEach((path, lines) {
      for (final _Function f in _functions(lines)) {
        if (!f.name.toLowerCase().contains('stripe')) continue;
        for (int i = f.from; i <= f.to; i++) {
          if (untranslated.hasMatch(lines[i])) found.add('$path:${i + 1}');
        }
      }
    });
    expect(found, isEmpty);
  });
}

typedef _Function = ({String name, int from, int to});

/// The functions declared in [lines] as `[type] name(params) [async] {` on
/// one line (dart format leaves them so here), each to the line where its
/// braces close.
List<_Function> _functions(List<String> lines) {
  final RegExp declaration = RegExp(r'^\s*(?:[\w<>?, ]+\s)?(\w+)\(.*\)\s*(?:async\s*)?\{\s*$');
  final List<_Function> out = [];
  for (int i = 0; i < lines.length; i++) {
    final String? name = declaration.firstMatch(lines[i])?[1];
    if (name == null) continue;
    int depth = 0;
    for (int j = i; j < lines.length; j++) {
      depth += '{'.allMatches(lines[j]).length - '}'.allMatches(lines[j]).length;
      if (depth <= 0) {
        out.add((name: name, from: i, to: j));
        break;
      }
    }
  }
  return out;
}
