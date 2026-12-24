import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/commodities/commodities_documents_screen.dart';
import 'package:customer/service/commodities_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Account verification (APP-SPEC-CO-COMMODITIES 2.7, 3.5; design
/// .qa/specs/COMMODITIES-DESIGN.md D10): Commodities' own documents only,
/// each with its state (Not sent, Waiting for review, Approved and locked,
/// Refused with the reason) and Send / Send again; the photos go through
/// ComService.uploader to `commodities_documents/{uid}/`, the entry into
/// `documents_verify/{uid}` with every other entry kept, and
/// `commoditiesDocumentVerify` becomes false; the header says where the
/// documents stand, counting Commodities' documents only. In English,
/// French and Arabic (right to left), on a 320 dp screen at 1.3x text and in
/// dark mode.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);
  final List<String> uploads = [];
  final List<String> picked = [];
  List<String> photos = [];
  int size = 1000;
  UserModel? userBefore;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    ComService.uidSource = () => 'alice';
    ComService.now = () => now;
    uploads.clear();
    picked.clear();
    photos = ['front.png', 'back.jpeg'];
    size = 1000;
    ComService.uploader = (File f, String path) async {
      uploads.add(path);
      return 'https://storage.test/$path';
    };
    ComService.fileSize = (File f) async => size;
    CommoditiesDocumentsScreen.pickPhoto = (String title) async {
      picked.add(title);
      return photos.isEmpty ? null : File(photos.removeAt(0));
    };
    NetworkMonitor.probe = () async => true;
    NetworkMonitor.offline.value = false;
    TransactionGuard.reset();
    EasyLoading.instance
      ..animationDuration = Duration.zero
      ..displayDuration = const Duration(milliseconds: 1);
    userBefore = Constant.userModel;
    Constant.userModel = UserModel(id: 'alice', firstName: 'Alice');
    await db.doc('users/alice').set({'firstName': 'Alice', 'commoditiesDocumentVerify': false, 'carpoolDocumentVerify': false});
    await db.doc('documents/trade_reg').set({'type': 'commodities', 'enable': true, 'title': 'Trade register', 'frontSide': true, 'backSide': false});
    await db.doc('documents/id_card').set({'type': 'commodities', 'enable': true, 'title': 'ID card', 'frontSide': true, 'backSide': true});
    await db.doc('documents/tax').set({'type': 'commodities', 'enable': true, 'title': 'Tax card', 'frontSide': true, 'backSide': false});
    await db.doc('documents/off').set({'type': 'commodities', 'enable': false, 'title': 'Switched off'});
    await db.doc('documents/licence').set({'type': 'carpool', 'enable': true, 'title': 'Driving licence', 'frontSide': true, 'backSide': false});
    await db.doc('documents_verify/alice').set({
      'id': 'alice',
      'type': 'customer',
      'documents': [
        // Carpool's, refused: not Commodities' business (D10).
        {'documentId': 'licence', 'frontImage': 'https://x/licence.jpg', 'status': 'rejected', 'rejectReason': 'Expired'},
        {'documentId': 'tax', 'frontImage': 'https://x/tax.jpg', 'status': 'approved'},
      ],
    });
  });

  tearDown(() {
    Constant.userModel = userBefore;
    CommoditiesDocumentsScreen.pickPhoto = (String title) async => null;
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lets EasyLoading's queue run out (one for the whole file).
  Future<void> idle(WidgetTester tester) async {
    bool over = false;
    EasyLoading.dismiss(animation: false).whenComplete(() => over = true);
    for (int i = 0; i < 100 && !(over && !EasyLoading.isShow); i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
  }

  Future<void> open(WidgetTester tester, {Locale locale = const Locale('en', 'US'), bool dark = false, Size size = const Size(390, 1600), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: DsTheme.light(),
        darkTheme: DsTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
        locale: locale,
        fallbackLocale: const Locale('en', 'US'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: EasyLoading.init()(context, child),
        ),
        home: const CommoditiesDocumentsScreen(),
      ),
    );
    await frames(tester);
    await idle(tester);
  }

  /// Taps Send (or Send again) of [id] and lets the upload and the write
  /// finish.
  Future<void> send(WidgetTester tester, String id) async {
    await tester.ensureVisible(find.byKey(Key('com_doc_send_$id')));
    await frames(tester, 2);
    await tester.tap(find.byKey(Key('com_doc_send_$id')));
    await frames(tester);
    await idle(tester);
    await frames(tester);
  }

  Finder within(String key, Finder f) => find.descendant(of: find.byKey(Key(key)), matching: f);

  Future<Map<String, dynamic>> stored(WidgetTester tester, String path) async {
    Map<String, dynamic>? data;
    await tester.runAsync(() async => data = (await db.doc(path).get()).data());
    return data!;
  }

  Future<void> loadAppFont(WidgetTester tester) async {
    await tester.runAsync(() async {
      final FontLoader font = FontLoader(AppThemeData.fontFamily);
      for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
        font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
      }
      await font.load();
    });
  }

  testWidgets('Commodities\' own documents only, each with its state; approved is locked; the header counts Commodities\' only', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('com_doc_licence')), findsNothing, reason: 'carpool\'s document is not asked here');
    expect(find.byKey(const Key('com_doc_off')), findsNothing, reason: 'a switched-off document is not asked');
    expect(within('com_doc_trade_reg', find.text('Trade register')), findsOneWidget);
    expect(within('com_doc_state_trade_reg', find.text('Not sent')), findsOneWidget);
    expect(within('com_doc_send_trade_reg', find.text('Send')), findsOneWidget);
    expect(within('com_doc_state_tax', find.text('Approved')), findsOneWidget);
    expect(within('com_doc_state_tax', find.byIcon(Icons.lock_outline_rounded)), findsOneWidget);
    expect(find.byKey(const Key('com_doc_send_tax')), findsNothing, reason: 'an approved document is locked');
    // Carpool's refused licence does not make Commodities "refused".
    expect(within('com_docs_box', find.text('Spideli is checking your documents.')), findsOneWidget);
    expect(find.text('JPG, PNG or WEBP, up to 8 MB'), findsOneWidget);
    expect(find.text('Spideli checks them before you post or show your interest.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Send: the photo through the uploader, the entry added with the others kept, and the customer checked again', (tester) async {
    await tester.runAsync(() => db.doc('users/alice').update({'commoditiesDocumentVerify': FieldValue.delete()}));
    await open(tester);
    expect(within('com_docs_box', find.text('Your documents are needed to post.')), findsOneWidget, reason: 'never sent');
    await send(tester, 'trade_reg');
    expect(picked, ['Photo of the document']);
    final int ms = now.millisecondsSinceEpoch;
    expect(uploads, ['commodities_documents/alice/trade_reg_front_$ms.png']);
    final List docs = (await stored(tester, 'documents_verify/alice'))['documents'] as List;
    expect(docs, hasLength(3));
    expect(docs[0], {'documentId': 'licence', 'frontImage': 'https://x/licence.jpg', 'status': 'rejected', 'rejectReason': 'Expired'}, reason: 'carpool\'s entry kept as stored');
    expect(docs[1], {'documentId': 'tax', 'frontImage': 'https://x/tax.jpg', 'status': 'approved'});
    expect(docs[2], {'documentId': 'trade_reg', 'frontImage': 'https://storage.test/commodities_documents/alice/trade_reg_front_$ms.png', 'backImage': null, 'status': 'uploaded'});
    final Map<String, dynamic> user = await stored(tester, 'users/alice');
    expect([user['commoditiesDocumentVerify'], user['carpoolDocumentVerify'], user['firstName']], [false, false, 'Alice'], reason: 'only the Commodities flag, and only false');
    expect(within('com_doc_state_trade_reg', find.text('Waiting for review')), findsOneWidget);
    expect(within('com_doc_send_trade_reg', find.text('Send again')), findsOneWidget);
    expect(within('com_docs_box', find.text('Spideli is checking your documents.')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a document with a back: front then back, both uploaded', (tester) async {
    await open(tester);
    await send(tester, 'id_card');
    expect(picked, ['Front of the document', 'Back of the document']);
    final int ms = now.millisecondsSinceEpoch;
    expect(uploads, ['commodities_documents/alice/id_card_front_$ms.png', 'commodities_documents/alice/id_card_back_$ms.jpg']);
    final List docs = (await stored(tester, 'documents_verify/alice'))['documents'] as List;
    expect((docs.last as Map)['backImage'], 'https://storage.test/commodities_documents/alice/id_card_back_$ms.jpg');

    // No back chosen: nothing sent.
    uploads.clear();
    picked.clear();
    photos = ['front.png'];
    await send(tester, 'trade_reg');
    expect(picked, ['Photo of the document'], reason: 'trade_reg has no back');
    expect(uploads, hasLength(1));
    uploads.clear();
    picked.clear();
    photos = ['front.png'];
    await send(tester, 'id_card');
    expect(picked, ['Front of the document', 'Back of the document']);
    expect(uploads, isEmpty, reason: 'the back was not chosen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('refused: the reason and Send again; a too big or wrong photo is refused before any upload', (tester) async {
    await tester.runAsync(() => db.doc('documents_verify/alice').update({
          'documents': [
            {'documentId': 'trade_reg', 'frontImage': 'https://x/t.jpg', 'status': 'rejected', 'rejectReason': 'Blurred'},
          ],
        }));
    await open(tester);
    expect(within('com_doc_state_trade_reg', find.text('Refused')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('com_doc_reason_trade_reg'))).data, 'Reason: Blurred');
    expect(within('com_doc_send_trade_reg', find.text('Send again')), findsOneWidget);
    expect(within('com_docs_box', find.text('A document was refused. Please send it again.')), findsOneWidget);

    size = 9 * 1024 * 1024;
    photos = ['big.jpg'];
    await send(tester, 'trade_reg');
    expect(uploads, isEmpty);
    photos = ['scan.pdf'];
    size = 1000;
    await send(tester, 'trade_reg');
    expect(uploads, isEmpty);
    expect(((await stored(tester, 'documents_verify/alice'))['documents'] as List).single['status'], 'rejected', reason: 'nothing written');

    photos = ['again.webp'];
    await send(tester, 'trade_reg');
    final Map sent = ((await stored(tester, 'documents_verify/alice'))['documents'] as List).single as Map;
    expect([sent['status'], sent.containsKey('rejectReason'), sent['frontImage']], ['uploaded', false, endsWith('.webp')]);
    expect(within('com_doc_state_trade_reg', find.text('Waiting for review')), findsOneWidget);
    expect(find.byKey(const Key('com_doc_reason_trade_reg')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approved: the header says so; no documents set up yet; a guest is asked to log in', (tester) async {
    await tester.runAsync(() => db.doc('users/alice').update({'commoditiesDocumentVerify': true}));
    await open(tester);
    expect(within('com_docs_box', find.text('Documents approved')), findsOneWidget);

    await tester.runAsync(() async {
      for (final String id in ['trade_reg', 'id_card', 'tax', 'off']) {
        await db.doc('documents/$id').delete();
      }
      await db.doc('users/alice').update({'commoditiesDocumentVerify': FieldValue.delete()});
    });
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.byKey(const Key('com_docs_none')), findsOneWidget);
    expect(find.text('Spideli asks for no document yet.'), findsOneWidget);
    expect(find.byKey(const Key('com_docs_box')), findsNothing, reason: 'nothing to ask, nothing needed');

    ComService.uidSource = () => '';
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.byKey(const Key('com_docs_guest')), findsOneWidget);
    expect(find.text('Please log in to use Commodities'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('French and Arabic (right to left): the states and buttons in the language', (tester) async {
    await tester.runAsync(() => db.doc('documents_verify/alice').update({
          'documents': [
            {'documentId': 'trade_reg', 'frontImage': 'https://x/t.jpg', 'status': 'rejected', 'rejectReason': 'Floue'},
            {'documentId': 'tax', 'frontImage': 'https://x/tax.jpg', 'status': 'approved'},
          ],
        }));
    await open(tester, locale: const Locale('fr', 'FR'));
    expect(find.text(frFR['Account verification']!), findsWidgets);
    // "le document" is masculine: "Refusé", never the request's "Refusée".
    expect(within('com_doc_state_trade_reg', find.text('Refusé')), findsOneWidget);
    expect(within('com_doc_state_tax', find.text(frFR['Approved']!)), findsOneWidget);
    expect(within('com_doc_state_id_card', find.text(frFR['Not sent']!)), findsOneWidget);
    expect(within('com_doc_send_trade_reg', find.text(frFR['Send again']!)), findsOneWidget);
    expect(within('com_docs_box', find.text(frFR['A document was refused. Please send it again.']!)), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await open(tester, locale: const Locale('ar', 'AR'));
    expect(Directionality.of(tester.element(find.byKey(const Key('com_doc_trade_reg')))), TextDirection.rtl);
    expect(within('com_doc_state_trade_reg', find.text(arAR['com_doc_refused']!)), findsOneWidget);
    expect(within('com_doc_send_id_card', find.text(arAR['Send']!)), findsOneWidget);
    expect(within('com_docs_box', find.text(arAR['A document was refused. Please send it again.']!)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (String name, Locale locale, bool dark) in [
    ('English, dark', const Locale('en', 'US'), true),
    ('French', const Locale('fr', 'FR'), false),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('a 320 dp screen at 1.3x text ($name): nothing overflows', (tester) async {
      await loadAppFont(tester);
      await tester.runAsync(() => db.doc('documents_verify/alice').update({
            'documents': [
              {'documentId': 'trade_reg', 'frontImage': 'https://x/t.jpg', 'status': 'rejected', 'rejectReason': 'The photo is blurred and the stamp cannot be read'},
              {'documentId': 'tax', 'frontImage': 'https://x/tax.jpg', 'status': 'approved'},
              {'documentId': 'id_card', 'frontImage': 'https://x/i.jpg', 'backImage': 'https://x/b.jpg', 'status': 'uploaded'},
            ],
          }));
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      final ScrollPosition p = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      // No word is cut (a state badge beside a document's title).
      List<String> cut() => [
            for (final Element e in find.byType(RichText).evaluate())
              if ((e.renderObject! as RenderParagraph).didExceedMaxLines) (e.widget as RichText).text.toPlainText(),
          ];
      expect(cut(), isEmpty, reason: name);
      for (int i = 0; i < 40 && p.pixels < p.maxScrollExtent; i++) {
        p.jumpTo((p.pixels + 300).clamp(0, p.maxScrollExtent).toDouble());
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: 'at ${p.pixels}');
        expect(cut(), isEmpty, reason: '$name at ${p.pixels}');
      }
      if (dark) expect(Theme.of(tester.element(find.byKey(const Key('com_doc_tax')))).brightness, Brightness.dark);
      expect(tester.takeException(), isNull);
    });
  }
}
