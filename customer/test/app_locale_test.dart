// The app's language reaches dates and Flutter's own widgets: a French app
// showed "14 Dec 2026" and a date picker saying "Select date" and "Cancel"
// (phone test, 7 Dec 2026).
import 'package:customer/main.dart' show appLocalizationsDelegates;
import 'package:customer/service/localization_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

void main() {
  setUpAll(() => initializeDateFormatting());
  tearDown(() => Intl.defaultLocale = null);

  test('dates follow the app language', () {
    LocalizationService.followInIntl(const Locale('fr'));
    expect(DateFormat('dd MMM yyyy').format(DateTime(2026, 12, 14)), '14 déc. 2026');
    expect(DateFormat('EEEE d MMMM').format(DateTime(2026, 12, 7)), 'lundi 7 décembre');
    LocalizationService.followInIntl(const Locale('en'));
    expect(DateFormat('dd MMM yyyy').format(DateTime(2026, 12, 14)), '14 Dec 2026');
  });

  test('opening hours still compare English day names in French', () {
    LocalizationService.followInIntl(const Locale('fr'));
    // Stores' workingHours[].day is English; the checks pin en_US.
    expect(DateFormat('EEEE', 'en_US').format(DateTime(2026, 12, 7)), 'Monday');
    expect(DateFormat('hh:mm a', 'en_US').parse('06:00 PM').hour, 18);
  });

  test('a language intl has no data for stays English', () {
    LocalizationService.followInIntl(const Locale('xx'));
    expect(Intl.defaultLocale, 'en');
  });

  test('supported locales: English first, then every language with words', () {
    final List<String> codes = [for (final l in LocalizationService.supportedLocales) l.languageCode];
    expect(codes.first, 'en');
    expect(codes, containsAll(['en', 'fr', 'ar']));
    expect(codes.toSet().length, codes.length);
  });

  testWidgets('the date picker speaks French in a French app', (tester) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('fr'),
      supportedLocales: LocalizationService.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDatePicker(context: context, initialDate: DateTime(2026, 12, 14), firstDate: DateTime(2026), lastDate: DateTime(2027)),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Annuler'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
  });
}
