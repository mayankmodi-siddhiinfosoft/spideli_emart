import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/utils/external_wallet.dart';
import 'package:flutter_test/flutter_test.dart';

/// Messages the code used to join from pieces ("...you'll earn" + amount +
/// "after their Success the first order!") are one sentence each, so English
/// reads right and every language puts the words in its own order. Each is
/// in every language map and keeps its @placeholders, which trParams fills in.
void main() {
  const Map<String, Map<String, String>> maps = {'en': enUS, 'ar': arAR};
  const List<String> sentences = [
    'Invite your friends to sign up with Spideli using your code, and you’ll earn @amount after their first successful order! 💸🍔',
    'Hey there, thanks for choosing Spideli. Hope you love our product. If you do, share it with your friends using code @code and get @amount when the order is completed.',
    '@document downloaded to the Downloads folder',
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
    expect(ExternalWallet.processingMessage(' phonepe '), 'Payment processing via phonepe');
    expect(ExternalWallet.processingMessage(null), 'Payment processing...');
    expect(ExternalWallet.processingMessage('  '), 'Payment processing...');
  });
}

/// The `@name` placeholders trParams replaces, sorted.
List<String> placeholders(String text) => RegExp(r'@[A-Za-z_][A-Za-z0-9_]*').allMatches(text).map((m) => m[0]!).toList()..sort();
