import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:customer/utils/receipt_signature.dart';
import 'package:mailer/mailer.dart';

/// F65: the admin's signature at the bottom of a receipt the app e-mails
/// itself (the order, service booking and wallet top-up e-mails): the same
/// block as on screen, right-aligned after the admin's text. The image goes
/// as an inline attachment, since mail apps block `data:` images. The
/// e-mail is unchanged while the signature is off.
class ReceiptSignatureMail {
  const ReceiptSignatureMail._(this.html, this.attachments);

  /// The e-mail's HTML, with the block before `</body>` (or at the end).
  final String html;

  /// The signature image to send inline, or nothing.
  final List<Attachment> attachments;

  /// The image's content id; the block shows it as `cid:` + this.
  static const String cid = 'receipt-signature@spideli';

  static ReceiptSignatureMail sign(String html, ReceiptSignature signature) {
    if (!signature.isShown) return ReceiptSignatureMail._(html, const []);
    final List<String> parts = [];
    final List<Attachment> attachments = [];
    final Uint8List? image = signature.image;
    if (image != null) {
      final bool png = image[0] == 0x89;
      final Size? pixels = pixelSize(image);
      if (pixels != null) {
        final Size size = ReceiptSignature.imageSize(pixels.width, pixels.height);
        final int w = size.width.round(), h = size.height.round();
        parts.add('<img src="cid:$cid" width="$w" height="$h" alt="" style="display:inline-block;border:0;width:${w}px;height:${h}px">');
      } else {
        parts.add('<img src="cid:$cid" height="60" alt="" style="display:inline-block;border:0;height:60px;max-width:180px">');
      }
      attachments.add(_InlineImage(image, png ? 'image/png' : 'image/jpeg', png ? 'signature.png' : 'signature.jpg'));
    }
    if (signature.name.isNotEmpty) {
      parts.add('<div style="font-weight:bold;font-size:13px;color:#222222">${htmlEscape.convert(signature.name)}</div>');
    }
    if (signature.title.isNotEmpty) {
      parts.add('<div style="font-size:12px;color:#777777">${htmlEscape.convert(signature.title)}</div>');
    }
    final String block = '<div style="max-width:600px;margin:24px auto 0;text-align:right">${parts.join()}</div>';
    final int end = html.toLowerCase().lastIndexOf('</body>');
    return ReceiptSignatureMail._(end < 0 ? html + block : html.substring(0, end) + block + html.substring(end), attachments);
  }

  /// The image's size in pixels from its PNG or JPEG header; null when the
  /// header cannot be read.
  static Size? pixelSize(Uint8List b) {
    if (b.length >= 24 && b[0] == 0x89 && b[1] == 0x50) {
      final ByteData d = ByteData.sublistView(b);
      return Size(d.getUint32(16).toDouble(), d.getUint32(20).toDouble());
    }
    if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
    int i = 2;
    while (i + 8 < b.length) {
      if (b[i] != 0xFF) {
        i++;
        continue;
      }
      final int marker = b[i + 1];
      // A fill byte, or a marker with no length.
      if (marker == 0xFF) {
        i++;
        continue;
      }
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8)) {
        i += 2;
        continue;
      }
      // The frame header: FF Cx, length, precision, height, width.
      if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
        return Size(((b[i + 7] << 8) | b[i + 8]).toDouble(), ((b[i + 5] << 8) | b[i + 6]).toDouble());
      }
      // The image data or its end came before any frame header.
      if (marker == 0xD9 || marker == 0xDA) return null;
      i += 2 + ((b[i + 2] << 8) | b[i + 3]);
    }
    return null;
  }
}

/// The image bytes as an inline attachment; a fresh stream each time it is
/// read.
class _InlineImage extends Attachment {
  _InlineImage(this.bytes, String type, String name) {
    contentType = type;
    fileName = name;
    location = Location.inline;
    cid = ReceiptSignatureMail.cid;
  }

  final Uint8List bytes;

  @override
  Stream<List<int>> asStream() => Stream<List<int>>.value(bytes);
}
