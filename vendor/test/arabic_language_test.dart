import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Arabic is one of the app's languages. On 23 Dec 2026, 344 texts had no
/// Arabic; every text is checked here the way a screen would show it.
void main() {
  // Names, codes and units a screen shows as they are in every language.
  const List<String> sameEverywhere = [
    'Spideli Store', 'Spideli', 'spideli', 'PayPal', 'Stripe', 'Razorpay', 'RazorPay', 'Flutterwave', 'Flutter wave', 'Paystack', 'MercadoPago', 'Mercado Pago', 'Xendit', //
    'Midtrans', 'PayFast', 'Paytm', 'MTN Mobile Money', 'MTN', 'Orange Money', 'MyCoolPay', 'Google Play', 'App Store', 'Google Maps', 'Google', //
    'Waze', 'MAPS.ME', 'Yandex', 'WhatsApp', 'OTP', 'PDF', 'CSV', 'ID', 'FCFA', 'XAF', 'SMS', 'GPS', 'URL', 'QR', 'km', 'KM', 'Km', 'mi', 'iOS', //
    'Android', 'Apple', 'Facebook', 'Instagram', 'Twitter', 'Uber', 'Wi-Fi', 'COD', 'KYC', 'IBAN', 'SWIFT', 'BIC', 'VAT', 'TVA', 'ETA', 'UTC', //
    // App names, example IDs and a time format shown as they are.
    'Google Maps Go', 'Yandex Navigator', 'Yandex Maps', 'Firebase', 'HH:mm', 'acc_GLGeLkU2JUeyDZ', 'GJ05JH9405', //
    // File formats, the PI-SPI payment network, a link's start and the website.
    'JPEG', 'PNG', 'PI-SPI', 'https://', 'spideli.com',
    // The Store's file formats and sizes, the older Foodie brand, date patterns and a sample tax number.
    'JPG', 'GIF', 'WEBP', 'WebM', 'MP4', 'ZIP', 'jpg', 'jpeg', 'png', 'gif', 'zip', 'pdf', 'MB', 'Foodie Restaurant', 'Foodie', //
    'MMM d, yyyy hh:mm aa', 'EEE dd MMMM , HH:mm a', 'MMM dd,yyyy', 'hh:mm a', 'xxxxxxxxxxxxx',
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
}
