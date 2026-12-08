import 'package:dotted_border/dotted_border.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:vendor/app/add_restaurant_screen/widgets/form_media_widgets.dart';
import 'package:vendor/controller/add_restaurant_controller.dart' show StoreLogo;
import 'package:vendor/themes/ds/ds.dart';

/// The store's company logo on Store information (client point 46: "Each
/// store should be given the option to upload its company logo"): the logo as
/// it stands, a button to upload or change it, and one to take it away.
///
/// It only renders; the actions are the screen's own.
class StoreLogoField extends StatelessWidget {
  /// The saved logo's address, the picture just chosen (an `XFile`, shown
  /// before it is uploaded), or null when the store has none.
  final Object? logo;
  final VoidCallback onChoose;
  final VoidCallback onRemove;

  const StoreLogoField({super.key, required this.logo, required this.onChoose, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final bool has = logo != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        StoreLogoTile(logo: logo, size: 84, onTap: onChoose),
        const DsGap(DsSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!has) Text(StoreLogo.none.tr, style: t.bodyStrong),
              Text(StoreLogo.help.tr, style: t.caption),
              const DsGap(DsSpace.sm),
              Wrap(
                spacing: DsSpace.sm,
                runSpacing: DsSpace.xs,
                children: [
                  DsButton.tonal(
                    label: has ? "Change logo".tr : "Upload logo".tr,
                    icon: Icons.add_photo_alternate_outlined,
                    size: DsButtonSize.sm,
                    onPressed: onChoose,
                  ),
                  if (has) DsButton.dangerTonal(label: StoreLogo.remove.tr, icon: Icons.delete_outline_rounded, size: DsButtonSize.sm, onPressed: onRemove),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A logo in a rounded square, shown whole (never cropped) on white in both
/// themes, as the customer sees it: most logos are drawn for a light
/// background. Without one: a dashed square with a store icon.
class StoreLogoTile extends StatelessWidget {
  /// An address, an `XFile` just chosen, or null.
  final Object? logo;
  final double size;
  final VoidCallback? onTap;

  const StoreLogoTile({super.key, required this.logo, required this.size, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final Widget tile = logo == null
        ? DottedBorder(
            options: RoundedRectDottedBorderOptions(radius: const Radius.circular(DsRadius.md), dashPattern: const [6, 5], strokeWidth: 1.4, color: c.brand.withValues(alpha: 0.55), padding: EdgeInsets.zero),
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(color: Color.alphaBlend(c.brandSoft.withValues(alpha: 0.6), c.surface), borderRadius: DsRadius.brMd),
              child: Icon(Icons.storefront_rounded, color: c.brandStrong, size: size * 0.4),
            ),
          )
        : Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: Colors.white, borderRadius: DsRadius.brMd, border: Border.all(color: c.border), boxShadow: DsShadows.xs(context)),
            clipBehavior: Clip.antiAlias,
            child: FormPickedImage(key: ValueKey<Object?>(logo), source: logo, width: size, height: size, fit: BoxFit.contain),
          );
    return Semantics(
      image: logo != null,
      button: onTap != null,
      label: "Store logo".tr,
      child: onTap == null ? tile : DsPressable(onTap: onTap, pressedScale: 0.97, child: tile),
    );
  }
}
