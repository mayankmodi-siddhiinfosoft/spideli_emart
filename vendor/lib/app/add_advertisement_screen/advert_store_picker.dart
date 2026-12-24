import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:vendor/controller/add_advertisement_controller.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/service/advert_service.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/search_text.dart';

// Client point #113, spec 4 item 0 (the store panel's Store list, live
// 8058a73): which store an advert is for. An owner's stores in every
// region, each "Store name · Region", with a search inside the names;
// "Select Store" until the owner picks one. An employee's own store, and a
// paid advert's store, cannot be changed.

/// The Store field of Create / Edit Advertisement.
class AdvertStoreSection extends StatelessWidget {
  final AddAdvertisementController controller;

  const AdvertStoreSection({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Obx(() {
      final String label = controller.selectedStoreLabel;
      final bool locked = controller.storeLocked.value;
      final bool chosen = controller.selectedStoreId.value.isNotEmpty;
      return DsFormSection(
        title: "Store".tr,
        icon: Icons.storefront_outlined,
        children: [
          Material(
            color: c.surfaceAlt,
            borderRadius: DsRadius.brMd,
            child: InkWell(
              key: const ValueKey('advert-store-field'),
              borderRadius: DsRadius.brMd,
              onTap: locked ? null : () => showAdvertStorePicker(context, controller),
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
                child: Row(children: [
                  Icon(Icons.store_mall_directory_outlined, size: 20, color: c.textMuted),
                  const DsGap(DsSpace.sm),
                  Expanded(
                    child: Text(
                      chosen ? (label.isEmpty ? controller.selectedStoreId.value : label) : "Select Store".tr,
                      style: chosen ? t.label : t.body.withColor(c.textMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(locked ? Icons.lock_outline_rounded : Icons.keyboard_arrow_down_rounded, color: c.textMuted),
                ]),
              ),
            ),
          ),
          if (locked && !controller.isEmployee) ...[
            const DsGap(DsSpace.xs),
            Text("A paid advertisement keeps its store.".tr, style: t.caption),
          ],
        ],
      );
    });
  }
}

/// The searchable list of the owner's stores.
Future<void> showAdvertStorePicker(BuildContext context, AddAdvertisementController controller) async {
  final String? id = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => AdvertStorePickerSheet(stores: controller.stores.toList(), selectedId: controller.selectedStoreId.value),
  );
  if (id != null) controller.chooseStore(id);
}

class AdvertStorePickerSheet extends StatefulWidget {
  final List<VendorModel> stores;
  final String selectedId;

  const AdvertStorePickerSheet({super.key, required this.stores, required this.selectedId});

  /// The stores whose "name · region" contains [query] (case and accents
  /// ignored, F87).
  static List<VendorModel> matching(List<VendorModel> stores, String query) {
    return stores.where((s) => SearchText.contains(AdvertService.storeLabel(s), query)).toList();
  }

  @override
  State<AdvertStorePickerSheet> createState() => _AdvertStorePickerSheetState();
}

class _AdvertStorePickerSheetState extends State<AdvertStorePickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<VendorModel> list = AdvertStorePickerSheet.matching(widget.stores, _query);
    return DsSheet(
      title: "Select Store".tr,
      showClose: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DsSearchBar(hint: "Search store".tr, onChanged: (v) => setState(() => _query = v)),
          const DsGap(DsSpace.sm),
          if (list.isEmpty)
            Padding(padding: const EdgeInsets.all(DsSpace.lg), child: Text("No store found.".tr, textAlign: TextAlign.center, style: t.bodySecondary))
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final VendorModel s in list)
                    ListTile(
                      key: ValueKey('advert-store-${s.id}'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: DsSpace.xs),
                      leading: DsAvatar(imageUrl: s.logoOrPhoto ?? '', name: s.title ?? '', size: 40),
                      title: Text(AdvertService.storeLabel(s), style: t.label),
                      trailing: s.id == widget.selectedId ? Icon(Icons.check_circle_rounded, color: c.brand) : null,
                      onTap: () => Navigator.of(context).pop(s.id),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
