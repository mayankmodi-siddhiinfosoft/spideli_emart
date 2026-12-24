import 'package:driver/services/parcel_tracking_service.dart';
import 'package:driver/app/widgets/cancellation_block.dart';
import 'package:driver/app/parcel_screen/parcel_order_details.dart';
import 'package:driver/utils/address_format.dart';
import 'package:driver/app/widgets/order_ui.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../constant/constant.dart';
import '../../controllers/parcel_order_list_controller.dart';
import '../../models/parcel_order_model.dart';
import '../../themes/theme_controller.dart';

/// Parcel order history (archetype J): pinned status tabs over a list of
/// shipment cards with their route rail and status.
class ParcelOrderListScreen extends StatelessWidget {
  const ParcelOrderListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeController = Get.find<ThemeController>();
    return Obx(() {
      // The theme observable read must stay inside this Obx: it is what
      // rebuilds the screen when the driver switches light / dark mode.
      themeController.isDark.value;
      return GetX<ParcelOrderListController>(
        init: ParcelOrderListController(),
        builder: (controller) {
          final c = context.dsColors;
          return DefaultTabController(
            length: controller.tabTitles.length,
            initialIndex: controller.tabTitles.indexOf(controller.selectedTab.value),
            child: Scaffold(
              backgroundColor: c.background,
              body: Column(
                children: [
                  // TabBar
                  Material(
                    color: c.surface,
                    child: SafeArea(
                      bottom: false,
                      child: DsTabBar(
                        onTap: (index) {
                          controller.selectTab(controller.tabTitles[index]);
                        },
                        tabs: controller.tabTitles.map((t) => t.tr).toList(),
                      ),
                    ),
                  ),

                  // Body: loader or TabBarView
                  Expanded(
                    child: controller.isLoading.value
                        ? const DsSkeletonList(itemCount: 4)
                        : TabBarView(
                            children: controller.tabTitles.map((title) {
                              // filter by tab using controller helper
                              final orders = controller.getOrdersForTab(title);

                              if (orders.isEmpty) {
                                return DsEmptyState(
                                  icon: Icons.inventory_2_outlined,
                                  compact: true,
                                  title: "No orders found".tr,
                                );
                              }

                              return DsResponsive(
                                child: ListView.builder(
                                  padding: const EdgeInsets.all(DsSpace.lg),
                                  itemCount: orders.length,
                                  itemBuilder: (context, index) {
                                    final order = orders[index];
                                    return DsFadeSlideIn(
                                      index: index,
                                      child: Padding(
                                        padding: const EdgeInsets.only(bottom: DsSpace.lg),
                                        child: _ParcelHistoryCard(
                                          order: order,
                                          dateLabel:
                                              "${'Order Date:'.tr} ${order.orderDateStamp == null ? '-' : controller.formatDate(order.orderDateStamp!)}",
                                          sectionName: Constant.sectionNameFromId(order.sectionId),
                                          onTap: () {
                                            Get.to(() => const ParcelOrderDetails(), arguments: order);
                                          },
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    });
  }
}

/// One past / running shipment: when, which section, and the two addresses.
class _ParcelHistoryCard extends StatelessWidget {
  final ParcelOrderModel order;
  final String dateLabel;
  final String sectionName;
  final VoidCallback onTap;

  const _ParcelHistoryCard({required this.order, required this.dateLabel, required this.sectionName, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final cancellation = CancellationSummary.of(
      status: order.status,
      info: order.cancellation,
      cancelled: order.parcelStatus == ParcelTrackingStatus.cancelled,
    );
    return DsCard.outlined(
      onTap: onTap,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            color: c.surfaceAlt,
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.md),
            child: OrderHeaderRow(
              title: OrderIdLine(
                label: 'Order Id:'.tr,
                id: order.id.toString(),
                copyable: false,
                copiedMessage: "Order ID copied to clipboard".tr,
              ),
              trailing: order.status == null ? null : DsStatusChip(label: order.status!.tr, status: order.status),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(dateLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.withColor(c.infoStrong)),
                  const DsGap(DsSpace.xxs),
                  Row(
                    children: [
                      Text("${'Section:'.tr} ", style: t.caption),
                      Flexible(
                        child: Text(
                          sectionName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.labelSm.withColor(c.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(DsSpace.lg),
            child: Column(
              children: [
                _StopLine(
                  isPickup: true,
                  title: "Pickup Address (Sender):".tr,
                  name: order.sender?.name ?? '',
                  address: AddressFormat.clean(order.sender?.address),
                  phone: order.sender?.phone ?? '',
                  showConnector: true,
                ),
                _StopLine(
                  isPickup: false,
                  title: "Delivery Address (Receiver):".tr,
                  name: order.receiverNameDisplay,
                  address: AddressFormat.clean(order.receiver?.address),
                  phone: order.receiverPhoneDisplay,
                  showConnector: false,
                ),
                if (cancellation != null) ...[
                  const DsGap(DsSpace.md),
                  CancellationLine(summary: cancellation),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact stop on the card's route rail.
class _StopLine extends StatelessWidget {
  final bool isPickup;
  final String title;
  final String name;
  final String address;
  final String phone;
  final bool showConnector;

  const _StopLine({
    required this.isPickup,
    required this.title,
    required this.name,
    required this.address,
    required this.phone,
    required this.showConnector,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 24,
            child: Column(
              children: [
                const DsGap(DsSpace.xxs),
                isPickup
                    ? Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle, border: Border.all(color: c.routePickup, width: 2)),
                      )
                    : Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(color: c.routeDrop, borderRadius: DsRadius.brXs),
                        child: const Icon(Icons.flag_rounded, size: 12, color: Colors.white),
                      ),
                if (showConnector)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                      decoration: BoxDecoration(color: c.border, borderRadius: DsRadius.brPill),
                    ),
                  ),
              ],
            ),
          ),
          const DsGap(DsSpace.md),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: showConnector ? DsSpace.lg : 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.overline),
                  const DsGap(DsSpace.xxs),
                  if (name.isNotEmpty) Text(name, style: t.bodyStrong),
                  if (address.isNotEmpty) Text(address, style: t.bodySecondary),
                  if (phone.isNotEmpty) Text(phone, textDirection: TextDirection.ltr, style: t.bodySm.tabular),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
