import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:vendor/app/add_restaurant_screen/add_restaurant_screen.dart';
import 'package:vendor/app/dine_in_screen/dine_in_create_screen.dart';
import 'package:vendor/app/verification_screen/verification_screen.dart';
import 'package:vendor/app/widgets/order_ui.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/send_notification.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/controller/dine_in_order_controller.dart';
import 'package:vendor/models/dine_in_booking_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/cancellation.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/widget/cancel_reason_sheet.dart';
import 'package:vendor/widget/cancellation_block.dart';
import 'package:vendor/utils/verified_store.dart';
import 'package:vendor/widget/store_verified_name.dart';
import 'package:vendor/utils/account_marks.dart';
import 'package:vendor/utils/account_status.dart';

class DineInOrderScreen extends StatelessWidget {
  const DineInOrderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return GetX(
      init: DineInOrderController(),
      builder: (controller) {
        final c = context.dsColors;
        final t = context.dsText;
        return controller.isLoading.value
            ? ColoredBox(
                color: c.background,
                child: const SafeArea(
                  child: DsResponsive(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.all(DsSpace.lg),
                      child: Column(
                        children: [
                          DsSkeletonList(itemCount: 1, carded: false, padding: EdgeInsets.zero),
                          DsGap(DsSpace.lg),
                          DsSkeletonCard(height: 48),
                          DsGap(DsSpace.lg),
                          DsSkeletonCard(height: 220),
                          DsGap(DsSpace.md),
                          DsSkeletonCard(height: 220),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : DefaultTabController(
                length: 2,
                child: Scaffold(
                  backgroundColor: c.background,
                  appBar: DsAppBar(
                    showBack: false,
                    titleWidget: Row(
                      children: [
                        DsAvatar(imageUrl: controller.userModel.value.profilePictureURL.toString(), name: controller.userModel.value.fullName(), size: 42, ring: true),
                        const DsGap(DsSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text("Welcome to spideli Store".tr, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                              // The owner's own name, green or grey (client point 111,
                              // F33); never an employee's.
                              AccountName(
                                mark: VerifiedStore.ownMark(controller.userModel.value),
                                child: Text(controller.userModel.value.fullName().tr, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    bottom: DsTabBar(
                      onTap: (value) {
                        controller.selectedTabIndex.value = value;
                      },
                      tabs: ["New".tr, "History".tr],
                    ),
                  ),
                  body: controller.userModel.value.isAutoVerify == false && controller.userModel.value.isDocumentVerify == false
                      ? Center(
                          child: SingleChildScrollView(
                            child: DsFadeSlideIn(
                              child: DsEmptyState(
                                icon: Icons.description_outlined,
                                tone: DsTone.warning,
                                title: "Document Verification in Pending".tr,
                                message: "Your documents are being reviewed. We will notify you once the verification is complete.".tr,
                                actionLabel: "View Status".tr,
                                actionIcon: Icons.verified_user_outlined,
                                onAction: () async {
                                  Get.to(const VerificationScreen());
                                },
                              ),
                            ),
                          ),
                        )
                      : controller.userModel.value.vendorID == null || controller.userModel.value.vendorID!.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                            child: DsFadeSlideIn(
                              child: DsEmptyState(
                                icon: Icons.add_business_outlined,
                                title: "Add Your First Store".tr,
                                message: "Get started by adding your Store details to manage your menu, orders, and reservations.".tr,
                                actionLabel: "Add Store".tr,
                                actionIcon: Icons.add_rounded,
                                onAction: () async {
                                  Get.to(const AddRestaurantScreen());
                                },
                              ),
                            ),
                          ),
                        )
                      : (controller.vendorModel.value.restaurantCost == null || controller.vendorModel.value.restaurantCost!.isEmpty)
                      ? Center(
                          child: SingleChildScrollView(
                            child: DsFadeSlideIn(
                              child: DsEmptyState(
                                icon: Icons.table_restaurant_outlined,
                                tone: DsTone.info,
                                title: "Dine-In Details Missing".tr,
                                message: "Please add your store’s dine-in details to start accepting reservations.".tr,
                                actionLabel: "Add Dine in".tr,
                                actionIcon: Icons.add_rounded,
                                onAction: () async {
                                  Get.to(const DineInCreateScreen());
                                },
                              ),
                            ),
                          ),
                        )
                      : TabBarView(
                          children: [
                            controller.featureList.isEmpty
                                ? DsEmptyState(icon: Icons.event_available_outlined, title: "Upcoming Booking not found.".tr)
                                : RefreshIndicator(
                                    color: c.brand,
                                    backgroundColor: c.surface,
                                    onRefresh: () => controller.getDineBooking(),
                                    child: DsResponsive(
                                      child: ListView.builder(
                                        padding: EdgeInsets.fromLTRB(context.dsLayout.gutter, DsSpace.sm, context.dsLayout.gutter, DsSpace.xxl),
                                        scrollDirection: Axis.vertical,
                                        itemCount: controller.featureList.length,
                                        itemBuilder: (BuildContext context, int index) {
                                          DineInBookingModel dineBookingModel = controller.featureList[index];
                                          return DsFadeSlideIn(index: index, child: itemView(context, dineBookingModel, true, controller));
                                        },
                                      ),
                                    ),
                                  ),
                            controller.historyList.isEmpty
                                ? DsEmptyState(icon: Icons.history_rounded, tone: DsTone.neutral, title: "History not found.".tr)
                                : RefreshIndicator(
                                    color: c.brand,
                                    backgroundColor: c.surface,
                                    onRefresh: () => controller.getDineBooking(),
                                    child: DsResponsive(
                                      child: ListView.builder(
                                        itemCount: controller.historyList.length,
                                        padding: EdgeInsets.fromLTRB(context.dsLayout.gutter, DsSpace.sm, context.dsLayout.gutter, DsSpace.xxl),
                                        itemBuilder: (context, index) {
                                          DineInBookingModel dineBookingModel = controller.historyList[index];
                                          return DsFadeSlideIn(index: index, child: itemView(context, dineBookingModel, false, controller));
                                        },
                                      ),
                                    ),
                                  ),
                          ],
                        ),
                ),
              );
      },
    );
  }

  /// Reservation card: date block, guest, details grid and accept / reject.
  Widget itemView(BuildContext context, DineInBookingModel orderModel, bool isNew, DineInOrderController controller) {
    final c = context.dsColors;
    final t = context.dsText;
    final bookingDate = orderModel.date?.toDate();
    final status = orderModel.status.toString();
    final tone = DsTone.fromStatus(status);
    // A booking the guest (or admin) already cancelled is over: no accept /
    // reject on it.
    final showActions = !(isNew == false || (orderModel.status == Constant.orderAccepted || orderModel.status == Constant.orderRejected) || orderModel.isEnded);
    // The name the booking saved; without one, its copy of the customer, else
    // "Deleted account" when the guest's badge is black (F33), "Customer"
    // otherwise.
    final String? guestId = orderModel.authorID ?? orderModel.author?.id;
    final String savedGuest = "${orderModel.guestFirstName ?? ''} ${orderModel.guestLastName ?? ''}".trim();
    String guestName(AccountMark mark) => savedGuest.isNotEmpty ? savedGuest : UserModel.nameOf(orderModel.author, deleted: mark.isDeleted);
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.md),
      child: DsCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top band tinted by status
            Container(
              height: 4,
              decoration: BoxDecoration(gradient: DsGradients.tone(context, tone == DsTone.neutral ? DsTone.brand : tone)),
            ),
            Padding(
              padding: const EdgeInsets.all(DsSpace.lg),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Date block
                  Container(
                    width: 64,
                    padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                    decoration: BoxDecoration(color: c.brandSoft, borderRadius: DsRadius.brMd),
                    child: Column(
                      children: [
                        Text(bookingDate == null ? '--' : DateFormat('MMM').format(bookingDate).toUpperCase(), style: t.overline.withColor(c.brandStrong)),
                        Text(bookingDate == null ? '--' : DateFormat('dd').format(bookingDate), style: t.headline.withColor(c.brandStrong).tabular),
                        Text(bookingDate == null ? '' : DateFormat('hh:mm a').format(bookingDate), style: t.caption.withColor(c.brandStrong), maxLines: 1),
                      ],
                    ),
                  ),
                  const DsGap(DsSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              // The guest's badge (F33): green, grey, or black
                              // when the account was deleted.
                              child: RecordName(
                                id: guestId,
                                rule: PersonRule.customer,
                                text: (mark) => Text(
                                  guestName(mark),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.titleSm,
                                ),
                              ),
                            ),
                            const DsGap(DsSpace.sm),
                            // Never wraps, and stays on the name's first line.
                            Flexible(child: DsStatusChip(label: status, status: status, pulse: isNew && showActions)),
                          ],
                        ),
                        const DsGap(DsSpace.xs),
                        Row(
                          children: [
                            DsAvatar(imageUrl: orderModel.vendor!.photo.toString(), name: orderModel.vendor!.title.toString(), size: 20),
                            const DsGap(DsSpace.xs),
                            Expanded(
                              // The store as loaded now rather than the booking's
                              // copy, which carries no verification flag.
                              child: StoreVerifiedName(
                                store: orderModel.vendor!.id == controller.vendorModel.value.id ? controller.vendorModel.value : orderModel.vendor,
                                size: 14,
                                child: Text(orderModel.vendor!.title.toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm),
                              ),
                            ),
                          ],
                        ),
                        const DsGap(DsSpace.xs),
                        Text(Constant.timestampToDateTime(orderModel.createdAt!), style: t.caption),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
              child: Container(
                padding: const EdgeInsets.all(DsSpace.md),
                decoration: BoxDecoration(color: c.surfaceAlt.withValues(alpha: c.isDark ? 0.5 : 0.7), borderRadius: DsRadius.brMd),
                child: DsAdaptiveGrid(
                  minItemWidth: 140,
                  maxColumns: 2,
                  equalHeight: false,
                  runSpacing: DsSpace.md,
                  children: [
                    PersonMark(
                      id: guestId,
                      rule: PersonRule.customer,
                      builder: (context, mark) => _Info(icon: Icons.person_outline_rounded, label: "Name".tr, value: guestName(mark)),
                    ),
                    _Info(icon: Icons.phone_outlined, label: "Phone number".tr, value: "${orderModel.guestPhone}"),
                    _Info(icon: Icons.groups_2_outlined, label: "Guest".tr, value: orderModel.totalGuest!),
                    _Info(
                      icon: Icons.sell_outlined,
                      label: "Discount".tr,
                      value:
                          "${orderModel.discountType == "amount" ? (Constant.currencyModel!.symbolAtRight == true ? "${orderModel.discount}${Constant.currencyModel!.symbol}" : "${Constant.currencyModel!.symbol}${orderModel.discount}") : "${orderModel.discount}%"} ${'Off'.tr}",
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.xs, DsSpace.lg, DsSpace.md),
              child: OrderMoneyRow(
                icon: Icons.event_rounded,
                label: "Date and Time".tr,
                value: Constant.timestampToDateTime(orderModel.date!),
              ),
            ),
            // Who cancelled / rejected the booking, why and when. The card is
            // the store's only view of a booking, so it carries the full block.
            if (orderModel.isEnded)
              Padding(
                padding: const EdgeInsets.fromLTRB(DsSpace.lg, 0, DsSpace.lg, DsSpace.lg),
                child: CancellationBlock(details: orderModel.cancellation),
              ),
            if (showActions)
              Padding(
                padding: const EdgeInsets.fromLTRB(DsSpace.lg, 0, DsSpace.lg, DsSpace.lg),
                child: Row(
                  children: [
                    Expanded(
                      child: DsButton.dangerTonal(
                        label: "Reject".tr,
                        icon: Icons.close_rounded,
                        expand: true,
                        onPressed: () async {
                          // A reason is mandatory (2 Oct 2026 contract): backing
                          // out leaves the booking untouched and the guest is
                          // not notified.
                          final CancelReasonResult? rejection = await CancelReasonSheet.showForBookingRejection();
                          if (rejection == null) return;
                          ShowToastDialog.showLoader("Please wait.".tr);
                          // The guest may have cancelled while the sheet was open.
                          final String? currentStatus = await FireStoreUtils.getDineInBookingStatus(orderModel.id.toString());
                          if (currentStatus != null && currentStatus != orderModel.status) {
                            ShowToastDialog.closeLoader();
                            ShowToastDialog.showToast("This booking was updated meanwhile and is now: @status".trParams({'status': currentStatus.tr}));
                            await controller.getDineBooking();
                            return;
                          }
                          orderModel.status = Constant.orderRejected;
                          // Same write as the status change.
                          orderModel.markEndedByVendor(
                            action: CancelAction.rejected,
                            reason: rejection.reason,
                            code: rejection.code,
                            byName: isBlankText(controller.vendorModel.value.title) ? orderModel.vendor?.title : controller.vendorModel.value.title,
                          );
                          final bool? isRejected = await FireStoreUtils.setBookedOrder(orderModel);
                          if (isRejected != true) {
                            // Not saved: the guest is not told, and the card
                            // goes back to what is stored.
                            ShowToastDialog.closeLoader();
                            ShowToastDialog.showToast("Could not update this booking. Please check your connection and try again.".tr);
                            await controller.getDineBooking();
                            return;
                          }
                          SendNotification.sendFcmMessage(Constant.dineInCanceled, orderModel.author?.fcmToken ?? '', {'orderId': orderModel.id}, recipientId: orderModel.authorID ?? orderModel.author?.id, orderStatus: orderModel.status);
                          controller.getDineBooking();
                          ShowToastDialog.closeLoader();
                        },
                      ),
                    ),
                    const DsGap(DsSpace.md),
                    Expanded(
                      child: DsButton.primary(
                        label: "Accept".tr,
                        icon: Icons.check_rounded,
                        expand: true,
                        color: c.success,
                        onPressed: () async {
                          ShowToastDialog.showLoader("Please wait.".tr);
                          orderModel.status = Constant.orderAccepted;
                          await FireStoreUtils.setBookedOrder(orderModel);
                          SendNotification.sendFcmMessage(Constant.dineInAccepted, orderModel.author?.fcmToken ?? '', {'orderId': orderModel.id}, recipientId: orderModel.authorID ?? orderModel.author?.id, orderStatus: orderModel.status);
                          controller.getDineBooking();
                          ShowToastDialog.closeLoader();
                        },
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Info extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _Info({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: c.textMuted),
        const DsGap(DsSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: t.caption),
              const DsGap(2),
              Text(value, style: t.label),
            ],
          ),
        ),
      ],
    );
  }
}
