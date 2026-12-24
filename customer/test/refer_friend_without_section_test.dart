import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/refer_friend_screen/refer_friend_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart' show CollectionReference, FirebaseException;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Client point 72: Spideli Finance > Profile > Share Spideli > Refer a
/// Friend was an empty grey page. Finance opens no service, and the page read
/// the open service's referral reward with `!` while it was built ("Null check
/// operator used on a null value"; Flutter's grey error box in a release
/// build). Opened with no service, the page now shows the reward of every
/// service (ReferralReward) and the customer's code, made when the account has
/// none (FireStoreUtils.ensureOwnReferral).
void main() {
  late FakeFirebaseFirestore db;

  /// Only `sections` can be read: `referral/{uid}` is refused, as by closed rules.
  const String referralRefused = '''service cloud.firestore {
  match /databases/{database}/documents {
    match /sections/{id} {
      allow read, write;
    }
  }
}''';

  Future<void> section(String id, String flag, String amount, {List<String>? regionIds}) => db.collection('sections').doc(id).set({
        'id': id,
        'name': id,
        'serviceTypeFlag': flag,
        'referralAmount': amount,
        'isActive': true,
        'regionIds': ?regionIds,
      });

  Future<void> referral(String code) => db.collection('referral').doc('cust1').set({'id': 'cust1', 'referralCode': code, 'referralBy': ''});

  /// The service the customer opened before going to Spideli Finance: the
  /// page used to show its amount (or to break on it).
  SectionModel visited(String amount) => SectionModel(id: 'grocery', name: 'Grocery', serviceTypeFlag: 'delivery-service', referralAmount: amount, isActive: true);

  Future<void> frames(WidgetTester tester, [int n = 12]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), home: page));
    await frames(tester);
  }

  DsIconButton copyButton(WidgetTester tester) => tester.widget<DsIconButton>(find.byWidgetPredicate((w) => w is DsIconButton && w.icon == Icons.copy_rounded));
  DsButton shareButton(WidgetTester tester) => tester.widget<DsButton>(find.widgetWithText(DsButton, 'Share Code'));

  /// The texts the phone's share sheet receives.
  List<String?> shareSheet(WidgetTester tester) {
    const MethodChannel channel = MethodChannel('dev.fluttercommunity.plus/share');
    final List<String?> shared = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      shared.add((call.arguments as Map<Object?, Object?>)['text'] as String?);
      return 'dev.fluttercommunity.plus/share/success';
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    return shared;
  }

  Future<void> tapShare(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Share Code'));
    await tester.pump();
    await tester.tap(find.text('Share Code'));
    await frames(tester, 3);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    RegionService.seedForTest();
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    FireStoreUtils.signedInUid = () => 'cust1';
    Constant.currencyModel = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
    // A fresh start: Spideli Finance never chooses a service.
    Constant.sectionConstantModel = null;
  });
  tearDown(Get.reset);

  group('opened from Spideli Finance, where no service is chosen', () {
    testWidgets('the page opens, with the reward every service pays and the code', (tester) async {
      await referral('482913');
      await section('food', 'delivery-service', '500');
      await section('cab', 'cab-service', '500');
      // Finance's own section pays no referral.
      await section('finance', 'finance-service', '5000');

      await open(tester, const ReferFriendScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('500 FCFA Each🎉'), findsOneWidget);
      expect(find.textContaining('Up to'), findsNothing);
      expect(find.text('Invite your friends to sign up with Spideli using your code, and you’ll earn 500 FCFA after their first successful order! 💸🍔'), findsOneWidget);
      expect(find.text('482913'), findsOneWidget);
      expect(copyButton(tester).onPressed, isNotNull);
      expect(shareButton(tester).onPressed, isNotNull);
    });

    testWidgets('services paying different amounts: up to the highest, never the last service visited', (tester) async {
      Constant.sectionConstantModel = visited('300');
      await referral('482913');
      await section('food', 'delivery-service', '500');
      await section('cab', 'cab-service', '1000');
      await section('parcel', 'parcel_delivery', '0');
      await section('rental', 'rental-service', '500 FCFA');
      await section('finance', 'finance-service', '5000');

      await open(tester, const ReferFriendScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('Up to 1000 FCFA Each🎉'), findsOneWidget);
      expect(find.text('Invite your friends to sign up with Spideli using your code, and you’ll earn up to 1000 FCFA after their first successful order! 💸🍔'), findsOneWidget);
      expect(find.textContaining('300'), findsNothing);
    });

    testWidgets('an amount typed with its currency counts as 0 and does not break the page', (tester) async {
      // The cab service was opened just before; its amount reads "500 FCFA".
      Constant.sectionConstantModel = SectionModel(id: 'cab', name: 'Cab', serviceTypeFlag: 'cab-service', referralAmount: '500 FCFA', isActive: true);
      await referral('482913');
      await section('cab', 'cab-service', '500 FCFA');

      await open(tester, const ReferFriendScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('0 FCFA Each🎉'), findsOneWidget);
      expect(find.text('482913'), findsOneWidget);
    });

    testWidgets("the services and the currency of the customer's region", (tester) async {
      RegionService.seedForTest(
        regions: [RegionModel(id: 'cm', name: 'Cameroon', countryCode: 'CM', currencyId: 'xaf'), RegionModel(id: 'in', name: 'India', countryCode: 'IN', currencyId: 'inr')],
        currencies: {'xaf': CurrencyModel(id: 'xaf', symbol: 'FCFA', decimal: 0, symbolatright: true), 'inr': CurrencyModel(id: 'inr', symbol: '₹', decimal: 2)},
      );
      await Preferences.setString(RegionService.selectedRegionKey, 'cm');
      // The global currency is not the region's.
      Constant.currencyModel = CurrencyModel(symbol: '\$', decimal: 2);
      await referral('482913');
      await section('food', 'delivery-service', '500', regionIds: ['cm']);
      await section('cab', 'cab-service', '500');
      // Offered in India only: not a reward a friend here can earn.
      await section('india', 'delivery-service', '9000', regionIds: ['in']);

      await open(tester, const ReferFriendScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('500 FCFA Each🎉'), findsOneWidget);
    });

    testWidgets('no currency known yet: the amount without a symbol', (tester) async {
      // Set, so that only the missing currency is in the way.
      Constant.sectionConstantModel = visited('500');
      Constant.currencyModel = null;
      await referral('482913');
      await section('food', 'delivery-service', '500');

      await open(tester, const ReferFriendScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('500 Each🎉'), findsOneWidget);
    });

    testWidgets('Share sends the code and the reward', (tester) async {
      await referral('482913');
      await section('food', 'delivery-service', '500');
      await section('cab', 'cab-service', '1000');
      final List<String?> shared = shareSheet(tester);

      await open(tester, const ReferFriendScreen());
      expect(tester.takeException(), isNull);
      await tapShare(tester);

      expect(shared, [
        'Hey there, thanks for choosing Spideli. Hope you love our product. If you do, share it with your friends using code 482913 and get up to 1000 FCFA when the order is completed.',
      ]);
    });

    testWidgets('the services cannot be read: the code still shows, with the reward 0', (tester) async {
      db = _SectionsRefused();
      FireStoreUtils.fireStore = db;
      await referral('482913');

      await open(tester, const ReferFriendScreen());

      expect(tester.takeException(), isNull);
      // The code and the reward load together: a failed read of one keeps the other.
      expect(find.text('482913'), findsOneWidget);
      expect(copyButton(tester).onPressed, isNotNull);
      expect(find.text('0 FCFA Each🎉'), findsOneWidget);
    });
  });

  group('opened from a service (its Profile tab)', () {
    testWidgets("that service's own amount, as before", (tester) async {
      await referral('482913');
      // The other services pay other amounts: not shown here.
      await section('food', 'delivery-service', '500');
      await section('cab', 'cab-service', '1000');
      final List<String?> shared = shareSheet(tester);

      await open(tester, ReferFriendScreen(section: SectionModel(id: 'parcel', name: 'Parcel', serviceTypeFlag: 'parcel_delivery', referralAmount: '700', isActive: true)));

      expect(tester.takeException(), isNull);
      expect(find.text('700 FCFA Each🎉'), findsOneWidget);
      expect(find.textContaining('Up to'), findsNothing);
      expect(find.text('Invite your friends to sign up with Spideli using your code, and you’ll earn 700 FCFA after their first successful order! 💸🍔'), findsOneWidget);
      await tapShare(tester);
      expect(shared, [
        'Hey there, thanks for choosing Spideli. Hope you love our product. If you do, share it with your friends using code 482913 and get 700 FCFA when the order is completed.',
      ]);
    });

    testWidgets('an amount typed with its currency shows 0 instead of breaking the page', (tester) async {
      await referral('482913');

      await open(tester, ReferFriendScreen(section: SectionModel(id: 'cab', name: 'Cab', serviceTypeFlag: 'cab-service', referralAmount: '500 FCFA', isActive: true)));

      expect(tester.takeException(), isNull);
      expect(find.text('0 FCFA Each🎉'), findsOneWidget);
      expect(find.text('482913'), findsOneWidget);
    });
  });

  group('the referral code', () {
    testWidgets('an account without one gets one, the same on the next visit', (tester) async {
      // Set, so that only the missing code is in the way.
      Constant.sectionConstantModel = visited('500');
      await section('food', 'delivery-service', '500');

      await open(tester, const ReferFriendScreen());

      expect(tester.takeException(), isNull);
      final Map<String, dynamic>? saved = (await db.collection('referral').doc('cust1').get()).data();
      expect(saved, isNotNull, reason: 'referral/cust1 is made, as the sign-up makes it');
      expect(saved!['id'], 'cust1');
      expect(saved['referralBy'], '');
      final String code = saved['referralCode'] as String;
      expect(code, matches(RegExp(r'^[1-9]\d{5}$')));
      expect(find.text(code), findsOneWidget);
      expect(find.text('null'), findsNothing);
      expect(copyButton(tester).onPressed, isNotNull);
      expect(shareButton(tester).onPressed, isNotNull);

      // Back to the page later: the same code, nothing rewritten.
      Get.to(() => const ReferFriendScreen());
      await frames(tester);
      expect(tester.takeException(), isNull);
      expect(find.text(code), findsOneWidget);
      expect((await db.collection('referral').doc('cust1').get()).data(), saved);
    });

    testWidgets('a code that cannot be read shows "-", with nothing to copy or share', (tester) async {
      db = FakeFirebaseFirestore(securityRules: referralRefused);
      FireStoreUtils.fireStore = db;
      // Set, so that only the unreadable code is in the way.
      Constant.sectionConstantModel = visited('500');
      await section('food', 'delivery-service', '500');

      await open(tester, const ReferFriendScreen());

      expect(tester.takeException(), isNull);
      expect(find.text('-'), findsOneWidget);
      expect(find.text('null'), findsNothing);
      expect(copyButton(tester).onPressed, isNull);
      expect(shareButton(tester).onPressed, isNull);
      // The reward is still shown.
      expect(find.text('500 FCFA Each🎉'), findsOneWidget);
    });
  });

  group('in French and in Arabic (right to left), light and dark', () {
    // The client's languages: the reward line, the sentence and the shared
    // text, with nothing cut off on a small phone with large text.
    const String invite = 'Invite your friends to sign up with Spideli using your code, and you’ll earn up to @amount after their first successful order! 💸🍔';
    const String share = 'Hey there, thanks for choosing Spideli. Hope you love our product. If you do, share it with your friends using code @code and get up to @amount when the order is completed.';

    for (final (String name, Locale locale, Map<String, String> words, String upTo) in [
      ('French', const Locale('fr', 'FR'), frFR, "jusqu'à"),
      ('Arabic', const Locale('ar', 'AR'), arAR, 'ما يصل إلى'),
    ]) {
      for (final bool dark in [false, true]) {
        testWidgets('$name, ${dark ? 'dark' : 'light'}, 320 dp with text 1.3: up to the highest, nothing cut off', (tester) async {
          await referral('482913');
          await section('food', 'delivery-service', '500');
          await section('cab', 'cab-service', '1000');
          final List<String?> shared = shareSheet(tester);
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(GetMaterialApp(
            theme: DsTheme.light(),
            darkTheme: DsTheme.dark(),
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
            locale: locale,
            builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)), child: child!),
            home: const ReferFriendScreen(),
          ));
          await frames(tester);

          // No overflow either.
          expect(tester.takeException(), isNull);
          expect(Directionality.of(tester.element(find.text('482913'))), locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr);
          // The copy button says what it does ("Copier"), not "Copié" before
          // anything was copied (23 Dec 2026).
          expect(copyButton(tester).semanticLabel, words['Copy']);
          expect(copyButton(tester).semanticLabel, isNot(words['Copied']));
          expect(find.text('${words['Up to']} 1000 FCFA ${words['Each🎉']}'), findsOneWidget);
          expect(words[invite], contains(upTo));
          expect(find.text(words[invite]!.replaceAll('@amount', '1000 FCFA')), findsOneWidget);

          await tester.ensureVisible(find.text(words['Share Code']!));
          await tester.pump();
          await tester.tap(find.text(words['Share Code']!));
          await frames(tester, 3);
          expect(shared, [words[share]!.replaceAll('@code', '482913').replaceAll('@amount', '1000 FCFA')]);
        });
      }
    }
  });
}

/// A Firestore whose `sections` cannot be read (refused, or offline with
/// nothing cached); the other collections work. The fake's security rules are
/// not applied to queries, so a rule cannot refuse `sections` here.
class _SectionsRefused extends FakeFirebaseFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    if (path == 'sections') throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
    return super.collection(path);
  }
}
