import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/add_or_update_service_controller.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/provider_service_model.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/localization_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/add_service/add_or_update_service.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/utils/service_names.dart';

/// A service's end time picked at midnight is saved as "23:59", the last
/// minute of its day, so any start time comes before it. The form told
/// midnight by the picked time's text, "12:00 AM", which only English on a
/// 12-hour phone shows: in French or with 24-hour time it reads "00:00", in
/// Arabic with its own words, and "00:00" was saved; every start time was then
/// refused as later than the end ("Please enter valid time").
void main() {
  const IconData startField = Icons.play_circle_outline_rounded;
  const IconData endField = Icons.stop_circle_outlined;
  const TimeOfDay midnight = TimeOfDay(hour: 0, minute: 0);
  const TimeOfDay nine = TimeOfDay(hour: 9, minute: 0);
  const Locale english = Locale('en', 'US');
  const Locale french = Locale('fr');
  const Locale arabic = Locale('ar');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FireStoreUtils.firestore = FakeFirebaseFirestore();
    ServiceNames.reset();
    MyAppState.currentUser = null;
    // The form's price field shows it.
    currencyData = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
    EasyLoading.instance.animationDuration = Duration.zero;
  });

  tearDown(() => currencyData = null);

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The app in [locale] on a phone whose clock shows 24-hour time when
  /// [use24Hour], opened on the add-service form, or on the edit form of
  /// [saved].
  Future<AddOrUpdateServiceController> openForm(WidgetTester tester, Locale locale, {required bool use24Hour, ProviderServiceModel? saved}) async {
    // The clock format first: the app reads it again when the size changes.
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = use24Hour;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    addTearDown(Get.reset);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => DarkThemeProvider(),
      child: GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        localizationsDelegates: LocalizationService.flutterDelegates,
        supportedLocales: LocalizationService.locales,
        locale: locale,
        fallbackLocale: LocalizationService.locale,
        translations: LocalizationService(),
        builder: EasyLoading.init(),
        home: saved == null ? const AddOrUpdateServiceScreen() : const Scaffold(),
      ),
    ));
    await settle(tester);
    if (saved != null) {
      Get.to(() => const AddOrUpdateServiceScreen(), arguments: {'providerModel': saved});
      await settle(tester);
    }
    expect(tester.takeException(), isNull);
    expect(MediaQuery.alwaysUse24HourFormatOf(tester.element(find.byType(AddOrUpdateServiceScreen))), use24Hour, reason: "the phone's clock setting reaches the form");
    return Get.find<AddOrUpdateServiceController>();
  }

  /// Picks [time] in the field with [icon], typed in the time picker's
  /// keyboard mode as a provider can.
  Future<void> pick(WidgetTester tester, IconData icon, TimeOfDay time) async {
    final Finder field = find.byIcon(icon);
    await tester.ensureVisible(field);
    await settle(tester);
    await tester.tap(field);
    await settle(tester);
    final Finder dialog = find.byType(TimePickerDialog);
    expect(dialog, findsOneWidget);
    await tester.tap(find.descendant(of: dialog, matching: find.byIcon(Icons.keyboard_outlined)));
    await settle(tester);
    final BuildContext context = tester.element(dialog);
    final MaterialLocalizations words = MaterialLocalizations.of(context);
    final String hour;
    if (MediaQuery.alwaysUse24HourFormatOf(context)) {
      hour = '${time.hour}'.padLeft(2, '0');
    } else {
      // On a 12-hour phone: the morning or the afternoon, then 12, 1 ... 11.
      await tester.tap(find.descendant(of: dialog, matching: find.text(time.period == DayPeriod.am ? words.anteMeridiemAbbreviation : words.postMeridiemAbbreviation)));
      await settle(tester);
      hour = '${time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod}';
    }
    final Finder fields = find.descendant(of: dialog, matching: find.byType(TextField));
    await tester.enterText(fields.first, hour);
    await tester.enterText(fields.last, '${time.minute}'.padLeft(2, '0'));
    await tester.tap(find.descendant(of: dialog, matching: find.text(words.okButtonLabel)));
    await settle(tester);
    expect(dialog, findsNothing);
    expect(tester.takeException(), isNull);
  }

  group('an end at midnight is saved as 23:59', () {
    Future<void> endsAtMidnight(WidgetTester tester, Locale locale, {required bool use24Hour}) async {
      final AddOrUpdateServiceController form = await openForm(tester, locale, use24Hour: use24Hour);
      await pick(tester, endField, midnight);
      expect(form.endTime!.value, '23:59');
      expect(find.text('23:59'), findsOneWidget);
      // So a start time is then taken, not refused as later than the end.
      await pick(tester, startField, nine);
      expect(form.startTime!.value, '09:00');
      expect(form.endTime!.value, '23:59');
    }

    testWidgets('in English on a 12-hour phone, as before ("12:00 AM")', (tester) async {
      await endsAtMidnight(tester, english, use24Hour: false);
    });

    testWidgets('on a phone set to 24-hour time ("00:00")', (tester) async {
      await endsAtMidnight(tester, english, use24Hour: true);
    });

    testWidgets('in French ("00:00")', (tester) async {
      await endsAtMidnight(tester, french, use24Hour: true);
    });

    testWidgets('in Arabic, whose 12-hour text has its own words', (tester) async {
      await endsAtMidnight(tester, arabic, use24Hour: false);
    });

    for (final (String name, Locale locale, bool use24Hour) in [
      ('after a start at 09:00, in French', french, true),
      ('after a start at 09:00, in English on a 12-hour phone', english, false),
      ('after a start at 09:00, in Arabic', arabic, false),
    ]) {
      testWidgets(name, (tester) async {
        // Midnight is compared as 23:59, so it is not refused as before the start.
        final AddOrUpdateServiceController form = await openForm(tester, locale, use24Hour: use24Hour);
        await pick(tester, startField, nine);
        expect(form.startTime!.value, '09:00');
        await pick(tester, endField, midnight);
        expect(form.endTime!.value, '23:59');
        // An end that is really before the start is still refused.
        await pick(tester, endField, const TimeOfDay(hour: 8, minute: 0));
        expect(form.endTime!.value, '');
      });
    }

    testWidgets('after a start at 00:00 (the end is checked against the start first)', (tester) async {
      final AddOrUpdateServiceController form = await openForm(tester, french, use24Hour: true);
      await pick(tester, startField, midnight);
      expect(form.startTime!.value, '00:00');
      await pick(tester, endField, midnight);
      expect(form.endTime!.value, '23:59');
    });
  });

  group('any other end time is saved as picked', () {
    for (final (String name, Locale locale, bool use24Hour) in [
      ('in English on a 12-hour phone', english, false),
      ('on a phone set to 24-hour time', english, true),
      ('in French', french, true),
      ('in Arabic', arabic, false),
    ]) {
      testWidgets(name, (tester) async {
        final AddOrUpdateServiceController form = await openForm(tester, locale, use24Hour: use24Hour);
        await pick(tester, endField, const TimeOfDay(hour: 0, minute: 30));
        expect(form.endTime!.value, '00:30', reason: 'only midnight itself is the end of the day');
        await pick(tester, endField, const TimeOfDay(hour: 18, minute: 30));
        expect(form.endTime!.value, '18:30');
        await pick(tester, startField, nine);
        await pick(tester, endField, const TimeOfDay(hour: 12, minute: 0));
        expect(form.endTime!.value, '12:00', reason: 'noon is not midnight');
      });
    }
  });

  testWidgets('a service saved before shows its times as saved, "00:00" included, until one is picked again', (tester) async {
    final AddOrUpdateServiceController form = await openForm(tester, french, use24Hour: true, saved: ProviderServiceModel(id: 's1', title: 'Plomberie', startTime: '00:00', endTime: '00:00'));
    expect(form.startTime!.value, '00:00');
    expect(form.endTime!.value, '00:00');
    await pick(tester, endField, midnight);
    expect(form.endTime!.value, '23:59');
    expect(form.startTime!.value, '00:00');
  });
}
