import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/order_attachment.dart';

/// Spec F52: opens an order's Attached Document (a prescription, for
/// example): a photo in the app, a PDF in the phone's PDF viewer or browser.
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

/// "Attached Document: Ordonnance.pdf · Open", with a small preview for a
/// photo. Shown on the order before it is accepted, and at the top of its
/// details. A tap anywhere opens it.
class OrderAttachmentTile extends StatelessWidget {
  const OrderAttachmentTile({super.key, required this.document});

  final OrderAttachment document;

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Material(
      color: c.infoSoft,
      borderRadius: DsRadius.brMd,
      child: InkWell(
        borderRadius: DsRadius.brMd,
        onTap: () => OrderAttachmentOpener.open(document),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(DsSpace.md, DsSpace.sm, DsSpace.xs, DsSpace.sm),
          child: Row(
            children: [
              OrderAttachmentThumb(document: document, size: 44),
              DsGap.md,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(OrderAttachmentRules.title.tr, style: t.caption.withColor(c.infoStrong)),
                    const DsGap(DsSpace.xxs),
                    Text(document.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                  ],
                ),
              ),
              DsGap.sm,
              DsButton.ghost(label: OrderAttachmentRules.openKey.tr, icon: Icons.open_in_new_rounded, size: DsButtonSize.sm, onPressed: () => OrderAttachmentOpener.open(document)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A photo's small preview, else the document's icon.
class OrderAttachmentThumb extends StatelessWidget {
  const OrderAttachmentThumb({super.key, required this.document, this.size = 48});

  final OrderAttachment document;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Widget icon = DsIconWell(icon: document.type == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.insert_drive_file_outlined, tone: DsTone.info, size: size);
    if (!document.isImage) return icon;
    final Widget photoIcon = DsIconWell(icon: Icons.image_outlined, tone: DsTone.info, size: size);
    return ClipRRect(
      borderRadius: DsRadius.brSm,
      child: SizedBox(
        width: size,
        height: size,
        child: Image.network(document.url, fit: BoxFit.cover, cacheWidth: (size * 3).round(), errorBuilder: (context, error, stack) => photoIcon),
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
