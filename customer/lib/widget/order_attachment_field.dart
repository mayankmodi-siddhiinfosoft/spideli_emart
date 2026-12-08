import 'package:customer/service/order_attachment_upload.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/order_attachment.dart';
import 'package:customer/widget/order_attachment_view.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spec F52: the Attached Document of the checkout of an e-commerce or
/// multivendor section (a prescription for the pharmacy). The section says
/// whether it is optional or required; off, nothing shows.
class OrderAttachmentField extends StatelessWidget {
  const OrderAttachmentField({
    super.key,
    required this.mode,
    required this.document,
    required this.previewPath,
    required this.uploading,
    required this.busy,
    required this.onPick,
    required this.onRemove,
  });

  final AttachmentMode mode;

  /// The document sent, else null.
  final OrderAttachment? document;

  /// The photo just picked, on the phone, for its preview.
  final String? previewPath;
  final bool uploading;

  /// The order is being placed: the document no longer changes.
  final bool busy;
  final ValueChanged<AttachmentSource> onPick;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    if (mode == AttachmentMode.off) return const SizedBox.shrink();
    final c = context.dsColors;
    final t = context.dsText;
    final OrderAttachment? attached = document;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The title, with "(optional)" or a red * for a required document.
        Padding(
          padding: const EdgeInsets.only(top: DsSpace.xl, bottom: DsSpace.xs),
          child: Row(
            children: [
              Icon(Icons.attach_file_rounded, size: 20, color: c.brand),
              const DsGap(DsSpace.sm),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: OrderAttachmentRules.title.tr, style: DsTypography.titleSm.copyWith(color: c.textPrimary)),
                        if (mode == AttachmentMode.required)
                          TextSpan(text: ' *', style: DsTypography.titleSm.copyWith(color: c.dangerStrong))
                        else
                          TextSpan(text: ' ${OrderAttachmentRules.optional.tr}', style: DsTypography.bodySm.copyWith(color: c.textMuted)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Text(OrderAttachmentRules.help.tr, style: t.bodySm),
        const DsGap(DsSpace.md),
        if (uploading)
          DsCard(
            child: Row(
              children: [
                const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                const DsGap(DsSpace.md),
                Expanded(child: Text(OrderAttachmentRules.uploading.tr, style: t.body)),
              ],
            ),
          )
        else if (attached != null)
          DsCard(
            child: Row(
              children: [
                OrderAttachmentThumb(document: attached, localPath: previewPath),
                const DsGap(DsSpace.md),
                Expanded(child: Text(attached.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong)),
                const DsGap(DsSpace.sm),
                DsButton.ghost(label: OrderAttachmentRules.removeKey.tr, icon: Icons.close_rounded, size: DsButtonSize.sm, onPressed: busy ? null : onRemove),
              ],
            ),
          )
        else
          Wrap(
            spacing: DsSpace.sm,
            runSpacing: DsSpace.sm,
            children: [
              for (final (AttachmentSource source, String label, IconData icon) in const [
                (AttachmentSource.camera, 'Camera', Icons.photo_camera_outlined),
                (AttachmentSource.gallery, 'Gallery', Icons.photo_library_outlined),
                (AttachmentSource.files, 'Files', Icons.description_outlined),
              ])
                DsButton.secondary(label: label.tr, icon: icon, size: DsButtonSize.sm, onPressed: busy ? null : () => onPick(source)),
            ],
          ),
      ],
    );
  }
}
