import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:esc_pos_utils/esc_pos_utils.dart';
import 'package:image/image.dart' as img;

import 'pdf_latin1.dart';
import 'receipt_signature.dart';

/// Spec F65 on the Store's printed ticket (ESC/POS, Bluetooth printer): the
/// signature image, then the name in bold and the title, at the right of the
/// ticket, as on the PDF receipt. Nothing when the signature is off.
List<int> receiptSignatureTicket(Generator generator, ReceiptSignature signature) {
  if (!signature.isShown) return const [];
  final List<int> bytes = [...generator.feed(1)];
  final img.Image? picture = signature.image == null ? null : printableSignature(signature.image!);
  if (picture != null) bytes.addAll(generator.image(picture, align: PosAlign.right));
  if (signature.name.isNotEmpty) bytes.addAll(generator.text(_printable(signature.name), styles: const PosStyles(align: PosAlign.right, bold: true)));
  if (signature.title.isNotEmpty) bytes.addAll(generator.text(_printable(signature.title), styles: const PosStyles(align: PosAlign.right)));
  return bytes;
}

/// Printer dots in a PDF point (a 203 dpi head).
const double _dotsPerPoint = 203 / 72;

/// The signature as the printer takes it: on white (a printer prints a
/// transparent pixel by its colour, so a transparent PNG came out as a black
/// block) and the size it has on the PDF, about 60 pt high and at most 180 pt
/// wide. Null when it cannot be read.
img.Image? printableSignature(Uint8List bytes) {
  final img.Image? source;
  try {
    source = img.decodeImage(bytes);
  } catch (_) {
    return null;
  }
  if (source == null || source.width == 0 || source.height == 0) return null;
  final Size size = ReceiptSignature.imageSize(source.width.toDouble(), source.height.toDouble());
  final int width = (size.width * _dotsPerPoint).round();
  final int height = (size.height * _dotsPerPoint).round();
  final img.Image resized = img.copyResize(source, width: width, height: height, interpolation: img.Interpolation.average);
  final img.Image white = img.fill(img.Image(width, height), img.getColor(255, 255, 255));
  return img.drawImage(white, resized);
}

/// The printer writes Latin-1 only; anything else becomes "?".
String _printable(String s) => String.fromCharCodes(pdfLatin1(s).runes.map((r) => r <= 0xFF ? r : 0x3F));
