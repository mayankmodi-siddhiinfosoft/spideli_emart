import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/services/localization_service.dart';

/// Arabic is one of the app's languages. On 15 Dec 2026, 540 texts had no
/// Arabic and 3 still showed their English; every text is checked here the
/// way a screen would show it.
void main() {
  // Names, codes and units a screen shows as they are in every language.
  const List<String> sameEverywhere = [
    'Spideli', 'spideli', 'PayPal', 'Stripe', 'Razorpay', 'RazorPay', 'Flutterwave', 'Flutter wave', 'Paystack', 'MercadoPago', 'Mercado Pago', 'Xendit', //
    'Midtrans', 'PayFast', 'Paytm', 'MTN Mobile Money', 'MTN', 'Orange Money', 'MyCoolPay', 'Google Play', 'App Store', 'Google Maps', 'Google', //
    'Waze', 'MAPS.ME', 'Yandex', 'WhatsApp', 'OTP', 'PDF', 'CSV', 'ID', 'FCFA', 'XAF', 'SMS', 'GPS', 'URL', 'QR', 'km', 'KM', 'Km', 'mi', 'iOS', //
    'Android', 'Apple', 'Facebook', 'Instagram', 'Twitter', 'Uber', 'Wi-Fi', 'COD', 'KYC', 'IBAN', 'SWIFT', 'BIC', 'VAT', 'TVA', 'ETA', 'UTC', //
    // App names, example IDs and a time format shown as they are.
    'Google Maps Go', 'Yandex Navigator', 'Yandex Maps', 'Firebase', 'HH:mm', 'acc_GLGeLkU2JUeyDZ', 'GJ05JH9405', //
    // File formats, the PI-SPI payment network, a link's start and the website.
    'JPEG', 'PNG', 'PI-SPI', 'https://', 'spideli.com',
  ];
  final List<String> longestFirst = [...sameEverywhere]..sort((a, b) => b.length.compareTo(a.length));
  // `name@example.com` is an address, not a placeholder.
  final RegExp placeholder = RegExp(r'(?<![\w.])@[A-Za-z_]\w*|%[sd]|\{\{\s*\w+\s*\}\}|\{\w*\}');
  List<String> placeholdersOf(String text) => placeholder.allMatches(text).map((m) => m[0]!.replaceAll(' ', '')).toList()..sort();
  List<String> latinWordsOf(String text) {
    String rest = text.replaceAll(placeholder, ' ');
    for (final String name in longestFirst) {
      rest = rest.replaceAll(name, ' ');
    }
    return RegExp('[A-Za-z]{2,}').allMatches(rest).map((m) => m[0]!).toList();
  }

  test('every English text has its Arabic', () {
    final List<String> missing = enUS.keys.where((key) => !lnAr.containsKey(key)).toList();
    expect(missing, isEmpty, reason: 'Missing from lib/lang/app_ar.dart:\n${missing.join('\n')}');
  });

  test('no Arabic text is still its English: only names, codes and units stay in Latin letters', () {
    final List<String> english = [
      for (final String key in enUS.keys)
        if (lnAr[key] != null && latinWordsOf(lnAr[key]!).isNotEmpty) '$key => ${lnAr[key]}',
    ];
    expect(english, isEmpty, reason: english.join('\n'));
  });

  test('an Arabic text keeps the placeholders of its English', () {
    final List<String> wrong = [
      for (final String key in enUS.keys)
        if (lnAr[key] != null && !listEquals(placeholdersOf(lnAr[key]!), placeholdersOf(enUS[key]!))) '$key => ${lnAr[key]}',
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('no Arabic text shows a backslash on the screen', () {
    final List<String> wrong = lnAr.keys.where((key) => lnAr[key]!.contains(r'\')).toList();
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  testWidgets("Flutter's own words follow the app's language, and Arabic reads right to left", (tester) async {
    late BuildContext page;
    await tester.pumpWidget(GetMaterialApp(
      localizationsDelegates: LocalizationService.flutterDelegates,
      supportedLocales: LocalizationService.locales,
      locale: const Locale('ar'),
      fallbackLocale: LocalizationService.locale,
      translations: LocalizationService(),
      home: Builder(builder: (context) {
        page = context;
        return const SizedBox.shrink();
      }),
    ));
    await tester.pumpAndSettle();
    // The date and time pickers' buttons, months and days.
    expect(MaterialLocalizations.of(page).cancelButtonLabel, 'الإلغاء');
    expect(Directionality.of(page), TextDirection.rtl);
    expect('Cancel'.tr, lnAr['Cancel']);

    // The language screen changes it the way LocalizationService.changeLocale
    // does. Get.updateLocale waits for a frame, which a test draws by pumping.
    Future<void> change(Locale locale) async {
      final Future<void> changed = Get.updateLocale(locale);
      await tester.pumpAndSettle();
      await changed;
    }

    await change(const Locale('fr'));
    expect(MaterialLocalizations.of(page).cancelButtonLabel, 'Annuler');
    expect(Directionality.of(page), TextDirection.ltr);

    await change(const Locale('en'));
    expect(MaterialLocalizations.of(page).cancelButtonLabel, 'Cancel');
    expect(Directionality.of(page), TextDirection.ltr);
  });
}
