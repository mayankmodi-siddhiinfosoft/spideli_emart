import 'dart:io';

import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/order_attachment.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

/// Spec F52: opens an order's Attached Document: a photo in the app, a PDF in
/// the phone's PDF viewer or browser.
abstract final class OrderAttachmentOpener {
  /// Replaced in tests.
  @visibleForTesting
  static Future<bool> Function(Uri url) launch = (Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);

  static Future<void> open(OrderAttachment document) async {
    final Uri? url = Uri.tryParse(document.url);
    if (url == null || !url.hasScheme) return ShowToastDialog.showToast(OrderAttachmentRules.notOpenedMessage.tr);
    if (document.isImage) {
      await Get.dialog(OrderAttachmentPhoto(document: document));
      return;
    }
    bool opened = false;
    try {
      opened = await launch(url);
    } catch (_) {
      opened = false;
    }
    if (!opened) ShowToastDialog.showToast(OrderAttachmentRules.notOpenedMessage.tr);
  }
}

/// The order's Attached Document: its name, a small preview for a photo, and
/// Open. A tap anywhere opens it.
class OrderAttachmentTile extends StatelessWidget {
  const OrderAttachmentTile({super.key, required this.document});

  final OrderAttachment document;

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return DsCard(
      onTap: () => OrderAttachmentOpener.open(document),
      child: Row(
        children: [
          OrderAttachmentThumb(document: document),
          const DsGap(DsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(OrderAttachmentRules.title.tr, style: t.caption),
                const DsGap(DsSpace.xxs),
                Text(document.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
              ],
            ),
          ),
          const DsGap(DsSpace.sm),
          DsButton.ghost(label: OrderAttachmentRules.openKey.tr, icon: Icons.open_in_new_rounded, size: DsButtonSize.sm, onPressed: () => OrderAttachmentOpener.open(document)),
        ],
      ),
    );
  }
}

/// A photo's small preview (from the phone while it is the one just picked),
/// else the document's icon.
class OrderAttachmentThumb extends StatelessWidget {
  const OrderAttachmentThumb({super.key, required this.document, this.localPath, this.size = 48});

  final OrderAttachment document;
  final String? localPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Widget icon = DsIconWell(icon: document.type == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.insert_drive_file_outlined, tone: DsTone.brand, size: size);
    if (!document.isImage) return icon;
    final Widget photoIcon = DsIconWell(icon: Icons.image_outlined, tone: DsTone.brand, size: size);
    final String? path = localPath;
    return ClipRRect(
      borderRadius: DsRadius.brSm,
      child: SizedBox(
        width: size,
        height: size,
        child: path != null
            ? Image.file(File(path), fit: BoxFit.cover, cacheWidth: (size * 3).round(), errorBuilder: (context, error, stack) => photoIcon)
            : Image.network(document.url, fit: BoxFit.cover, cacheWidth: (size * 3).round(), errorBuilder: (context, error, stack) => photoIcon),
      ),
    );
  }
}

/// A photo attached to an order, full size, to zoom in.
class OrderAttachmentPhoto extends StatelessWidget {
  const OrderAttachmentPhoto({super.key, required this.document});

  final OrderAttachment document;

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Dialog(
      insetPadding: const EdgeInsets.all(DsSpace.lg),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(DsSpace.lg, DsSpace.xs, DsSpace.xs, DsSpace.xs),
            child: Row(
              children: [
                Expanded(child: Text(document.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm)),
                IconButton(tooltip: "Close".tr, icon: const Icon(Icons.close_rounded), onPressed: () => Get.back()),
              ],
            ),
          ),
          Flexible(
            child: InteractiveViewer(
              maxScale: 5,
              child: Image.network(
                document.url,
                fit: BoxFit.contain,
                loadingBuilder: (context, child, progress) => progress == null ? child : const SizedBox(height: 240, child: Center(child: CircularProgressIndicator())),
                errorBuilder: (context, error, stack) => Padding(
                  padding: const EdgeInsets.all(DsSpace.xl),
                  child: Text(OrderAttachmentRules.notOpenedMessage.tr, textAlign: TextAlign.center, style: t.bodySm),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
