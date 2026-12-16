// Spec F65, Spideli's signature on every receipt. The same file in the
// customer, driver, store, provider and worker apps: keep the five identical.
import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import 'pdf_latin1.dart';

/// The admin's signature for receipts (`settings/receipt_signature`): an
/// image of the signature or stamp, a name and a title. Every receipt,
/// invoice or ticket the app shows, prints, shares or saves as PDF ends with
/// it; off or empty, receipts stay as they were.
@immutable
class ReceiptSignature {
  const ReceiptSignature({this.name = '', this.title = '', this.image});

  /// Nothing to show.
  static const ReceiptSignature none = ReceiptSignature();

  static const String path = 'settings/receipt_signature';

  /// The admin panel keeps the name and the title to this length.
  static const int maxLength = 80;

  /// About 60 high and at most 180 wide, keeping its proportions.
  static const double imageHeight = 60;
  static const double imageMaxWidth = 180;

  /// Printed under the image, may be empty.
  final String name;

  /// Printed under the name, may be empty.
  final String title;

  /// The PNG or JPEG bytes of the signature or stamp, if any.
  final Uint8List? image;

  /// Shown only with an image or a name: a title alone is not a signature.
  bool get isShown => image != null || name.isNotEmpty;

  /// The name and the title, one per line, for a receipt shared as text.
  String get textLines => isShown ? [name, title].where((s) => s.isNotEmpty).join('\n') : '';

  /// Where the document is read; a test sets its own.
  static FirebaseFirestore Function() db = () => FirebaseFirestore.instance;

  /// The last signature read, so a receipt shows it at once.
  static ReceiptSignature last = none;

  /// The document as the admin panel writes it. Only a real `true` in
  /// `enabled` shows it; anything odd counts as not set.
  static ReceiptSignature fromData(Object? data) {
    if (data is! Map || data['enabled'] != true) return none;
    final ReceiptSignature signature = ReceiptSignature(name: _text(data['name']), title: _text(data['title']), image: decodeImage(data['image']));
    return signature.isShown ? signature : none;
  }

  static String _text(Object? value) {
    if (value is! String) return '';
    final String text = value.trim();
    return text.runes.length <= maxLength ? text : String.fromCharCodes(text.runes.take(maxLength)).trim();
  }

  static const List<String> _prefixes = ['data:image/png;base64,', 'data:image/jpeg;base64,'];

  /// The bytes of a `data:image/png;base64,…` or `data:image/jpeg;base64,…`
  /// value that holds a PNG or a JPEG. Anything else is ignored.
  static Uint8List? decodeImage(Object? value) {
    if (value is! String) return null;
    for (final String prefix in _prefixes) {
      if (!value.startsWith(prefix)) continue;
      try {
        final Uint8List bytes = base64.decode(base64.normalize(value.substring(prefix.length).replaceAll(RegExp(r'\s'), '')));
        return _isPngOrJpeg(bytes) ? bytes : null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static bool _isPngOrJpeg(Uint8List b) =>
      (b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) || (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF);

  /// The signature for a receipt about to be made (a PDF, a print, a share).
  /// Offline or slow, the copy on the device, else the last one read, so a
  /// receipt is never held up.
  static Future<ReceiptSignature> fetch({Duration limit = const Duration(seconds: 8)}) async {
    final DocumentReference<Map<String, dynamic>> doc = db().doc(path);
    try {
      return last = fromData((await doc.get().timeout(limit)).data());
    } catch (e) {
      log('Receipt signature not read: $e');
    }
    try {
      return last = fromData((await doc.get(const GetOptions(source: Source.cache))).data());
    } catch (_) {
      return last;
    }
  }

  /// The signature as the admin changes it, for a receipt on screen.
  static Stream<ReceiptSignature> watch() => db().doc(path).snapshots().map((s) => last = fromData(s.data()));

  /// Draws the block right-aligned from [top] on [page]: the image, then the
  /// name in bold, then the title in grey. It moves whole to a new page when
  /// it does not fit. Returns where the next content would start; nothing is
  /// drawn when it is not shown.
  ({PdfPage page, double y}) drawPdf(PdfDocument document, PdfPage page, double top, {double gapAbove = 18}) {
    if (!isShown) return (page: page, y: top);
    final PdfFont nameFont = PdfStandardFont(PdfFontFamily.helvetica, 9.5, style: PdfFontStyle.bold);
    final PdfFont titleFont = PdfStandardFont(PdfFontFamily.helvetica, 8.5);
    final double width = page.getClientSize().width;
    final double textWidth = width < 240 ? width : 240;

    PdfBitmap? bitmap;
    Size picture = Size.zero;
    if (image != null) {
      try {
        bitmap = PdfBitmap(image!);
        picture = imageSize(bitmap.width.toDouble(), bitmap.height.toDouble());
      } catch (e) {
        log('Receipt signature image not drawable: $e');
        bitmap = null;
      }
    }
    final String nameText = _latin1(name);
    final String titleText = _latin1(title);
    final double nameHeight = nameText.isEmpty ? 0 : nameFont.measureString(nameText, layoutArea: Size(textWidth, 0)).height;
    final double titleHeight = titleText.isEmpty ? 0 : titleFont.measureString(titleText, layoutArea: Size(textWidth, 0)).height;
    if (bitmap == null && nameHeight == 0) return (page: page, y: top);
    final double blockHeight = (bitmap != null ? picture.height + 4 : 0) + nameHeight + (titleHeight > 0 ? titleHeight + 1 : 0);

    double y = top + gapAbove;
    if (y + blockHeight > page.getClientSize().height) {
      page = document.pages.add();
      y = 0;
    }
    if (bitmap != null) {
      page.graphics.drawImage(bitmap, Rect.fromLTWH(width - picture.width, y, picture.width, picture.height));
      y += picture.height + 4;
    }
    final PdfStringFormat right = PdfStringFormat(alignment: PdfTextAlignment.right);
    if (nameHeight > 0) {
      page.graphics.drawString(nameText, nameFont, bounds: Rect.fromLTWH(width - textWidth, y, textWidth, nameHeight), format: right);
      y += nameHeight;
    }
    if (titleHeight > 0) {
      y += 1;
      page.graphics.drawString(titleText, titleFont, brush: PdfSolidBrush(PdfColor(110, 110, 110)), bounds: Rect.fromLTWH(width - textWidth, y, textWidth, titleHeight), format: right);
      y += titleHeight;
    }
    return (page: page, y: y);
  }

  /// The drawn size of a [width] x [height] picture: [imageHeight] high, or
  /// narrower so it is at most [imageMaxWidth] wide.
  static Size imageSize(double width, double height) {
    if (width <= 0 || height <= 0) return const Size(imageMaxWidth, imageHeight);
    final double drawn = imageHeight * width / height;
    return drawn <= imageMaxWidth ? Size(drawn, imageHeight) : Size(imageMaxWidth, imageMaxWidth * height / width);
  }

  /// PDF standard fonts only write Latin-1: anything else becomes "?".
  static String _latin1(String s) => String.fromCharCodes(pdfLatin1(s).runes.map((r) => r <= 0xFF ? r : 0x3F));
}

/// The signature at the bottom of a receipt on screen, at its end (right, or
/// left in Arabic): the image, the name in bold, the title in grey. Nothing
/// while it is off. It follows the admin's changes while the receipt is open.
class ReceiptSignatureBlock extends StatefulWidget {
  const ReceiptSignatureBlock({super.key, this.signature, this.padding = const EdgeInsets.only(top: 16)});

  /// A signature already read (a test, a receipt that read it); else this
  /// block reads it.
  final ReceiptSignature? signature;

  /// Space around the block when it shows.
  final EdgeInsetsGeometry padding;

  @override
  State<ReceiptSignatureBlock> createState() => _ReceiptSignatureBlockState();
}

class _ReceiptSignatureBlockState extends State<ReceiptSignatureBlock> {
  ReceiptSignature _signature = ReceiptSignature.last;
  StreamSubscription<ReceiptSignature>? _subscription;

  @override
  void initState() {
    super.initState();
    if (widget.signature == null) {
      try {
        _subscription = ReceiptSignature.watch().listen((s) {
          if (mounted) setState(() => _signature = s);
        }, onError: (Object e) => log('Receipt signature not read: $e'));
      } catch (e) {
        log('Receipt signature not read: $e');
      }
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ReceiptSignature s = widget.signature ?? _signature;
    if (!s.isShown) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final TextStyle base = theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12);
    return Padding(
      padding: widget.padding,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (s.image != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: ReceiptSignature.imageMaxWidth, maxHeight: ReceiptSignature.imageHeight),
                child: Image.memory(s.image!, height: ReceiptSignature.imageHeight, fit: BoxFit.contain, excludeFromSemantics: true, gaplessPlayback: true, errorBuilder: (context, error, stack) => const SizedBox.shrink()),
              ),
            if (s.name.isNotEmpty) Text(s.name, textAlign: TextAlign.end, style: base.copyWith(fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
            if (s.title.isNotEmpty) Text(s.title, textAlign: TextAlign.end, style: base.copyWith(fontSize: (base.fontSize ?? 12) - 1, color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}
