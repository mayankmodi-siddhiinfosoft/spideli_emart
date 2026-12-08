// F34 (APP-SPEC-F34-KYC-DOCUMENT-TYPES): the admin adds KYC document types
// with names in English, French and Arabic. The app offers what the region's
// levels ask for, names each type in the customer's language, asks for its
// sides, and stores its code.
import 'dart:io';

import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/kyc_screen.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_kyc_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _home = 'yaounde';

const Map<String, String> _licence = {'en': 'Driving licence', 'fr': 'Permis de conduire', 'ar': 'رخصة القيادة'};

/// `finance_settings/yaounde_kyc` as the panel saves it since F34 (spec 2 and
/// 5.1): "Driving licence" added with both sides, in the first requirement of
/// the level "full". The selfie has no names: not saved since F34.
Map<String, dynamic> _kyc({Map<String, dynamic> licence = _licence, Map<String, dynamic>? passport}) => {
  'regionId': _home,
  'module': 'kyc',
  'documentTypes': {
    'national_id': {
      'sides': ['front', 'back'],
      'names': {'en': 'National ID card', 'fr': "Carte nationale d'identité", 'ar': 'بطاقة الهوية الوطنية'},
    },
    'passport': {
      'sides': ['front'],
      'names': passport ?? {'en': 'Passport', 'fr': 'Passeport', 'ar': 'جواز السفر'},
    },
    'driving_licence': {
      'sides': ['front', 'back'],
      'names': licence,
    },
    'selfie': {
      'sides': ['front'],
    },
  },
  'levels': {
    'full': {
      'accountTypes': ['individual'],
      'requiredDocuments': [
        {
          'anyOf': ['national_id', 'passport', 'driving_licence'],
        },
        {
          'anyOf': ['selfie'],
        },
      ],
    },
  },
  'allowedContentTypes': ['image/jpeg', 'image/png'],
  'maxFileBytes': 10 * 1024 * 1024,
};

void main() {
  group('the region\'s document types', () {
    test('a type the admin added: its sides, its names, and the levels that ask for it', () {
      final KycSettings settings = KycSettings.parse(_kyc())!;
      expect(settings.documentSides['driving_licence'], ['front', 'back']);
      expect(settings.levels['full']!.requiredDocuments.first, ['national_id', 'passport', 'driving_licence']);
      expect(settings.documentName('driving_licence', 'fr'), 'Permis de conduire');
      expect(settings.documentName('driving_licence', 'en'), 'Driving licence');
      expect(settings.documentName('driving_licence', 'ar'), 'رخصة القيادة');
      expect(settings.documentName('national_id', 'fr'), "Carte nationale d'identité");
    });

    test('renamed: the code stays, the new name shows', () {
      final KycSettings settings = KycSettings.parse(_kyc(licence: {'en': 'Driver licence', 'fr': 'Permis de conduire (B)'}))!;
      expect(settings.documentSides.containsKey('driving_licence'), isTrue);
      expect(settings.documentName('driving_licence', 'en'), 'Driver licence');
      expect(settings.documentName('driving_licence', 'fr'), 'Permis de conduire (B)');
    });

    test('a name missing in the language: the English one', () {
      final KycSettings settings = KycSettings.parse(_kyc(licence: {'en': 'Driving licence', 'fr': '  '}))!;
      expect(settings.documentName('driving_licence', 'fr'), 'Driving licence');
      expect(settings.documentName('driving_licence', 'ar'), 'Driving licence');
    });

    test('no names (a region not saved since F34): the built-in names of the five first types', () {
      final KycSettings settings = KycSettings.parse(_kyc(passport: const {}))!;
      expect(settings.documentName('selfie', 'en'), 'Selfie');
      expect(settings.documentName('selfie', 'fr'), 'Selfie');
      expect(settings.documentName('selfie', 'ar'), 'صورة شخصية');
      expect(settings.documentName('passport', 'fr'), 'Passeport');
      expect(settings.documentName('passport', 'de'), 'Passport', reason: 'a language the table does not have: English');
      expect(KycDocumentNames.of('proof_of_address', 'fr', null), 'Justificatif de domicile');
      expect(KycDocumentNames.of('proof_of_address', 'ar', null), 'إثبات العنوان');
      expect(KycDocumentNames.of('business_registration', 'en', null), 'Business registration');
      expect(KycDocumentNames.of('business_registration', 'fr', null), 'Registre du commerce');
      expect(KycDocumentNames.of('business_registration', 'ar', null), 'السجل التجاري');
      expect(KycDocumentNames.of('national_id', 'ar', null), 'بطاقة الهوية الوطنية');
    });

    test('nor a name nor a known type: the code as words, never the code', () {
      final KycSettings settings = KycSettings.parse(_kyc(licence: const {}))!;
      expect(settings.documentName('driving_licence', 'fr'), 'Driving licence');
      expect(KycDocumentNames.of('utility_bill', 'en', null), 'Utility bill');
      expect(KycDocumentNames.of('', 'en', null), '-');
    });

    test('names that are not text are left out; the settings still read', () {
      final Map<String, dynamic> raw = _kyc();
      (raw['documentTypes'] as Map)['driving_licence'] = {
        'sides': ['front', 'back'],
        'names': {'en': 7, 'fr': null, 'ar': 'رخصة القيادة'},
      };
      (raw['documentTypes'] as Map)['passport'] = {
        'sides': ['front'],
        'names': 'Passport',
      };
      final KycSettings settings = KycSettings.parse(raw)!;
      expect(settings.documentName('driving_licence', 'ar'), 'رخصة القيادة');
      expect(settings.documentName('driving_licence', 'fr'), 'Driving licence');
      expect(settings.documentName('passport', 'fr'), 'Passeport');
    });

    test('a name saved HTML-escaped reads as typed', () {
      final KycSettings settings = KycSettings.parse(_kyc(licence: {'en': 'R&amp;D licence', 'fr': 'Permis d&#39;exercer'}))!;
      expect(settings.documentName('driving_licence', 'en'), 'R&D licence');
      expect(settings.documentName('driving_licence', 'fr'), "Permis d'exercer");
    });

    test('the code is what the application stores: its documents, their file and the requirement they meet', () {
      final KycSettings settings = KycSettings.parse(_kyc())!;
      final writes = KycWrites.registerDocument(
        documentId: 'a1_driving_licence_back_1',
        applicationId: 'a1',
        uid: 'me',
        type: 'driving_licence',
        side: 'back',
        storagePath: KycWrites.storagePath('me', 'a1', 'driving_licence', 'back', 1),
        contentType: 'image/jpeg',
        size: 1000,
        revision: 1,
      );
      expect(writes.first.data['type'], 'driving_licence');
      expect(writes.first.data['storagePath'], 'kyc/me/a1/driving_licence-back-1.jpg');
      const List<KycDocumentRef> front = [KycDocumentRef('driving_licence', 'front', 'uploaded'), KycDocumentRef('selfie', 'front', 'uploaded')];
      expect(settings.missingGroups('full', front), [
        ['national_id', 'passport', 'driving_licence'],
      ], reason: 'its back is missing');
      expect(settings.missingGroups('full', [...front, const KycDocumentRef('driving_licence', 'back', 'uploaded')]), isEmpty);
    });

    test('the screen has no list of its own', () {
      final String screen = File('lib/screen_ui/finance/kyc_screen.dart').readAsStringSync();
      for (final String code in const ['national_id', 'passport', 'proof_of_address', 'business_registration', 'documentType(']) {
        expect(screen.contains(code), isFalse, reason: code);
      }
    });

    test('Front and Back of a document in English, French and Arabic', () {
      expect((enUS['Front'], frFR['Front'], arAR['Front']), ('Front', 'Recto', 'الوجه الأمامي'));
      expect((enUS['kyc_side_back'], frFR['kyc_side_back'], arAR['kyc_side_back']), ('Back', 'Verso', 'الوجه الخلفي'));
    });
  });

  group('the identity verification screen', () {
    late FakeFirebaseFirestore db;

    Widget host(Locale locale) => GetMaterialApp(
      theme: DsTheme.light(),
      translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
      locale: locale,
      builder: EasyLoading.init(),
      home: const KycScreen(),
    );

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(WidgetTester tester, Locale locale) async {
      tester.view.physicalSize = const Size(420, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host(locale));
      await settle(tester);
    }

    Finder text(String s) => find.text(s, findRichText: true);

    /// The customer's verification of the level "full", started, nothing sent.
    Future<void> started() => db.doc('kyc_applications/a1').set({
      'id': 'a1',
      'userId': 'me',
      'regionId': _home,
      'level': 'full',
      'accountType': 'individual',
      'status': KycStatus.draft,
      'revision': 1,
      'createdAt': DateTime(2026, 12, 7),
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      TransactionGuard.reset();
      EasyLoading.instance.animationDuration = Duration.zero;
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      FinanceService.debugUid = 'me';
      FinanceService.debugDb = db;
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'me';
      NetworkMonitor.probe = () async => true;
      FinanceRegion.uidSource = () => 'me';
      await db.doc('users/me').set({'id': 'me', 'regionIds': [_home]});
      Constant.userModel = UserModel(id: 'me', regionIds: [_home]);
      await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await db.doc('regions/$_home').set({'id': _home, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose(_home);
      await db.doc('finance_settings/${_home}_kyc').set(_kyc());
    });

    tearDown(() {
      FinanceService.debugUid = null;
      FinanceService.debugDb = null;
      TransactionGuard.reset();
      Constant.userModel = null;
      Get.reset();
    });

    testWidgets('French: "Permis de conduire" is offered next to the ID card and the passport', (tester) async {
      await show(tester, const Locale('fr', 'FR'));
      expect(text("Carte nationale d'identité ou Passeport ou Permis de conduire"), findsOneWidget);
      expect(text('Selfie'), findsOneWidget, reason: 'no names: the built-in one');
      expect(find.textContaining('driving_licence', findRichText: true), findsNothing);
    });

    testWidgets('French: it asks for the front and the back of the licence', (tester) async {
      await started();
      await show(tester, const Locale('fr', 'FR'));
      expect(text('Permis de conduire · Recto'), findsOneWidget);
      expect(text('Permis de conduire · Verso'), findsOneWidget);
      expect(text("Carte nationale d'identité · Verso"), findsOneWidget);
      expect(text('Passeport'), findsOneWidget, reason: 'one side: no side said');
      expect(find.textContaining('Retour', findRichText: true), findsNothing);
    });

    testWidgets('English and Arabic: the names of that language', (tester) async {
      await started();
      await show(tester, const Locale('en', 'US'));
      expect(text('Driving licence · Front'), findsOneWidget);
      expect(text('Driving licence · Back'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      Get.reset();
      await show(tester, const Locale('ar', 'AR'));
      expect(text('رخصة القيادة · الوجه الأمامي'), findsOneWidget);
      expect(text('رخصة القيادة · الوجه الخلفي'), findsOneWidget);
    });

    testWidgets('renamed by the admin: the new name, the same code', (tester) async {
      await started();
      await db.doc('finance_settings/${_home}_kyc').set(_kyc(licence: {'en': 'Driver licence', 'fr': 'Permis B'}));
      await show(tester, const Locale('en', 'US'));
      expect(text('Driver licence · Front'), findsOneWidget);
      expect(text('Driving licence · Front'), findsNothing);
    });
  });
}
