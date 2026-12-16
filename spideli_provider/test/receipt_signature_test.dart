import 'dart:convert';

import 'package:spideliprovider/utils/receipt_signature.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Spec F65: the admin's signature (`settings/receipt_signature`) at the
/// bottom of every receipt. The same test in the five apps.
void main() {
  // A 1 x 1 PNG, and the start of a JPEG.
  const String png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
  final String jpeg = base64.encode([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]);
  const String pngUri = 'data:image/png;base64,$png';
  Map<String, dynamic> doc({Object? enabled = true, Object? name = 'Spideli SA', Object? title = 'Direction', Object? image = pngUri}) => {
    'enabled': enabled,
    'name': name,
    'title': title,
    'image': image,
  };

  setUp(() => ReceiptSignature.last = ReceiptSignature.none);

  group('what the admin set', () {
    test('only a real true shows it', () {
      expect(ReceiptSignature.fromData(doc()).isShown, isTrue);
      for (final Object? enabled in [false, null, 'true', 1]) {
        expect(ReceiptSignature.fromData(doc(enabled: enabled)).isShown, isFalse, reason: '$enabled');
      }
      expect(ReceiptSignature.fromData(null).isShown, isFalse);
      expect(ReceiptSignature.fromData('odd').isShown, isFalse);
    });

    test('an image or a name shows it; a title alone does not', () {
      final ReceiptSignature full = ReceiptSignature.fromData(doc());
      expect(full.name, 'Spideli SA');
      expect(full.title, 'Direction');
      expect(full.image, isNotNull);
      expect(ReceiptSignature.fromData(doc(image: '')).isShown, isTrue, reason: 'name and title');
      expect(ReceiptSignature.fromData(doc(name: '', title: '')).isShown, isTrue, reason: 'image only');
      expect(ReceiptSignature.fromData(doc(name: '', image: '')).isShown, isFalse, reason: 'title only');
      expect(ReceiptSignature.fromData(doc(name: '  ', image: null)).isShown, isFalse, reason: 'blank name');
    });

    test('a name or title is trimmed and kept to 80 characters', () {
      final ReceiptSignature s = ReceiptSignature.fromData(doc(name: '  Spideli SA  ', title: 'D' * 120));
      expect(s.name, 'Spideli SA');
      expect(s.title.length, 80);
      expect(ReceiptSignature.fromData(doc(name: 42)).name, '');
    });

    test('only a PNG or JPEG data image is taken', () {
      expect(ReceiptSignature.decodeImage(pngUri), isNotNull);
      expect(ReceiptSignature.decodeImage('data:image/jpeg;base64,$jpeg'), isNotNull);
      // Line breaks inside the base64 are allowed.
      expect(ReceiptSignature.decodeImage('data:image/png;base64,${png.substring(0, 20)}\n${png.substring(20)}'), isNotNull);
      for (final Object? value in [
        'data:image/gif;base64,R0lGODlhAQABAAAAACw=',
        'data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=',
        'https://example.com/signature.png',
        'data:image/png;base64,${base64.encode(utf8.encode('not an image'))}',
        'data:image/png;base64,%%%',
        'DATA:IMAGE/PNG;BASE64,$png',
        42,
        null,
      ]) {
        expect(ReceiptSignature.decodeImage(value), isNull, reason: '$value');
      }
      // A bad image leaves the name and the title.
      final ReceiptSignature s = ReceiptSignature.fromData(doc(image: 'https://example.com/signature.png'));
      expect(s.isShown, isTrue);
      expect(s.image, isNull);
    });

    test('a receipt shared as text carries the name and the title', () {
      expect(ReceiptSignature.fromData(doc()).textLines, 'Spideli SA\nDirection');
      expect(ReceiptSignature.fromData(doc(title: '')).textLines, 'Spideli SA');
      expect(ReceiptSignature.fromData(doc(enabled: false)).textLines, '');
    });

    test('the image is about 60 high and at most 180 wide, in proportion', () {
      expect(ReceiptSignature.imageSize(100, 100), const Size(60, 60));
      expect(ReceiptSignature.imageSize(300, 100), const Size(180, 60));
      expect(ReceiptSignature.imageSize(600, 100), const Size(180, 30));
      expect(ReceiptSignature.imageSize(50, 200), const Size(15, 60));
    });
  });

  group('reading it', () {
    late FakeFirebaseFirestore db;
    setUp(() {
      db = FakeFirebaseFirestore();
      ReceiptSignature.db = () => db;
    });

    test('a receipt about to be made reads the current signature', () async {
      expect((await ReceiptSignature.fetch()).isShown, isFalse, reason: 'no document yet');
      await db.doc(ReceiptSignature.path).set(doc());
      final ReceiptSignature s = await ReceiptSignature.fetch();
      expect(s.name, 'Spideli SA');
      expect(ReceiptSignature.last.name, 'Spideli SA');
      await db.doc(ReceiptSignature.path).set(doc(enabled: false));
      expect((await ReceiptSignature.fetch()).isShown, isFalse, reason: 'switched off: receipts as before');
    });

    testWidgets('the block on a receipt follows the admin', (tester) async {
      await db.doc(ReceiptSignature.path).set(doc());
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ReceiptSignatureBlock())));
      await tester.pump();
      expect(find.text('Spideli SA'), findsOneWidget);
      expect(find.text('Direction'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);

      await db.doc(ReceiptSignature.path).set(doc(image: ''));
      await tester.pump();
      expect(find.byType(Image), findsNothing, reason: 'image removed: the name and the title stay');
      expect(find.text('Spideli SA'), findsOneWidget);

      await db.doc(ReceiptSignature.path).set(doc(enabled: false));
      await tester.pump();
      expect(find.text('Spideli SA'), findsNothing, reason: 'switched off');
    });
  });

  testWidgets('the block sits at the end of the line: right, and left in Arabic', (tester) async {
    final ReceiptSignature s = ReceiptSignature.fromData(doc());
    Future<double> nameLeft(TextDirection direction) async {
      await tester.pumpWidget(MaterialApp(
        home: Directionality(textDirection: direction, child: Scaffold(body: ListView(children: [ReceiptSignatureBlock(signature: s)]))),
      ));
      return tester.getTopLeft(find.text('Spideli SA')).dx;
    }

    final double width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(await nameLeft(TextDirection.ltr), greaterThan(width / 2));
    expect(await nameLeft(TextDirection.rtl), lessThan(width / 2));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ReceiptSignatureBlock(signature: ReceiptSignature.fromData(doc(enabled: false))))));
    expect(find.byType(Text), findsNothing);
  });

  group('on a PDF', () {
    String textOf(List<int> bytes, int page) {
      final PdfDocument read = PdfDocument(inputBytes: bytes);
      final String text = PdfTextExtractor(read).extractText(startPageIndex: page, endPageIndex: page);
      read.dispose();
      return text;
    }

    test('the block goes under the content, the name then the title', () {
      final PdfDocument document = PdfDocument();
      final PdfPage page = document.pages.add();
      final ({PdfPage page, double y}) end = ReceiptSignature.fromData(doc()).drawPdf(document, page, 100);
      expect(end.page, same(page));
      expect(end.y, greaterThan(100 + 18 + 60));
      final List<int> bytes = document.saveSync();
      document.dispose();
      final String text = textOf(bytes, 0);
      expect(text, contains('Spideli SA'));
      expect(text, contains('Direction'));
      expect(text.indexOf('Spideli SA'), lessThan(text.indexOf('Direction')));
    });

    test('a block that does not fit moves whole to a new page', () {
      final PdfDocument document = PdfDocument();
      final PdfPage page = document.pages.add();
      final double bottom = page.getClientSize().height;
      final ({PdfPage page, double y}) end = ReceiptSignature.fromData(doc()).drawPdf(document, page, bottom - 20);
      expect(document.pages.count, 2);
      expect(end.page, isNot(same(page)));
      final List<int> bytes = document.saveSync();
      document.dispose();
      expect(textOf(bytes, 0), isNot(contains('Spideli SA')));
      expect(textOf(bytes, 1), contains('Spideli SA'));
    });

    test('off, nothing is drawn and the content goes on where it was', () {
      final PdfDocument document = PdfDocument();
      final PdfPage page = document.pages.add();
      final ({PdfPage page, double y}) end = ReceiptSignature.fromData(doc(enabled: false)).drawPdf(document, page, 700);
      expect(end.y, 700);
      expect(document.pages.count, 1);
      document.dispose();
    });

    test('a name outside Latin-1 still prints, as the rest of the receipt does', () {
      final PdfDocument document = PdfDocument();
      final ReceiptSignature s = ReceiptSignature.fromData(doc(name: 'Spideli – Société', image: ''));
      s.drawPdf(document, document.pages.add(), 0);
      final List<int> bytes = document.saveSync();
      document.dispose();
      expect(textOf(bytes, 0), contains('Spideli - Soci'));
    });
  });
}
