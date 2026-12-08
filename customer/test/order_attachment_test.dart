import 'dart:async';
import 'dart:io';

import 'package:customer/controllers/cart_controller.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/order_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/order_attachment_upload.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/order_attachment.dart';
import 'package:customer/widget/order_attachment_field.dart';
import 'package:customer/widget/order_attachment_view.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

const String _url = 'https://firebasestorage.googleapis.com/v0/b/spideli/o/order_attachments%2Fu1%2F1765114092082_ab12cd34.pdf?alt=media&token=t';

OrderAttachment _pdf() => const OrderAttachment(url: _url, name: 'Ordonnance.pdf', type: 'application/pdf', size: 482133, uploadedAt: '2026-12-07T13:28:12.082Z');

OrderAttachment _photo() => OrderAttachment(url: _url.replaceFirst('.pdf', '.jpg'), name: 'prescription.jpg', type: 'image/jpeg', size: 300000, uploadedAt: '2026-12-07T13:28:12.082Z');

List<int> _ascii(String text) => text.codeUnits;

/// Spec F52: the "Attached Document" of an e-commerce or multivendor order
/// (a prescription for the pharmacy).
void main() {
  group('the section decides', () {
    Map<String, dynamic> section(String flag, [Object? mode]) => {'serviceTypeFlag': flag, if (mode != null) 'orderAttachment': mode};

    test('a multivendor or e-commerce section: optional unless the admin chose off or required', () {
      expect(OrderAttachmentRules.modeOf(section('delivery-service')), AttachmentMode.optional);
      expect(OrderAttachmentRules.modeOf(section('ecommerce-service', 'required')), AttachmentMode.required);
      expect(OrderAttachmentRules.modeOf(section('ecommerce-service', 'off')), AttachmentMode.off);
      expect(OrderAttachmentRules.modeOf(section('delivery-service', ' Required ')), AttachmentMode.required);
      expect(OrderAttachmentRules.modeOf(section('delivery-service', 'optional')), AttachmentMode.optional);
      expect(OrderAttachmentRules.modeOf(section('delivery-service', 'sometimes')), AttachmentMode.optional);
      expect(OrderAttachmentRules.modeOf(section('delivery-service', true)), AttachmentMode.optional);
      expect(OrderAttachmentRules.modeOf({'serviceType': 'Ecommerce Service', 'orderAttachment': 'required'}), AttachmentMode.required);
      expect(OrderAttachmentRules.modeOf({'serviceType': 'Multivendor Delivery Service'}), AttachmentMode.optional);
    });

    test('every other section never asks', () {
      for (final String flag in const ['cab-service', 'parcel_delivery', 'rental-service', 'ondemand-service', '']) {
        expect(OrderAttachmentRules.modeOf(section(flag, 'required')), AttachmentMode.off, reason: flag);
      }
      expect(OrderAttachmentRules.modeOf(null), AttachmentMode.off);
      expect(OrderAttachmentRules.modeOf(const {}), AttachmentMode.off);
    });

    test('the section model keeps the setting', () {
      final SectionModel pharmacy = SectionModel.fromJson({'id': 's1', 'serviceTypeFlag': 'ecommerce-service', 'orderAttachment': 'required'});
      expect(pharmacy.orderAttachment, 'required');
      expect(OrderAttachmentRules.modeOf(pharmacy.toJson()), AttachmentMode.required);
      expect(SectionModel.fromJson({'id': 's2', 'serviceTypeFlag': 'delivery-service'}).toJson().containsKey('orderAttachment'), isFalse);
    });

    test('the cart reads its section as the admin set it', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.doc('sections/pharmacy').set({'serviceTypeFlag': 'ecommerce-service', 'orderAttachment': 'required'});
      await db.doc('sections/food').set({'serviceTypeFlag': 'delivery-service'});
      await db.doc('sections/cab').set({'serviceTypeFlag': 'cab-service', 'orderAttachment': 'required'});
      expect(await FireStoreUtils.getSectionAttachmentMode('pharmacy'), AttachmentMode.required);
      expect(await FireStoreUtils.getSectionAttachmentMode('food'), AttachmentMode.optional);
      expect(await FireStoreUtils.getSectionAttachmentMode('cab'), AttachmentMode.off);
      expect(await FireStoreUtils.getSectionAttachmentMode('gone'), AttachmentMode.off);
      expect(await FireStoreUtils.getSectionAttachmentMode(null), isNull);

      final CartController cart = CartController();
      cart.vendorModel.value = VendorModel(id: 'v1', sectionId: 'pharmacy');
      await cart.loadAttachmentMode();
      expect(cart.attachmentMode.value, AttachmentMode.required);
      cart.vendorModel.value = VendorModel(id: 'v2', sectionId: 'food');
      await cart.loadAttachmentMode();
      expect(cart.attachmentMode.value, AttachmentMode.optional);
    });
  });

  group('the file', () {
    test('its type comes from its first bytes, whatever its name says', () {
      expect(OrderAttachmentRules.contentTypeOf(const [0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10]), 'image/jpeg');
      expect(OrderAttachmentRules.contentTypeOf(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0]), 'image/png');
      expect(OrderAttachmentRules.contentTypeOf([..._ascii('RIFF'), 1, 2, 3, 4, ..._ascii('WEBPVP8 ')]), 'image/webp');
      expect(OrderAttachmentRules.contentTypeOf(_ascii('%PDF-1.7\n')), 'application/pdf');
      expect(OrderAttachmentRules.contentTypeOf([0xEF, 0xBB, 0xBF, ..._ascii('%PDF-1.4')]), 'application/pdf', reason: 'a few bytes before its header');
      expect(OrderAttachmentRules.contentTypeOf(_ascii('GIF89a'), name: 'scan.pdf'), isNull, reason: 'a GIF named .pdf');
      expect(OrderAttachmentRules.contentTypeOf([0, 0, 0, 0x18, ..._ascii('ftypheic')], name: 'IMG_1.HEIC'), isNull);
      expect(OrderAttachmentRules.contentTypeOf([..._ascii('RIFF'), 1, 2, 3, 4, ..._ascii('WAVE')]), isNull);
    });

    test('a file whose bytes could not be read is judged by its name', () {
      expect(OrderAttachmentRules.contentTypeOf(const [], name: 'Ordonnance.PDF'), 'application/pdf');
      expect(OrderAttachmentRules.contentTypeOf(const [], name: 'photo.jpeg'), 'image/jpeg');
      expect(OrderAttachmentRules.contentTypeOf(const [], name: 'photo.webp'), 'image/webp');
      expect(OrderAttachmentRules.contentTypeOf(const [], name: 'anim.gif'), isNull);
      expect(OrderAttachmentRules.contentTypeOf(const []), isNull);
    });

    test('a photo (JPG, PNG, WEBP) or a PDF of 5 MB at most', () {
      expect(OrderAttachmentRules.maxBytes, 5 * 1024 * 1024);
      expect(OrderAttachmentRules.fileProblem(contentType: 'application/pdf', size: 482133), isNull);
      expect(OrderAttachmentRules.fileProblem(contentType: 'image/webp', size: OrderAttachmentRules.maxBytes), isNull);
      expect(OrderAttachmentRules.fileProblem(contentType: 'image/jpeg', size: OrderAttachmentRules.maxBytes + 1), OrderAttachmentRules.sizeMessage);
      expect(OrderAttachmentRules.fileProblem(contentType: 'application/pdf', size: 6 * 1024 * 1024), OrderAttachmentRules.sizeMessage);
      expect(OrderAttachmentRules.fileProblem(contentType: null, size: 1000), OrderAttachmentRules.typeMessage);
      expect(OrderAttachmentRules.fileProblem(contentType: 'application/pdf', size: 0), OrderAttachmentRules.typeMessage, reason: 'an empty file');
    });

    test('stored under the customer, with the extension of its type', () {
      String path(String type) => OrderAttachmentRules.storagePath(uid: 'u1', contentType: type, millis: 1765114092082, random: 'ab12cd34');
      expect(path('image/jpeg'), 'order_attachments/u1/1765114092082_ab12cd34.jpg');
      expect(path('image/png'), 'order_attachments/u1/1765114092082_ab12cd34.png');
      expect(path('image/webp'), 'order_attachments/u1/1765114092082_ab12cd34.webp');
      expect(path('application/pdf'), 'order_attachments/u1/1765114092082_ab12cd34.pdf');
    });

    test('its name: 120 characters at most, with its extension', () {
      expect(OrderAttachmentRules.shortName('Ordonnance.pdf', 'application/pdf'), 'Ordonnance.pdf');
      expect(OrderAttachmentRules.shortName('/storage/emulated/0/Download/Ordonnance.pdf', 'application/pdf'), 'Ordonnance.pdf');
      expect(OrderAttachmentRules.shortName('  ', 'image/jpeg'), 'document.jpg');
      final String long = OrderAttachmentRules.shortName('${'a' * 200}.pdf', 'application/pdf');
      expect((long.length, long.endsWith('.pdf')), (120, true));
      final String emoji = OrderAttachmentRules.shortName('${'b' * 115}😀😀😀.jpeg', 'image/jpeg');
      expect(emoji.length, lessThanOrEqualTo(120));
      expect(emoji.endsWith('.jpeg'), isTrue);
      expect(emoji.runes.every((int rune) => rune < 0xD800 || rune > 0xDFFF), isTrue, reason: 'no emoji cut in two');
      expect(OrderAttachmentRules.shortName('x' * 130, 'application/pdf').length, 120, reason: 'without an extension');
    });

    test('on the order: its link, name, type, size and time', () {
      expect(_pdf().toJson(), {'url': _url, 'name': 'Ordonnance.pdf', 'type': 'application/pdf', 'size': 482133, 'uploadedAt': '2026-12-07T13:28:12.082Z'});
      expect(OrderAttachment.fromJson(_pdf().toJson())!.toJson(), _pdf().toJson());
      for (final Object? none in [null, 'x', const <String, dynamic>{}, const {'url': ''}, const {'url': 3}]) {
        expect(OrderAttachment.fromJson(none), isNull, reason: '$none');
      }
      final OrderAttachment sparse = OrderAttachment.fromJson({'url': _url.replaceFirst('.pdf', '.jpg'), 'size': '2048'})!;
      expect((sparse.name, sparse.type, sparse.size, sparse.isImage), ('document', 'image/jpeg', 2048, true));
      expect(OrderAttachment.fromJson({'url': _url})!.type, 'application/pdf');
      expect(_pdf().isImage, isFalse);
    });

    test('the order keeps it, and no customer save writes it again', () {
      final OrderModel order = OrderModel.fromJson({'id': 'o1', 'attachment': _pdf().toJson()});
      expect(order.attachment?.name, 'Ordonnance.pdf');
      expect(order.toJson().containsKey('attachment'), isFalse);
      expect(OrderModel.fromJson({'id': 'o2'}).attachment, isNull);
    });
  });

  test('placing the order: never while the document uploads, nor without the one required', () {
    expect(OrderAttachmentRules.placeOrderProblem(mode: AttachmentMode.optional, uploading: true, attached: true), OrderAttachmentRules.waitMessage);
    expect(OrderAttachmentRules.placeOrderProblem(mode: AttachmentMode.required, uploading: false, attached: false), OrderAttachmentRules.requiredMessage);
    expect(OrderAttachmentRules.placeOrderProblem(mode: AttachmentMode.required, uploading: false, attached: true), isNull);
    expect(OrderAttachmentRules.placeOrderProblem(mode: AttachmentMode.optional, uploading: false, attached: false), isNull);
    expect(OrderAttachmentRules.placeOrderProblem(mode: AttachmentMode.off, uploading: false, attached: false), isNull);
  });

  group('the cart', () {
    late List<PickedDocument> sent;
    late Future<OrderAttachment> Function(PickedDocument file) upload;

    setUp(() {
      EasyLoading.instance.animationDuration = Duration.zero;
      sent = [];
      upload = (PickedDocument file) async => OrderAttachment(url: _url, name: file.name, type: file.contentType!, size: file.size, uploadedAt: '2026-12-07T13:28:12.082Z');
      CartController.uploadAttachment = (PickedDocument file) {
        sent.add(file);
        return upload(file);
      };
    });

    tearDown(() {
      CartController.uploadAttachment = OrderAttachmentUpload.send;
      CartController.pickDocument = OrderAttachmentUpload.pick;
      Get.reset();
    });

    Future<void> host(WidgetTester tester) => tester.pumpWidget(
      GetMaterialApp(theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()),
    );

    PickedDocument file(String name, String? type, int size) => PickedDocument(name: name, size: size, contentType: type, path: '/tmp/$name');

    testWidgets('a GIF or a 6 MB file is refused before anything is sent', (tester) async {
      await host(tester);
      final CartController cart = CartController()..attachmentMode.value = AttachmentMode.optional;
      await cart.attachFile(file('anim.gif', null, 1000));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(OrderAttachmentRules.typeMessage), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await cart.attachFile(file('scan.pdf', 'application/pdf', 6 * 1024 * 1024));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(OrderAttachmentRules.sizeMessage), findsOneWidget);
      expect(sent, isEmpty);
      expect(cart.attachment.value, isNull);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a document is sent at once; a photo keeps its preview', (tester) async {
      await host(tester);
      final CartController cart = CartController()..attachmentMode.value = AttachmentMode.required;
      expect(cart.attachmentProblem, OrderAttachmentRules.requiredMessage);
      final Completer<OrderAttachment> answer = Completer<OrderAttachment>();
      upload = (_) => answer.future;
      final Future<void> sending = cart.attachFile(file('prescription.jpg', 'image/jpeg', 300000));
      expect(cart.attachmentUploading.value, isTrue);
      expect(cart.attachmentProblem, OrderAttachmentRules.waitMessage);
      answer.complete(_photo());
      await sending;
      expect(cart.attachmentUploading.value, isFalse);
      expect(cart.attachment.value?.name, 'prescription.jpg');
      expect(cart.attachmentPreview.value, '/tmp/prescription.jpg');
      expect(cart.attachmentProblem, isNull);
      // A PDF has no preview; it replaces the photo once sent.
      upload = (PickedDocument f) async => _pdf();
      await cart.attachFile(file('Ordonnance.pdf', 'application/pdf', 482133));
      expect((cart.attachment.value?.name, cart.attachmentPreview.value), ('Ordonnance.pdf', null));
      expect(sent.map((PickedDocument f) => f.name), ['prescription.jpg', 'Ordonnance.pdf']);
    });

    testWidgets('a document that could not be sent says so and leaves the one attached', (tester) async {
      await host(tester);
      final CartController cart = CartController()..attachmentMode.value = AttachmentMode.optional;
      await cart.attachFile(file('Ordonnance.pdf', 'application/pdf', 482133));
      upload = (_) async => throw Exception('offline');
      await cart.attachFile(file('other.pdf', 'application/pdf', 1000));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(OrderAttachmentRules.failedMessage), findsOneWidget);
      expect(cart.attachment.value?.name, 'Ordonnance.pdf');
      expect(cart.attachmentUploading.value, isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('no access to the camera or the files says so; a cancelled pick does nothing', (tester) async {
      await host(tester);
      final CartController cart = CartController()..attachmentMode.value = AttachmentMode.optional;
      final List<AttachmentSource> asked = [];
      CartController.pickDocument = (AttachmentSource source) async {
        asked.add(source);
        if (source == AttachmentSource.camera) throw Exception('camera denied');
        return null;
      };
      await cart.pickAttachment(AttachmentSource.camera);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text("Could not open your files. Check that the app may access them, then try again."), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await cart.pickAttachment(AttachmentSource.files);
      expect(asked, [AttachmentSource.camera, AttachmentSource.files]);
      expect(sent, isEmpty);
      expect(cart.attachment.value, isNull);
    });

    test('the order carries the document, the same for every payment, unless the section no longer asks', () {
      final CartController cart = CartController()..attachmentMode.value = AttachmentMode.optional;
      expect(cart.attachmentFields, isEmpty);
      final String before = cart.how;
      cart.attachment.value = _pdf();
      expect(cart.attachmentFields, {'attachment': _pdf().toJson()});
      expect(cart.how, isNot(before), reason: 'another document makes another order');
      cart.attachmentMode.value = AttachmentMode.off;
      expect(cart.attachmentFields, isEmpty);
    });

    test('the document stays while the order is being placed', () {
      final CartController cart = CartController()..attachment.value = _pdf();
      cart.isOrderPlaced.value = true;
      cart.removeAttachment();
      expect(cart.attachment.value, isNotNull);
      cart.isOrderPlaced.value = false;
      cart.removeAttachment();
      expect(cart.attachment.value, isNull);
    });
  });

  group('the checkout field', () {
    Future<void> pump(WidgetTester tester, OrderAttachmentField field, {Locale locale = const Locale('en', 'US')}) => tester.pumpWidget(
      GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
        locale: locale,
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: field)),
      ),
    );

    OrderAttachmentField field(AttachmentMode mode, {OrderAttachment? document, bool uploading = false, bool busy = false, List<AttachmentSource>? picked, List<String>? removed}) => OrderAttachmentField(
      mode: mode,
      document: document,
      previewPath: null,
      uploading: uploading,
      busy: busy,
      onPick: (AttachmentSource source) => picked?.add(source),
      onRemove: () => removed?.add('removed'),
    );

    tearDown(Get.reset);

    testWidgets('a section set to off shows nothing', (tester) async {
      await pump(tester, field(AttachmentMode.off));
      expect(find.textContaining('Attached Document', findRichText: true), findsNothing);
      expect(find.text('Camera'), findsNothing);
    });

    testWidgets('optional: the title says so, with the help and three ways to pick', (tester) async {
      final List<AttachmentSource> picked = [];
      await pump(tester, field(AttachmentMode.optional, picked: picked));
      expect(find.textContaining('Attached Document (optional)', findRichText: true), findsOneWidget);
      expect(find.text(OrderAttachmentRules.help), findsOneWidget);
      await tester.tap(find.text('Camera'));
      await tester.tap(find.text('Gallery'));
      await tester.tap(find.text('Files'));
      expect(picked, [AttachmentSource.camera, AttachmentSource.gallery, AttachmentSource.files]);
    });

    testWidgets('required: a red star', (tester) async {
      await pump(tester, field(AttachmentMode.required));
      expect(find.textContaining('Attached Document *', findRichText: true), findsOneWidget);
      expect(find.textContaining('(optional)', findRichText: true), findsNothing);
    });

    testWidgets('while it uploads, then its name with Remove', (tester) async {
      await pump(tester, field(AttachmentMode.required, uploading: true));
      expect(find.text(OrderAttachmentRules.uploading), findsOneWidget);
      expect(find.text('Camera'), findsNothing);
      final List<String> removed = [];
      await pump(tester, field(AttachmentMode.required, document: _pdf(), removed: removed));
      expect(find.text('Ordonnance.pdf'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      expect(removed, ['removed']);
      await pump(tester, field(AttachmentMode.required, document: _pdf(), removed: removed, busy: true));
      await tester.tap(find.text('Remove'));
      expect(removed, ['removed'], reason: 'not while the order is being placed');
    });

    testWidgets('in French', (tester) async {
      await pump(tester, field(AttachmentMode.optional), locale: const Locale('fr', 'FR'));
      expect(find.textContaining('Document joint (facultatif)', findRichText: true), findsOneWidget);
      expect(find.text('Une photo ou un PDF, 5 Mo au maximum (par exemple une ordonnance).'), findsOneWidget);
      await pump(tester, field(AttachmentMode.optional, document: _pdf()), locale: const Locale('fr', 'FR'));
      expect(find.text('Retirer'), findsOneWidget);
    });

    testWidgets('in Arabic', (tester) async {
      await pump(tester, field(AttachmentMode.required), locale: const Locale('ar', 'AR'));
      expect(find.textContaining('مستند مرفق *', findRichText: true), findsOneWidget);
    });
  });

  group('my orders', () {
    final Future<bool> Function(Uri url) realLaunch = OrderAttachmentOpener.launch;
    late List<Uri> launched;
    late bool opens;

    tearDown(() => OrderAttachmentOpener.launch = realLaunch);

    setUp(() {
      EasyLoading.instance.animationDuration = Duration.zero;
      launched = [];
      opens = true;
      OrderAttachmentOpener.launch = (Uri url) async {
        launched.add(url);
        return opens;
      };
    });

    tearDown(Get.reset);

    Future<void> pump(WidgetTester tester, OrderAttachment document) => tester.pumpWidget(
      GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS},
        locale: const Locale('en', 'US'),
        builder: EasyLoading.init(),
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: OrderAttachmentTile(document: document))),
      ),
    );

    testWidgets('the order shows its document; Open opens a PDF', (tester) async {
      await pump(tester, _pdf());
      expect(find.text('Attached Document'), findsOneWidget);
      expect(find.text('Ordonnance.pdf'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(launched, [Uri.parse(_url)]);
    });

    testWidgets('a PDF that cannot be opened says so', (tester) async {
      opens = false;
      await pump(tester, _pdf());
      await tester.tap(find.text('Ordonnance.pdf'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(OrderAttachmentRules.notOpenedMessage), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a photo opens in the app', (tester) async {
      await pump(tester, _photo());
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(OrderAttachmentPhoto), findsOneWidget);
      expect(launched, isEmpty);
      await tester.tap(find.byTooltip('Close'));
      // It closes in 300 ms (GetX's dialogs), then leaves on the next frame.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(OrderAttachmentPhoto), findsNothing);
    });
  });

  test('every text in English, French and Arabic, with the spec\'s words', () {
    for (final String key in const [
      OrderAttachmentRules.title,
      OrderAttachmentRules.optional,
      OrderAttachmentRules.help,
      OrderAttachmentRules.requiredMessage,
      OrderAttachmentRules.uploading,
      OrderAttachmentRules.waitMessage,
      OrderAttachmentRules.typeMessage,
      OrderAttachmentRules.sizeMessage,
      OrderAttachmentRules.failedMessage,
      OrderAttachmentRules.notOpenedMessage,
      OrderAttachmentRules.removeKey,
      OrderAttachmentRules.openKey,
    ]) {
      expect((enUS.containsKey(key), frFR.containsKey(key), arAR.containsKey(key)), (true, true, true), reason: key);
    }
    expect((enUS[OrderAttachmentRules.removeKey], enUS[OrderAttachmentRules.openKey]), ('Remove', 'Open'));
    expect((frFR[OrderAttachmentRules.title], frFR[OrderAttachmentRules.optional], frFR[OrderAttachmentRules.removeKey], frFR[OrderAttachmentRules.openKey]), ('Document joint', '(facultatif)', 'Retirer', 'Ouvrir'));
    expect((arAR[OrderAttachmentRules.title], arAR[OrderAttachmentRules.removeKey], arAR[OrderAttachmentRules.openKey]), ('مستند مرفق', 'إزالة', 'فتح'));
  });

  test('one rules file in the customer and store apps', () {
    expect(File('../vendor/lib/utils/order_attachment.dart').readAsStringSync(), File('lib/utils/order_attachment.dart').readAsStringSync());
  });
}
