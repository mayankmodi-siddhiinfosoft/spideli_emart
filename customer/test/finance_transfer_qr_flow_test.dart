// Client point 63 on the screens: the "Spideli user" transfer form scans a
// Spideli user's QR code (the account it names is found with the same checks
// as an e-mail or phone, and shown by its own name before Continue) or takes
// a number from the phone's contacts; a recipient saved from a code reopens
// as that account; the scanner itself; and "My QR code".
import 'dart:io';

import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/transfer_qr_screens.dart';
import 'package:customer/screen_ui/finance/transfer_screens.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_transfer_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/finance_transfer_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:qr_code_dart_scan/qr_code_dart_scan.dart' show BarcodeFormat, QRCodeDartScanDecoder, XFile;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _region = 'yaounde';

/// Transfers as the admin set them: the Spideli user channel and Mobile Money.
const Map<String, dynamic> _settings = {
  'currencies': ['XAF'],
  'sourceMethods': ['wallet'],
  'channels': {
    'internal': {'enabled': true, 'min': {'XAF': 100}, 'max': {'XAF': 1000000}},
    'mobile_money': {'enabled': true, 'operators': ['MTN']},
  },
};

void main() {
  late FakeFirebaseFirestore real;
  final TransferConfig cfg = TransferConfig.parse(_settings)!;
  const MethodChannel contacts = MethodChannel('flutter_contacts');

  Widget host(Widget home) => GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: {'en_US': enUS},
        locale: const Locale('en', 'US'),
        builder: EasyLoading.init(),
        home: home,
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// A toast lasts 5 seconds: no timer is left at the end.
  Future<void> toastGone(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  }

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(420, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
  }

  void book(List<Contact> list, {String permission = 'granted'}) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(contacts, (call) async {
        if (call.method == 'permissions.request') return permission;
        if (call.method == 'crud.getAll') return list.map((c) => c.toJson()).toList();
        return null;
      });

  Finder amountField() => find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField));
  Finder card() => find.text('Spideli account found');

  /// The form's current recipient field (e-mail or phone).
  TextField contactField(WidgetTester tester) => tester.widget<TextField>(find.descendant(of: find.byType(DsTextField), matching: find.byType(TextField)).first);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    TransactionGuard.reset();
    AccountStatus.reset();
    FinanceMarks.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
    real = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = real;
    FinanceService.debugUid = 'me';
    FinanceService.debugDb = real;
    FinanceTransferService.debugDb = real;
    TransactionGuard.db = () => real;
    TransactionGuard.uid = () => 'me';
    NetworkMonitor.probe = () async => true;
    AccountStatus.db = () => real;
    AccountStatus.signedIn = () => true;
    FinanceRegion.uidSource = () => 'me';
    await real.doc('users/me').set({
      'id': 'me',
      'firstName': 'Amina',
      'lastName': 'Diallo',
      'email': 'amina@example.com',
      'role': 'customer',
      // Verified: the form's Continue needs it (FinanceKycGate).
      'kycLevel': 'basic',
      'countryCode': '+237',
      'phoneNumber': '650000101',
      'regionIds': [_region],
    });
    await real.doc('users/jean').set({
      'firstName': 'Jean',
      'lastName': 'Mbarga',
      'role': 'customer',
      'active': true,
      'kycStatus': 'approved',
      'fcmToken': 'tok-jean',
      'countryCode': '+237',
      'phoneNumber': '650000202',
    });
    await real.doc('users/gone').set({'firstName': 'Old', 'lastName': 'Account', 'role': 'customer', 'isDeleted': true});
    Constant.userModel = UserModel(id: 'me', firstName: 'Amina', lastName: 'Diallo', email: 'amina@example.com', countryCode: '+237', regionIds: [_region]);
  });

  tearDown(() {
    TransferQrScanner.debugOpen = null;
    TransferQrScanScreen.debugCamera = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(contacts, null);
    FinanceService.debugUid = null;
    FinanceService.debugDb = null;
    FinanceTransferService.debugDb = null;
    TransactionGuard.reset();
    AccountStatus.reset();
    FinanceMarks.reset();
    Constant.userModel = null;
  });

  group('the Spideli user form', () {
    testWidgets('has "Scan a QR code" and "From contacts"; the E-mail | Phone choice stays', (tester) async {
      tall(tester);
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      expect(find.text('Scan a QR code'), findsOneWidget);
      expect(find.text('From contacts'), findsOneWidget);
      expect(find.byType(DsSegmentedTabs), findsOneWidget);
      expect(card(), findsNothing);
    });

    testWidgets('Mobile Money has neither', (tester) async {
      tall(tester);
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.mobileMoney)));
      await settle(tester);
      expect(find.text('Scan a QR code'), findsNothing);
      expect(find.text('From contacts'), findsNothing);
    });

    testWidgets('a scanned code shows the account by its own name and badge; Continue finds it again and confirms to it', (tester) async {
      tall(tester);
      TransferQrScanner.debugOpen = () async => (uid: 'jean', cameraRefused: false);
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      await tester.tap(find.text('Scan a QR code'));
      await settle(tester);

      // The account in place of the E-mail | Phone choice and its field.
      expect(card(), findsOneWidget);
      expect(find.text('Jean Mbarga'), findsOneWidget);
      expect(find.descendant(of: find.byType(FinListTile), matching: find.byType(AccountBadge)), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);
      expect(find.byType(DsSegmentedTabs), findsNothing);
      expect(find.descendant(of: find.byType(DsTextField), matching: find.text('Email address', findRichText: true)), findsNothing);

      await tester.enterText(amountField(), '5000');
      await settle(tester);
      // The account is read again on Continue: renamed since the scan.
      await real.doc('users/jean').update({'firstName': 'Jean-Paul'});
      await tester.tap(find.text('Continue'));
      await settle(tester);

      final TransferDraft d = tester.widget<TransferConfirmScreen>(find.byType(TransferConfirmScreen)).draft;
      expect(d.channel, TransferChannel.internal);
      expect(d.recipient, {'userId': 'jean'});
      expect((d.recipientId, d.recipientName, d.recipientToken, d.recipientKycVerified), ('jean', 'Jean-Paul Mbarga', 'tok-jean', true));
      expect(d.amount, FinanceAmount.parse('5000', 'XAF'));
      expect(d.saveBeneficiary, isTrue);
      // The name read now, in the header and the "To" line.
      expect(find.textContaining('Jean-Paul Mbarga', findRichText: true), findsWidgets);
      // No e-mail or phone to show.
      expect(find.text('Recipient details'), findsNothing);
    });

    testWidgets('a scan replaces what was typed; Change starts again from an empty field', (tester) async {
      tall(tester);
      TransferQrScanner.debugOpen = () async => (uid: 'jean', cameraRefused: false);
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      await tester.enterText(find.descendant(of: find.byType(DsTextField), matching: find.byType(TextField)).first, 'someone@example.com');
      await settle(tester);
      await tester.tap(find.text('Scan a QR code'));
      await settle(tester);
      expect(card(), findsOneWidget);
      expect(find.text('someone@example.com'), findsNothing);
      await tester.tap(find.text('Change'));
      await settle(tester);
      expect(card(), findsNothing);
      expect(contactField(tester).controller!.text, '');
    });

    testWidgets('your own code: you cannot send money to yourself; nothing is filled', (tester) async {
      tall(tester);
      TransferQrScanner.debugOpen = () async => (uid: 'me', cameraRefused: false);
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      await tester.tap(find.text('Scan a QR code'));
      await settle(tester);
      expect(find.text('You cannot send money to yourself.'), findsOneWidget);
      expect(card(), findsNothing);
      expect(find.byType(DsSegmentedTabs), findsOneWidget);
      await toastGone(tester);
    });

    testWidgets('a deleted or missing account: not found; nothing is filled', (tester) async {
      tall(tester);
      for (final String uid in ['gone', 'nobody']) {
        TransferQrScanner.debugOpen = () async => (uid: uid, cameraRefused: false);
        await tester.pumpWidget(host(TransferFormScreen(key: ValueKey(uid), config: cfg, channel: TransferChannel.internal)));
        await settle(tester);
        await tester.tap(find.text('Scan a QR code'));
        await settle(tester);
        expect(find.text('We could not find a Spideli account with these details.'), findsOneWidget, reason: uid);
        expect(card(), findsNothing, reason: uid);
        expect(find.text('Old Account'), findsNothing);
        await toastGone(tester);
      }
    });

    testWidgets('the camera refused: how to allow it', (tester) async {
      tall(tester);
      TransferQrScanner.debugOpen = () async => (uid: null, cameraRefused: true);
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      await tester.tap(find.text('Scan a QR code'));
      await settle(tester);
      expect(find.text('Allow the camera'), findsOneWidget);
      expect(find.text("Spideli needs the camera to scan a QR code. Allow it in your phone's settings for Spideli, then try again."), findsOneWidget);
      expect(find.text('Open settings'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await settle(tester);
      expect(find.text('Allow the camera'), findsNothing);
      expect(card(), findsNothing);
    });

    testWidgets('Back from the scanner: nothing changes', (tester) async {
      tall(tester);
      TransferQrScanner.debugOpen = () async => null;
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      await tester.tap(find.text('Scan a QR code'));
      await settle(tester);
      expect(card(), findsNothing);
      expect(find.byType(DsSegmentedTabs), findsOneWidget);
    });

    testWidgets('From contacts: a national number gets the sender\'s country code, in the Phone field, and finds the account', (tester) async {
      tall(tester);
      book([Contact(displayName: 'Jean Mbarga', phones: [Phone(number: '650 00 02 02')])]);
      // A scanned account first: the contact replaces it.
      TransferQrScanner.debugOpen = () async => (uid: 'jean', cameraRefused: false);
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      await tester.tap(find.text('Scan a QR code'));
      await settle(tester);
      expect(card(), findsOneWidget);

      await tester.tap(find.text('From contacts'));
      await settle(tester);
      await tester.tap(find.text('650 00 02 02'));
      await settle(tester);

      expect(card(), findsNothing);
      expect(tester.widget<DsSegmentedTabs>(find.byType(DsSegmentedTabs)).index, 1, reason: 'Phone');
      expect(contactField(tester).controller!.text, '+237650000202');

      await tester.enterText(amountField(), '5000');
      await settle(tester);
      await tester.tap(find.text('Continue'));
      await settle(tester);
      final TransferDraft d = tester.widget<TransferConfirmScreen>(find.byType(TransferConfirmScreen)).draft;
      expect(d.recipient, {'phone': '+237650000202'});
      expect((d.recipientId, d.recipientName), ('jean', 'Jean Mbarga'));
    });

    testWidgets('From contacts: a number with its country code is kept as it is', (tester) async {
      tall(tester);
      book([Contact(displayName: 'Marie Dupont', phones: [Phone(number: '0033 6 12 34 56 78')])]);
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      await tester.tap(find.text('From contacts'));
      await settle(tester);
      await tester.tap(find.text('0033 6 12 34 56 78'));
      await settle(tester);
      expect(contactField(tester).controller!.text, '+33612345678');
    });

    testWidgets('From contacts refused: told how, nothing filled', (tester) async {
      tall(tester);
      book(const [], permission: 'denied');
      await tester.pumpWidget(host(TransferFormScreen(config: cfg, channel: TransferChannel.internal)));
      await settle(tester);
      await tester.tap(find.text('From contacts'));
      await settle(tester);
      expect(find.text('Allow access to your contacts to pick one'), findsOneWidget);
      expect(contactField(tester).controller!.text, '');
      expect(tester.widget<DsSegmentedTabs>(find.byType(DsSegmentedTabs)).index, 0);
      await toastGone(tester);
    });

    testWidgets('a recipient saved from a code reopens as the account, with its badge; Change goes back to E-mail | Phone', (tester) async {
      tall(tester);
      await tester.pumpWidget(host(TransferFormScreen(
        config: cfg,
        channel: TransferChannel.internal,
        beneficiary: const {
          'id': 'ben_me_internal_jean',
          'channel': 'internal',
          'recipient': {'userId': 'jean'},
          'detail': '',
          'displayName': 'Jean Mbarga',
        },
      )));
      await settle(tester);
      expect(card(), findsOneWidget);
      expect(find.text('Jean Mbarga'), findsOneWidget);
      expect(find.descendant(of: find.byType(FinListTile), matching: find.byType(AccountBadge)), findsOneWidget);
      expect(find.byType(DsSegmentedTabs), findsNothing);

      await tester.enterText(amountField(), '2500');
      await settle(tester);
      await tester.tap(find.text('Continue'));
      await settle(tester);
      final TransferDraft d = tester.widget<TransferConfirmScreen>(find.byType(TransferConfirmScreen)).draft;
      expect(d.recipient, {'userId': 'jean'});
      expect(d.saveBeneficiary, isFalse, reason: 'already saved');
      await tester.pageBack();
      await settle(tester);

      await tester.tap(find.text('Change'));
      await settle(tester);
      expect(card(), findsNothing);
      expect(find.byType(DsSegmentedTabs), findsOneWidget);
      expect(contactField(tester).controller!.text, '');
    });
  });

  group('the scanner', () {
    late ValueChanged<String> capture;
    late ValueChanged<String> cameraError;

    Future<({bool closed, TransferQrScan? result})> Function() open(WidgetTester tester) {
      TransferQrScanScreen.debugCamera = (c, e) {
        capture = c;
        cameraError = e;
        return const ColoredBox(color: Colors.black);
      };
      bool closed = false;
      TransferQrScan? result;
      TransferQrScanner.open().then((r) {
        closed = true;
        result = r;
      });
      return () async => (closed: closed, result: result);
    }

    testWidgets('another QR code: "This is not a Spideli QR code." and it keeps scanning; a Spideli code closes it with the account id', (tester) async {
      tall(tester);
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      final state = open(tester);
      await tester.pumpAndSettle();
      expect(find.text('Scan a QR code'), findsOneWidget);
      expect(find.text("Point at the QR code in the person's Spideli app"), findsOneWidget);

      for (final String other in ['store_a', 'SPD-261013-K7M2QX', 'SPDEVT:evt_1:K7Q2M9X4PA', 'https://example.com/pay?to=me']) {
        capture(other);
        await tester.pump();
        expect(find.text('This is not a Spideli QR code.'), findsOneWidget, reason: other);
        expect(find.byType(TransferQrScanScreen), findsOneWidget, reason: other);
      }
      // The package's watchdog on a slow phone: not the user's concern.
      cameraError('image_stream_timeout: no image for 6 seconds');
      await tester.pump();
      expect(find.byType(TransferQrScanScreen), findsOneWidget);
      expect((await state()).closed, isFalse);

      capture('SPDPAY:jean');
      // The live scanner reports the same code on the next frames too.
      capture('SPDPAY:jean');
      await tester.pumpAndSettle();
      expect(find.byType(TransferQrScanScreen), findsNothing);
      final s = await state();
      expect(s.closed, isTrue);
      expect(s.result, (uid: 'jean', cameraRefused: false));
    });

    testWidgets('the camera refused: closed for the form to explain', (tester) async {
      tall(tester);
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      final state = open(tester);
      await tester.pumpAndSettle();
      cameraError('CameraAccessDenied');
      await tester.pumpAndSettle();
      expect(find.byType(TransferQrScanScreen), findsNothing);
      expect((await state()).result, (uid: null, cameraRefused: true));
    });

    testWidgets('no camera: closed, and told', (tester) async {
      tall(tester);
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      final state = open(tester);
      await tester.pumpAndSettle();
      cameraError('camera_not_found (back)');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(TransferQrScanScreen), findsNothing);
      final s = await state();
      expect((s.closed, s.result), (true, null));
      expect(find.text('Could not open the camera'), findsOneWidget);
      await toastGone(tester);
    });

    test('which camera errors are which', () {
      for (final code in ['CameraAccessDenied', 'CameraAccessDeniedWithoutPrompt', 'CameraAccessRestricted']) {
        expect(TransferQrScanner.cameraRefused(code), isTrue, reason: code);
      }
      for (final code in ['image_stream_timeout: x', 'camera_not_found (back)', 'cameraNotReadable']) {
        expect(TransferQrScanner.cameraRefused(code), isFalse, reason: code);
      }
      expect(TransferQrScanner.cameraMissing('camera_not_found (back)'), isTrue);
      expect(TransferQrScanner.cameraMissing('image_stream_timeout: x'), isFalse);
    });
  });

  group('My QR code', () {
    testWidgets('the code of the account (SPDPAY: and its id, nothing else), the user\'s name and Share', (tester) async {
      tall(tester);
      await tester.pumpWidget(host(const MyTransferQrScreen()));
      await settle(tester);
      expect(find.byKey(const ValueKey('transfer-qr:SPDPAY:me')), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('Amina Diallo'), findsOneWidget);
      expect(find.text('Show this code to a Spideli user who wants to send you money. They see your name before they confirm.'), findsOneWidget);
      expect(find.text('Share my QR code'), findsOneWidget);
      // Black on white whatever the theme, at a size a phone camera reads.
      final Size size = tester.getSize(find.byType(QrImageView));
      expect(size.width, inInclusiveRange(MyTransferQrScreen.minQrSize, MyTransferQrScreen.maxQrSize));
    });

    testWidgets('signed out: no code', (tester) async {
      tall(tester);
      FinanceService.debugUid = '';
      await tester.pumpWidget(host(const MyTransferQrScreen()));
      await settle(tester);
      expect(find.byType(QrImageView), findsNothing);
      expect(find.text('Please login to continue'), findsOneWidget);
    });

    testWidgets('the picture shared is a PNG a scanner reads back as the account\'s code', (tester) async {
      final ({Uint8List png, String? text}) out = (await tester.runAsync(() async {
        final Uint8List png = await TransferQrImage.png(TransferQr.payload('gVSsXmj0ZVZNmgQ7NoQ5H6E6ePe2'), size: 300);
        final QRCodeDartScanDecoder decoder = QRCodeDartScanDecoder(formats: const [BarcodeFormat.qrCode]);
        try {
          final result = await decoder.decodeFile(XFile.fromData(png));
          return (png: png, text: result?.text);
        } finally {
          decoder.dispose();
        }
      }))!;
      expect(out.png.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(out.text, 'SPDPAY:gVSsXmj0ZVZNmgQ7NoQ5H6E6ePe2');
      expect(TransferQr.uidOf(out.text), 'gVSsXmj0ZVZNmgQ7NoQ5H6E6ePe2');
    });
  });

  group('Money transfer', () {
    Future<void> region({required bool internal}) async {
      await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await real.doc('regions/$_region').set({'id': _region, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose(_region);
      final Map<String, dynamic> channels = Map.of(_settings['channels'] as Map<String, dynamic>);
      if (!internal) channels.remove('internal');
      await real.doc('finance_settings/${_region}_transfers').set({..._settings, 'channels': channels, 'regionId': _region, 'module': 'transfers', 'enabled': true});
    }

    testWidgets('"Receive money": My QR code, with the Spideli user channel on; a recipient saved from a code says so', (tester) async {
      tall(tester);
      await region(internal: true);
      await real.doc('transfer_beneficiaries/ben_me_internal_jean').set({
        'userId': 'me',
        'channel': 'internal',
        'recipient': {'userId': 'jean'},
        'detail': '',
        'displayName': 'Jean Mbarga',
        'lastUsedAt': DateTime(2026, 12, 16),
      });
      await tester.pumpWidget(host(const TransfersScreen()));
      await settle(tester);
      expect(find.text('RECEIVE MONEY'), findsOneWidget);
      expect(find.text('Show it to receive money from a Spideli user'), findsOneWidget);
      expect(find.text('Spideli user · QR code'), findsOneWidget);

      await tester.tap(find.text('My QR code'));
      await settle(tester);
      expect(find.byType(MyTransferQrScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('transfer-qr:SPDPAY:me')), findsOneWidget);
    });

    testWidgets('without the Spideli user channel: no "Receive money"', (tester) async {
      tall(tester);
      await region(internal: false);
      await tester.pumpWidget(host(const TransfersScreen()));
      await settle(tester);
      expect(find.text('Mobile Money'), findsOneWidget);
      expect(find.text('RECEIVE MONEY'), findsNothing);
      expect(find.text('My QR code'), findsNothing);
    });
  });

  test('Finance > Profile: "My QR code" among the signed-in rows, before Security, opening the screen', () {
    // The tab's unread badges need Firebase Auth: read as source (as app_link_actions_test does).
    final List<String> lines = File('lib/screen_ui/finance/finance_profile_tab.dart').readAsLinesSync();
    final int signedIn = lines.indexWhere((l) => l.contains('if (signedIn) ...['));
    final int row = lines.indexWhere((l) => l.contains('"My QR code"'));
    final int security = lines.indexWhere((l) => l.contains('"Security"'));
    expect((signedIn >= 0, row > signedIn, row < security), (true, true, true), reason: 'rows: signedIn $signedIn, My QR code $row, Security $security');
    expect(lines[row], allOf(contains('"Show it to receive money from a Spideli user"'), contains('Get.to(() => const MyTransferQrScreen())')));
  });

  test('iOS says why: the camera scans QR codes, contacts fill a money transfer, and "Save Image" of a shared code may add it to Photos', () {
    final String plist = File('ios/Runner/Info.plist').readAsStringSync();
    String? purpose(String key) => RegExp('<key>$key</key>\\s*<string>([^<]*)</string>').firstMatch(plist)?.group(1);
    expect(purpose('NSCameraUsageDescription'), contains('scan QR codes'));
    expect(purpose('NSContactsUsageDescription'), contains('a money transfer'));
    // The share sheet offers "Save Image" for the PNG: without this key iOS stops the app.
    expect(purpose('NSPhotoLibraryAddUsageDescription'), allOf(isNotNull, contains('QR code')));
  });
}
