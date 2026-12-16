import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/app/special_discount_screen/special_discount_screen.dart';
import 'package:vendor/app/working_hours_screen/working_hours_screen.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/special_discount_controller.dart';
import 'package:vendor/controller/working_hours_controller.dart';
import 'package:vendor/main.dart' show appLocalizationsDelegates;
import 'package:vendor/models/user_model.dart';
import 'package:vendor/service/localization_service.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/fire_store_utils.dart';

const List<String> _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// A slot that ends at midnight is saved as ending at 23:59, the end of the
/// day: a slot from 00:00 to 00:00 would be empty. Midnight was recognised by
/// its shown text, "12:00 AM", which only an English 12-hour phone shows: in
/// French, in Arabic or with the 24-hour setting the slot was saved as ending
/// at 00:00. It is now recognised by the time itself, in the working hours
/// and in the special discounts.
void main() {
  late FakeFirebaseFirestore db;

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    Constant.userModel = UserModel(id: 'u1', vendorID: 'v1');
    // The country picker's words (an asset) are read again in each test: a
    // read cached by an earlier test never finishes in the next one.
    rootBundle.clear();
  });

  tearDown(() {
    Get.reset();
    Constant.userModel = null;
  });

  /// [screen], open in [locale] on the store its controller has read (put
  /// first, so the loading skeleton is not what is drawn).
  Future<void> open(WidgetTester tester, Widget screen, {required Locale locale, bool use24h = false}) async {
    await tester.pump();
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The app's own localizations: Flutter's time picker and times in its
    // language.
    await tester.pumpWidget(GetMaterialApp(
      theme: DsTheme.light(),
      locale: locale,
      supportedLocales: LocalizationService.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: use24h), child: child!),
      home: screen,
    ));
    // The country picker's words load from an asset before the page shows.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
  }

  /// Opens the end time showing [shown] and confirms the time picker on the
  /// time it opens with, the slot's own.
  Future<void> confirmEnd(WidgetTester tester, String shown) async {
    await tester.ensureVisible(find.text(shown));
    await tester.tap(find.text(shown));
    await tester.pumpAndSettle();
    final Finder dialog = find.byType(TimePickerDialog);
    expect(dialog, findsOneWidget);
    final String ok = MaterialLocalizations.of(tester.element(dialog)).okButtonLabel;
    await tester.tap(find.descendant(of: dialog, matching: find.byWidgetPredicate((w) => w is Text && w.data?.toUpperCase() == ok.toUpperCase())));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  }

  group('working hours', () {
    Future<String?> endAfterConfirming(WidgetTester tester, {required String to, required Locale locale, bool use24h = false}) async {
      await db.doc('vendors/v1').set({
        'id': 'v1',
        'title': 'Store',
        'workingHours': [
          for (final String day in _days)
            {
              'day': day,
              'timeslot': [
                if (day == 'Monday') {'from': '', 'to': to},
              ],
            },
        ],
      });
      final WorkingHoursController controller = Get.put(WorkingHoursController());
      await open(tester, const WorkingHoursScreen(), locale: locale, use24h: use24h);
      expect(controller.isLoading.value, isFalse);
      await confirmEnd(tester, to);
      return controller.workingHours.first.timeslot!.first.to;
    }

    testWidgets('midnight in French ends the day at 23:59 (it was 00:00: an empty slot)', (tester) async {
      expect(await endAfterConfirming(tester, to: '00:00', locale: const Locale('fr')), '23:59');
    });

    testWidgets('midnight in Arabic, and in English with the 24-hour setting', (tester) async {
      expect(await endAfterConfirming(tester, to: '00:00', locale: const Locale('ar')), '23:59');
      await tester.pumpWidget(const SizedBox());
      Get.reset();
      rootBundle.clear();
      expect(await endAfterConfirming(tester, to: '00:00', locale: const Locale('en'), use24h: true), '23:59');
    });

    testWidgets('midnight on an English 12-hour phone, as before', (tester) async {
      expect(await endAfterConfirming(tester, to: '00:00', locale: const Locale('en')), '23:59');
    });

    testWidgets('any other end time is kept as it is', (tester) async {
      expect(await endAfterConfirming(tester, to: '18:30', locale: const Locale('fr')), '18:30');
    });
  });

  group('special discounts', () {
    Future<String?> endAfterConfirming(WidgetTester tester, {required String to, required Locale locale, bool use24h = false}) async {
      await db.doc('vendors/v1').set({
        'id': 'v1',
        'title': 'Store',
        'specialDiscountEnable': true,
        'specialDiscount': [
          for (final String day in _days)
            {
              'day': day,
              'timeslot': [
                if (day == 'Monday') {'from': '', 'to': to, 'discount': '10', 'type': 'percentage', 'discount_type': 'delivery'},
              ],
            },
        ],
      });
      final SpecialDiscountController controller = Get.put(SpecialDiscountController());
      await open(tester, const SpecialDiscountScreen(), locale: locale, use24h: use24h);
      expect(controller.isLoading.value, isFalse);
      await confirmEnd(tester, to);
      return controller.specialDiscount.first.timeslot!.first.to;
    }

    testWidgets('midnight in French ends the day at 23:59 (it was 00:00: an empty slot)', (tester) async {
      expect(await endAfterConfirming(tester, to: '00:00', locale: const Locale('fr')), '23:59');
    });

    testWidgets('midnight in English with the 24-hour setting', (tester) async {
      expect(await endAfterConfirming(tester, to: '00:00', locale: const Locale('en'), use24h: true), '23:59');
    });

    testWidgets('midnight on an English 12-hour phone, as before', (tester) async {
      expect(await endAfterConfirming(tester, to: '00:00', locale: const Locale('en')), '23:59');
    });

    testWidgets('any other end time is kept as it is', (tester) async {
      expect(await endAfterConfirming(tester, to: '18:30', locale: const Locale('fr')), '18:30');
    });
  });
}
