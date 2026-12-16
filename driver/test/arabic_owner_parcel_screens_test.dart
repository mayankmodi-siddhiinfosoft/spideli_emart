import 'dart:io';

import 'package:driver/constant/constant.dart';
import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:flutter_test/flutter_test.dart';

/// The owner, parcel, wallet, company-route and sign-in screens in Arabic
/// (found on the emulator, 14 Dec 2026): about 200 of their texts were missing
/// from the Arabic map or still held the English text.
void main() {
  const dirs = <String>[
    'lib/app/owner_screen',
    'lib/app/parcel_screen',
    'lib/app/wallet_screen',
    'lib/app/company_routes',
    'lib/app/auth_screen',
    'lib/app/verification_screen',
    'lib/app/driver_cash_settlement_screen.dart',
  ];
  // Names that stay as they are in every language.
  const sameEverywhere = <String>{'PayPal', 'Stripe', 'OTP', 'PDF', 'SMS', 'MyCoolPay', 'COD'};
  final RegExp trKey = RegExp(r'''(['"])((?:(?!\1).)+?)\1\s*\.tr(?:Params)?\b''');

  Set<String> keysOf(String dir) {
    final Set<String> keys = <String>{};
    final List<FileSystemEntity> files = dir.endsWith('.dart') ? <FileSystemEntity>[File(dir)] : Directory(dir).listSync(recursive: true);
    for (final FileSystemEntity f in files) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      for (final RegExpMatch m in trKey.allMatches(f.readAsStringSync())) {
        final String k = m.group(2)!;
        if (k.contains(r'$') || k.trim().isEmpty) continue;
        keys.add(k);
      }
    }
    return keys;
  }

  for (final String dir in dirs) {
    test('$dir: every text has an Arabic value that is not the English text', () {
      final List<String> missing = <String>[];
      for (final String k in keysOf(dir)) {
        if (!enUS.containsKey(k) || sameEverywhere.contains(k)) continue;
        final String? ar = lnAr[k];
        if (ar == null || (ar == k && RegExp('[A-Za-z]{3}').hasMatch(k))) missing.add(k);
      }
      expect(missing, isEmpty, reason: 'English in Arabic: ${missing.join(' | ')}');
    });
  }

  test('an order number keeps its "#" in front in Arabic (a left-to-right isolate)', () {
    expect(Constant.orderId(orderId: 'qa_cr_po_3'), '\u2066#qa_cr_po_3\u2069');
  });

  test('document photo labels are whole phrases in every language', () {
    for (final String k in <String>['Front and back photos', 'Front photo', 'Back photo', 'Photo']) {
      for (final MapEntry<String, Map<String, String>> m in <String, Map<String, String>>{'en': enUS, 'fr': trFR, 'ar': lnAr}.entries) {
        expect((m.value[k] ?? '').trim(), isNotEmpty, reason: '$k in ${m.key}');
      }
    }
    expect(lnAr['Front and back photos'], isNot(contains('Front')));
    expect(trFR['Mail'], 'Courrier', reason: 'a shipment of type mail is postal mail, not e-mail');
  });
}
