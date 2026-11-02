import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_de.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/lang/app_hi.dart';
import 'package:driver/lang/app_ja.dart';
import 'package:driver/lang/app_pt.dart';
import 'package:driver/lang/app_ru.dart';
import 'package:driver/lang/app_zh.dart';
import 'package:driver/utils/external_wallet.dart';
import 'package:flutter_test/flutter_test.dart';

/// Messages the code used to join from pieces ("You have to minimum" +
/// amount + "wallet amount to receiving Order") are one sentence each, so
/// English reads right and every language puts the words in its own order.
/// Each is in every language map and keeps its @placeholders, which
/// trParams fills in.
void main() {
  const Map<String, Map<String, String>> maps = {'en': enUS, 'ar': lnAr, 'de': deGR, 'fr': trFR, 'hi': hiIN, 'ja': jaJP, 'pt': ptPO, 'ru': ruRU, 'zh': zhCH};
  const List<String> sentences = [
    'You need at least @amount in your wallet to receive orders.',
    'Please upload a valid @document to verify your identity and complete the registration process.',
    'Navigate with @map',
    'Find your destination easily: one tap opens @map for seamless navigation.',
    'Open @map',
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

  test('the navigation apps show their real names in every language', () {
    const Map<String, String> names = {
      'Google Map': 'Google Maps',
      'Google Go': 'Google Maps Go',
      'Waze Map': 'Waze',
      'MapsWithMe Map': 'MAPS.ME',
      'VandexNavi Map': 'Yandex Navigator',
      'Vandex Map': 'Yandex Maps',
    };
    maps.forEach((lang, map) => names.forEach((key, name) => expect(map[key], name, reason: '$lang: $key')));
  });

  test('no language still shows the old English of a corrected line', () {
    // The keys are the old text; a language shows a translation or the
    // corrected English, never the key itself.
    const List<String> corrected = [
      'Where you want to go?',
      'Package info :',
      'Note : Admin commission will be debited from your wallet balance. \n \nAdmin commission will apply on your booking Amount minus Discount(if applicable).',
    ];
    for (final String key in corrected) {
      maps.forEach((lang, map) => expect(map[key], allOf(isNotNull, isNot(key)), reason: '$lang: $key'));
    }
  });

  test('the external wallet toast names the wallet', () {
    expect(ExternalWallet.processingMessage('paytm'), 'Payment processing via paytm');
    expect(ExternalWallet.processingMessage(null), 'Payment processing...');
    expect(ExternalWallet.processingMessage('  '), 'Payment processing...');
  });
}

/// The `@name` placeholders trParams replaces, sorted.
List<String> placeholders(String text) => RegExp(r'@[A-Za-z_][A-Za-z0-9_]*').allMatches(text).map((m) => m[0]!).toList()..sort();
