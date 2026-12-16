// F65: the signature at the bottom of the receipts the app e-mails itself.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/receipt_signature_mail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mailer/mailer.dart';
// The library's own renderer: what a mail server receives.
// ignore: implementation_imports
import 'package:mailer/src/mime/mime.dart';
// ignore: implementation_imports
import 'package:mailer/src/smtp/capabilities.dart';

/// A PNG header of [w] x [h] pixels (enough for the size and type checks).
Uint8List png(int w, int h) {
  final ByteData d = ByteData(33);
  const List<int> magic = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52];
  for (int i = 0; i < magic.length; i++) {
    d.setUint8(i, magic[i]);
  }
  d.setUint32(16, w);
  d.setUint32(20, h);
  return d.buffer.asUint8List();
}

/// A JPEG start with an APP0 segment, then the frame header of [w] x [h].
Uint8List jpeg(int w, int h) => Uint8List.fromList([
      0xFF, 0xD8, //
      0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
      0xFF, 0xC0, 0x00, 0x11, 0x08, h >> 8, h & 0xFF, w >> 8, w & 0xFF, 0x03, 0x01, 0x22, 0x00,
      0xFF, 0xD9,
    ]);

Future<List<int>> bytesOf(Attachment a) async => (await a.asStream().toList()).expand((b) => b).toList();

void main() {
  const String template = '<html><body><p>Your order {orderid}</p></BODY></html>';

  test('the block goes before </body>: image inline, the name in bold, then the title', () async {
    final Uint8List image = png(400, 100);
    final ReceiptSignatureMail signed = ReceiptSignatureMail.sign(template, ReceiptSignature(name: 'Awa <Ndiaye> & Co', title: 'Directrice générale', image: image));

    expect(signed.html, startsWith('<html><body><p>Your order {orderid}</p><div style="max-width:600px;margin:24px auto 0;text-align:right">'));
    expect(signed.html, endsWith('</div></BODY></html>'));
    // 400 x 100 at 60 high would be 240 wide: held to 180 x 45.
    expect(signed.html, contains('<img src="cid:${ReceiptSignatureMail.cid}" width="180" height="45"'));
    expect(signed.html, contains('font-weight:bold;font-size:13px;color:#222222">Awa &lt;Ndiaye&gt; &amp; Co</div>'));
    expect(signed.html, contains('color:#777777">Directrice générale</div>'));
    expect(signed.html.indexOf('<img'), lessThan(signed.html.indexOf('Awa &lt;')));
    expect(signed.html.indexOf('Awa &lt;'), lessThan(signed.html.indexOf('Directrice')));

    expect(signed.attachments, hasLength(1));
    final Attachment a = signed.attachments.single;
    expect(a.location, Location.inline);
    expect(a.cid, ReceiptSignatureMail.cid);
    expect(a.contentType, 'image/png');
    expect(a.fileName, 'signature.png');
    // Read twice: each read gives the whole picture.
    expect(await bytesOf(a), image);
    expect(await bytesOf(a), image);
  });

  test('a JPEG keeps its type and its proportions; no </body> puts the block at the end', () {
    final ReceiptSignatureMail signed = ReceiptSignatureMail.sign('<p>Top-up of 5000 FCFA</p>', ReceiptSignature(image: jpeg(100, 200)));
    expect(signed.html, startsWith('<p>Top-up of 5000 FCFA</p><div style="max-width:600px'));
    expect(signed.html, endsWith('</div>'));
    // 100 x 200 at 60 high: 30 wide.
    expect(signed.html, contains('width="30" height="60"'));
    expect(signed.html, isNot(contains('font-weight:bold')), reason: 'no name, no title');
    expect(signed.attachments.single.contentType, 'image/jpeg');
    expect(signed.attachments.single.fileName, 'signature.jpg');
  });

  test('a name only: no picture, no attachment', () {
    final ReceiptSignatureMail signed = ReceiptSignatureMail.sign(template, const ReceiptSignature(name: 'Awa Ndiaye'));
    expect(signed.html, contains('>Awa Ndiaye</div></div></BODY>'));
    expect(signed.html, isNot(contains('<img')));
    expect(signed.attachments, isEmpty);
  });

  test('off (nothing to show): the e-mail is unchanged', () {
    final ReceiptSignatureMail signed = ReceiptSignatureMail.sign(template, ReceiptSignature.none);
    expect(signed.html, template);
    expect(signed.attachments, isEmpty);
    // A title alone is not shown either (spec: an image or a name).
    expect(ReceiptSignatureMail.sign(template, const ReceiptSignature(title: 'Directrice')).html, template);
  });

  test('a picture whose size cannot be read is held to 60 high', () {
    // PNG and JPEG magic bytes, but cut before the size.
    final Uint8List cut = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x08, 0, 0, 0, 0, 0, 0]);
    expect(ReceiptSignatureMail.pixelSize(cut), isNull);
    final ReceiptSignatureMail signed = ReceiptSignatureMail.sign(template, ReceiptSignature(image: cut));
    expect(signed.html, contains('height="60" alt="" style="display:inline-block;border:0;height:60px;max-width:180px"'));
    expect(signed.attachments, hasLength(1));
  });

  test('the size comes from the header the admin panel saves', () {
    expect(ReceiptSignatureMail.pixelSize(png(321, 123)), const Size(321, 123));
    expect(ReceiptSignatureMail.pixelSize(jpeg(1024, 512)), const Size(1024, 512));
    // Through the stored data URL, as the apps read it.
    final ReceiptSignature read = ReceiptSignature.fromData({'enabled': true, 'image': 'data:image/png;base64,${base64.encode(png(90, 30))}'});
    expect(ReceiptSignatureMail.pixelSize(read.image!), const Size(90, 30));
  });

  test('sent as Constant.sendMail sends it: the picture travels inline, with its content id', () async {
    final Uint8List image = png(120, 60);
    final ReceiptSignatureMail signed = ReceiptSignatureMail.sign(template, ReceiptSignature(name: 'Awa Ndiaye', image: image));
    final Message message = Message()
      ..from = const Address('shop@spideli.test', 'Spideli')
      ..recipients = ['amina.diallo@spideli.test']
      ..subject = 'Order placed'
      ..text = signed.html
      ..html = signed.html
      ..attachments = [...signed.attachments];
    final List<int> raw = (await MimeMessage(message).data(const Capabilities()).toList()).expand((b) => b).toList();
    final String mime = utf8.decode(raw, allowMalformed: true).replaceAll('\r\n', '\n');

    // Text, then the HTML with its picture as one related part.
    expect(mime, contains('content-type: multipart/alternative'));
    expect(mime, contains('content-type: multipart/related'));
    expect(mime, contains('content-type: image/png\ncontent-transfer-encoding: base64\ncontent-id: <${ReceiptSignatureMail.cid}>\ncontent-disposition: inline; filename="signature.png"'));
    // The picture's bytes, base64 as the server gets them.
    expect(mime.replaceAll('\n', ''), contains(base64.encode(image)));
    // The HTML part shows the picture by its content id, then the name.
    const String htmlHead = 'content-type: text/html; charset=utf-8\ncontent-transfer-encoding: base64\n\n';
    final int from = mime.indexOf(htmlHead) + htmlHead.length;
    final String html = utf8.decode(base64.decode(mime.substring(from, mime.indexOf('\n\n', from)).replaceAll('\n', '')));
    expect(html, contains('<img src="cid:${ReceiptSignatureMail.cid}" width="120" height="60"'));
    expect(html, contains('>Awa Ndiaye</div></div></BODY></html>'));
  });
}
