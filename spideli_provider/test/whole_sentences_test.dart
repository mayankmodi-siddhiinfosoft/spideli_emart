import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/utils/external_wallet.dart';

/// The external wallet toast is one sentence with the wallet's name in it
/// (it used to end in a bare "via"), in every language map, keeping its
/// @placeholder, which trParams fills in.
void main() {
  const Map<String, Map<String, String>> maps = {'en': enUS, 'ar': lnAr};

  test('each sentence is in every language map with its placeholders', () {
    for (final String key in ['Payment processing via @wallet', 'Payment processing...']) {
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
