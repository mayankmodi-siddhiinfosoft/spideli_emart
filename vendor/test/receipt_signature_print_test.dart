import 'dart:convert';
import 'dart:typed_data';

import 'package:esc_pos_utils/esc_pos_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:vendor/utils/receipt_signature.dart';
import 'package:vendor/utils/receipt_signature_print.dart';

/// Spec F65 on the Store's printed ticket (Bluetooth ESC/POS printer).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Generator generator;
  setUpAll(() async => generator = Generator(PaperSize.mm80, await CapabilityProfile.load()));

  // 40 x 20: ink on the left half; the right half transparent, with the ink's
  // colour under it (as a signature PNG from the admin may be).
  Uint8List png() {
    final img.Image picture = img.Image(40, 20);
    for (int y = 0; y < 20; y++) {
      for (int x = 0; x < 40; x++) {
        picture.setPixel(x, y, img.getColor(20, 40, 110, x < 20 ? 255 : 0));
      }
    }
    return Uint8List.fromList(img.encodePng(picture));
  }

  bool has(List<int> bytes, List<int> part) {
    for (int i = 0; i + part.length <= bytes.length; i++) {
      int j = 0;
      while (j < part.length && bytes[i + j] == part[j]) {
        j++;
      }
      if (j == part.length) return true;
    }
    return false;
  }

  // ESC * with the high-density byte: esc_pos_utils' image command.
  const List<int> imageCommand = [0x1B, 0x2A, 33];

  test('the image, the name and the title at the end of the ticket', () {
    final List<int> bytes = receiptSignatureTicket(generator, ReceiptSignature(name: 'Spideli SA', title: 'Direction', image: png()));
    expect(has(bytes, imageCommand), isTrue);
    expect(has(bytes, latin1.encode('Spideli SA')), isTrue);
    expect(has(bytes, latin1.encode('Direction')), isTrue);
  });

  test('without an image, the name and the title; off, nothing', () {
    final List<int> bytes = receiptSignatureTicket(generator, const ReceiptSignature(name: 'Spideli SA', title: 'Direction'));
    expect(has(bytes, imageCommand), isFalse);
    expect(has(bytes, latin1.encode('Spideli SA')), isTrue);
    expect(receiptSignatureTicket(generator, ReceiptSignature.none), isEmpty);
  });

  test('a transparent pixel prints as paper, and the size is the PDF one', () {
    final img.Image p = printableSignature(png())!;
    final int paper = p.getPixel(p.width - 2, p.height ~/ 2);
    final int ink = p.getPixel(2, p.height ~/ 2);
    expect([img.getRed(paper), img.getGreen(paper), img.getBlue(paper)], [255, 255, 255]);
    expect(img.getRed(ink), lessThan(100));
    // 40 x 20 is drawn 120 x 60 pt; a 203 dpi head has 203 / 72 dots a point.
    expect(p.height, (60 * 203 / 72).round());
    expect(p.width, (120 * 203 / 72).round());
    expect(printableSignature(Uint8List.fromList([1, 2, 3])), isNull);
  });

  test('a name outside Latin-1 does not stop the print', () {
    final List<int> bytes = receiptSignatureTicket(generator, const ReceiptSignature(name: 'Spideli – سبيدلي'));
    expect(has(bytes, latin1.encode('Spideli - ')), isTrue);
  });

  test('written as the ticket writes it: a bullet as ".", a character that is not seen left out', () {
    final List<int> bytes = receiptSignatureTicket(generator, const ReceiptSignature(name: 'Spideli \u2022 SA', title: 'Direction\u200B g\u00E9n\u00E9rale\u200F'));
    expect(has(bytes, latin1.encode('Spideli . SA')), isTrue);
    expect(has(bytes, latin1.encode('Direction g\u00E9n\u00E9rale\n')), isTrue);
  });
}
