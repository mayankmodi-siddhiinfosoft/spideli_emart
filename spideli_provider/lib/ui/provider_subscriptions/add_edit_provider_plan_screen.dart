import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/controller/add_edit_provider_plan_controller.dart';
import 'package:spideliprovider/controller/provider_subscriptions_controller.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/region_model.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';

/// Create / edit a plan the provider sells to their own clients (client point
/// 114, archetype F): photo, title and description, price and period, what
/// the client gets, and whether it is offered; saved from the sticky bar. The
/// plan's zone and section are the provider's, never asked here.
class AddEditProviderPlanScreen extends StatelessWidget {
  const AddEditProviderPlanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Subscribes the page to theme changes.
    Provider.of<DarkThemeProvider>(context);
    return GetX<AddEditProviderPlanController>(
      init: AddEditProviderPlanController(),
      builder: (controller) {
        final c = context.dsColors;
        final t = context.dsText;
        // Every observable is read here, where this GetX tracks it.
        final bool annual = controller.annual.value;
        final bool enabled = controller.isEnable.value;
        final bool saving = controller.isSaving.value;
        final String photoUrl = controller.photoUrl.value;
        final File? picked = controller.pickedPhoto.value;
        final List<TextEditingController> points = controller.pointControllers.toList();
        final String regionId = controller.regionId.value;
        final bool zoneMissing = controller.zoneLoaded.value && !controller.hasZone;
        final RegionModel? region = RegionService.isPublished(regionId) ? RegionService.regionById(regionId) : null;
        final CurrencyModel? currency = ProviderSubscriptionsController.currencyOf(regionId);
        final String symbol = currency?.symbol ?? '';
        final Widget? symbolText = symbol.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.md),
                child: Text(symbol, style: t.titleSm.withColor(c.brandStrong)),
              );

        return DsScaffold(
          title: controller.isEdit ? 'Edit plan'.tr : 'Add plan'.tr,
          maxContentWidth: DsLayout.contentMax,
          body: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.xxl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: DsFadeSlideIn.stagger([
                if (zoneMissing)
                  Padding(
                    padding: const EdgeInsets.only(bottom: DsSpace.lg),
                    child: DsInlineAlert(
                      tone: DsTone.warning,
                      title: 'Choose your management zone'.tr,
                      message: 'Your plans are sold in your management zone, in its currency. Choose it on your profile before you create a plan.'.tr,
                      actionLabel: 'Edit Profile'.tr,
                      onAction: () async {
                        await ProviderSubscriptionsController.openProfile();
                        await controller.loadZone();
                      },
                    ),
                  ),
                // ── Photo ─────────────────────────────────────────────────
                DsFormSection(
                  title: 'Add Picture'.tr,
                  icon: Icons.image_outlined,
                  children: [
                    Center(
                      child: _PhotoTile(
                        picked: picked,
                        url: photoUrl,
                        onTap: () => _choosePhoto(context, controller, hasPhoto: picked != null || photoUrl.isNotEmpty),
                      ),
                    ),
                    const DsGap(DsSpace.lg),
                  ],
                ),
                // ── Plan ──────────────────────────────────────────────────
                DsFormSection(
                  title: 'Plan details'.tr,
                  icon: Icons.card_membership_outlined,
                  children: [
                    DsTextField(
                      label: 'Title'.tr,
                      hint: 'e.g. Home cleaning, monthly'.tr,
                      requiredMark: true,
                      controller: controller.titleController,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.next,
                    ),
                    DsTextField(
                      label: 'Description'.tr,
                      hint: 'What the plan includes'.tr,
                      controller: controller.descriptionController,
                      textCapitalization: TextCapitalization.sentences,
                      keyboardType: TextInputType.multiline,
                      minLines: 2,
                      maxLines: 5,
                      bottomSpacing: DsSpace.sm,
                    ),
                  ],
                ),
                // ── Price and period ──────────────────────────────────────
                DsFormSection(
                  title: 'Price and period'.tr,
                  icon: Icons.payments_outlined,
                  children: [
                    DsTextField(
                      label: 'Price'.tr,
                      requiredMark: true,
                      controller: controller.priceController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(15)],
                      prefix: currency?.symbolatright == true ? null : symbolText,
                      suffix: currency?.symbolatright == true ? symbolText : null,
                      bottomSpacing: region == null ? DsSpace.lg : DsSpace.sm,
                    ),
                    if (region != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: DsSpace.lg),
                        child: Row(
                          children: [
                            Icon(Icons.map_outlined, size: 16, color: c.textMuted),
                            const DsGap(DsSpace.sm),
                            Expanded(child: Text('${'Management zone'.tr}: ${region.displayName}', style: t.caption)),
                          ],
                        ),
                      ),
                    DsSegmentedTabs(
                      segments: [
                        DsSegment('Monthly'.tr, icon: Icons.calendar_view_month_outlined),
                        DsSegment('Annual'.tr, icon: Icons.event_repeat_outlined),
                      ],
                      index: annual ? 1 : 0,
                      onChanged: (i) => controller.annual.value = i == 1,
                    ),
                    const DsGap(DsSpace.sm),
                  ],
                ),
                // ── What the client gets ──────────────────────────────────
                DsFormSection(
                  title: 'What the client gets'.tr,
                  subtitle: 'Each line is shown to your clients on the plan.'.tr,
                  icon: Icons.checklist_rounded,
                  children: [
                    for (final TextEditingController point in points)
                      Padding(
                        key: ObjectKey(point),
                        padding: const EdgeInsets.only(bottom: DsSpace.sm),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: point,
                                textCapitalization: TextCapitalization.sentences,
                                cursorColor: c.brand,
                                style: t.bodyStrong.withColor(c.textPrimary),
                                decoration: DsInputDecoration.of(context, hint: 'e.g. 2 visits a month'.tr, prefixIcon: Icons.check_circle_outline_rounded),
                              ),
                            ),
                            DsIconButton(
                              icon: Icons.remove_circle_outline_rounded,
                              semanticLabel: 'Remove'.tr,
                              color: c.dangerStrong,
                              onPressed: () => controller.removePoint(point),
                            ),
                          ],
                        ),
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: DsButton.tonal(label: 'Add a line'.tr, icon: Icons.add_rounded, size: DsButtonSize.sm, onPressed: controller.addPoint),
                    ),
                    const DsGap(DsSpace.sm),
                  ],
                ),
                // ── Visibility ────────────────────────────────────────────
                DsFormSection(
                  title: 'Visibility'.tr,
                  icon: Icons.toggle_on_outlined,
                  children: [
                    Row(
                      children: [
                        DsIconWell(icon: enabled ? Icons.visibility_rounded : Icons.visibility_off_rounded, tone: enabled ? DsTone.success : DsTone.neutral, size: 40),
                        const DsGap(DsSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(enabled ? 'Enabled'.tr : 'Disabled'.tr, style: t.titleSm),
                              const DsGap(DsSpace.xxs),
                              Text(enabled ? 'Offered to your clients.'.tr : 'Not offered to your clients.'.tr, style: t.bodySm),
                            ],
                          ),
                        ),
                        Switch.adaptive(value: enabled, onChanged: (value) => controller.isEnable.value = value),
                      ],
                    ),
                    const DsGap(DsSpace.sm),
                  ],
                ),
              ]),
            ),
          ),
          bottomBar: DsStickyBar(
            child: DsButton.primary(
              label: 'Save'.tr,
              icon: Icons.check_rounded,
              size: DsButtonSize.lg,
              expand: true,
              loading: saving,
              onPressed: saving
                  ? null
                  : () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      controller.save();
                    },
            ),
          ),
        );
      },
    );
  }

  void _choosePhoto(BuildContext context, AddEditProviderPlanController controller, {required bool hasPhoto}) {
    showCupertinoModalPopup(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        message: Text('Add Picture'.tr),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              controller.pickPhoto(ImageSource.gallery);
            },
            child: Text('Choose image from gallery'.tr),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              controller.pickPhoto(ImageSource.camera);
            },
            child: Text('Take a picture'.tr),
          ),
          if (hasPhoto)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(sheetContext).pop();
                controller.removePhoto();
              },
              child: Text('Remove picture'.tr),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(sheetContext).pop(),
          child: Text('Cancel'.tr),
        ),
      ),
    );
  }
}

/// The plan's photo, or an "Add Picture" tile; tapping it offers the gallery,
/// the camera and removing the photo.
class _PhotoTile extends StatelessWidget {
  final File? picked;
  final String url;
  final VoidCallback onTap;

  const _PhotoTile({required this.picked, required this.url, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool hasPhoto = picked != null || url.isNotEmpty;
    return Semantics(
      button: true,
      label: 'Add Picture'.tr,
      child: Material(
        color: c.surfaceAlt,
        shape: RoundedRectangleBorder(borderRadius: DsRadius.brLg, side: BorderSide(color: c.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: hasPhoto
              ? SizedBox(
                  width: 120,
                  height: 120,
                  child: picked != null ? Image.file(picked!, fit: BoxFit.cover) : DsImage(url: url, width: 120, height: 120, radius: 0, errorIcon: Icons.card_membership_outlined),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 120, minHeight: 120),
                  child: Padding(
                    padding: const EdgeInsets.all(DsSpace.md),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_photo_alternate_outlined, size: 32, color: c.brandStrong),
                        const DsGap(DsSpace.sm),
                        Text('Add Picture'.tr, textAlign: TextAlign.center, style: t.labelSm.withColor(c.brandStrong)),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
