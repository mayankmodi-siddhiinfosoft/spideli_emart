import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_de.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/lang/app_hi.dart';
import 'package:vendor/lang/app_ja.dart';
import 'package:vendor/lang/app_pt.dart';
import 'package:vendor/lang/app_ru.dart';
import 'package:vendor/lang/app_zh.dart';
import 'package:vendor/utils/external_wallet.dart';

/// Messages the code used to join from pieces ("Please select" + 30 +
/// "second below video.") are one sentence each, so English reads right and
/// every language puts the words in its own order. Each is in every language
/// map and keeps its @placeholders, which trParams fills in.
void main() {
  const Map<String, Map<String, String>> maps = {'en': enUS, 'ar': lnAr, 'de': deGR, 'fr': trFR, 'hi': hiIN, 'ja': jaJP, 'pt': ptPO, 'ru': ruRU, 'zh': zhCH};
  const List<String> sentences = [
    'MP4 format, up to @seconds sec.',
    'Please select a video no longer than @seconds seconds.',
    'Please upload a valid @document to verify your identity and complete the registration process.',
    'Please select a file of @size MB or less.',
    'Payment processing via @wallet',
    'Payment processing...',
  ];

  test('each sentence is in every language map with its placeholders', () {
    for (final String key in sentences) {
      expect(enUS[key], key, reason: 'English shows the sentence as written');
      maps.forEach((lang, map) {
        expect(map[key], isNotNull, reason: '$lang: $key');
        expect(placeholders(map[key]!), placeholders(key), reason: '$lang: $key');
      });
    }
  });

  test('every translation keeps the English placeholders', () {
    maps.forEach((lang, map) {
      map.forEach((key, text) {
        final String? english = enUS[key];
        if (english != null) expect(placeholders(text), placeholders(english), reason: '$lang: $key');
      });
    });
  });

  test('the external wallet toast names the wallet', () {
    expect(ExternalWallet.processingMessage('paytm'), 'Payment processing via paytm');
    expect(ExternalWallet.processingMessage(null), 'Payment processing...');
    expect(ExternalWallet.processingMessage('  '), 'Payment processing...');
  });
}

/// The `@name` placeholders trParams replaces, sorted.
List<String> placeholders(String text) => RegExp(r'@[A-Za-z_][A-Za-z0-9_]*').allMatches(text).map((m) => m[0]!).toList()..sort();
