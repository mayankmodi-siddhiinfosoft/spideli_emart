import 'package:customer/models/onprovider_order_model.dart' show ExtraCharge;
import 'package:customer/utils/platform_fee_charge.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/screen_ui/cab_service_screens/widget/service_verified.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:dotted_border/dotted_border.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../../controllers/on_demand_order_details_controller.dart';
import '../../constant/constant.dart';
import '../../themes/show_toast_dialog.dart';
import '../multi_vendor_service/chat_screens/chat_screen.dart';
import '../widgets/order_ui.dart';
import '../../widget/cancel_reason_sheet.dart';
import '../../widget/cancellation_info_view.dart';
import 'on_demand_payment_screen.dart';
import 'on_demand_review_screen.dart';
import 'task_job_section.dart';
import 'package:customer/utils/order_receipt_pdf.dart';
import 'package:customer/utils/booking_tasks_receipt.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/receipt_signature.dart';

/// Archetype F – booking detail: status hero, service recap, the people on
/// the job (worker / provider) and the bill, with the payment actions.
class OnDemandOrderDetailsScreen extends StatelessWidget {
  const OnDemandOrderDetailsScreen({super.key, this.tag, this.focusTasks = false});

  /// Registers the controller under this tag. A tapped push opens the
  /// booking with one (`OnDemandBookingOpener`), so it never reuses the
  /// controller of another booking's details screen that is already open.
  final String? tag;

  /// Opened from a push about one of its tasks (client point 71): the screen
  /// scrolls to the Tasks section.
  final bool focusTasks;

  @override
  Widget build(BuildContext context) {
    return GetX<OnDemandOrderDetailsController>(
      init: OnDemandOrderDetailsController(),
      tag: tag,
      builder: (controller) {
        final t = context.dsText;
        final l = context.dsLayout;
        final order = controller.onProviderOrder.value;
        final String status = order?.status ?? '';
        // The worker's and provider's badges (F33); black hides call and chat.
        final Future<AccountMark> workerMark = controller.workerMark;
        final Future<AccountMark> providerMark = controller.providerMark;

        return DsScaffold(
          appBar: DsAppBar(
            title: "Order Details".tr,
            subtitle: status.isEmpty ? null : status.tr,
            actions: [
              // PDF receipt: download / share (spec 7.6).
              if (controller.onProviderOrder.value != null)
                DsIconButton(
                  icon: Icons.receipt_long_outlined,
                  semanticLabel: "Order Details".tr,
                  variant: DsIconButtonVariant.tonal,
                  onPressed: () => OrderReceiptPdf.showOptions(context, () => OrderReceiptPdf.fromProviderOrder(controller)),
                ),
            ],
          ),
          maxContentWidth: DsLayout.contentMax,
          body:
              controller.isLoading.value
                  ? const Padding(padding: EdgeInsets.all(DsSpace.lg), child: DsSkeletonDetail(mediaHeight: 120))
                  : SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.lg, l.gutter, DsSpace.xxl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: DsFadeSlideIn.stagger([
                        // Who cancelled / rejected and why (CANCEL-REASON-CONTRACT);
                        // `reason` is the pre-contract field.
                        if (controller.onProviderOrder.value != null)
                          CancellationInfoBlock(
                            status: status,
                            fields: controller.onProviderOrder.value!,
                            fallbackReason: controller.onProviderOrder.value!.reason,
                            padding: const EdgeInsets.only(bottom: DsSpace.md),
                          ),

                        // Status + booking id + address hero.
                        DsCard.tinted(
                          tone: DsTone.fromStatus(status),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              OrderIdHeader(
                                title: 'Booking ID'.tr,
                                id: controller.onProviderOrder.value?.id ?? '',
                                statusLabel: status.tr,
                                status: status,
                                pulse: status == Constant.orderOngoing,
                                copySemanticLabel: "Booking ID Copied".tr,
                                onCopy: () {
                                  final bookingId = controller.onProviderOrder.value?.id ?? '';
                                  if (bookingId.isEmpty) return;
                                  Clipboard.setData(ClipboardData(text: bookingId)).then((value) {
                                    SnackBar snackBar = SnackBar(
                                      content: Text("Booking ID Copied".tr, textAlign: TextAlign.center, style: t.bodyStrong.withColor(context.dsColors.onSurfaceInverse)),
                                      backgroundColor: context.dsColors.surfaceInverse,
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(snackBar);
                                  });
                                },
                              ),
                              const DsDivider(spacing: DsSpace.md),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(Icons.location_on_outlined, size: 18, color: context.dsColors.iconDefault),
                                  const DsGap(DsSpace.sm),
                                  Expanded(
                                    child: Text(
                                      "${'Booking Address :'.tr}  ${controller.onProviderOrder.value?.address?.getFullAddress() ?? ''}",
                                      style: t.body,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const DsGap(DsSpace.md),

                        // Booked service.
                        DsCard.outlined(
                          padding: const EdgeInsets.all(DsSpace.md),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              DsImage(
                                url:
                                    (controller.onProviderOrder.value != null && controller.onProviderOrder.value!.provider.photos.isNotEmpty)
                                        ? controller.onProviderOrder.value!.provider.photos.first
                                        : Constant.placeHolderImage,
                                height: 80,
                                width: 80,
                                radius: DsRadius.md,
                              ),
                              const DsGap(DsSpace.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(controller.onProviderOrder.value?.provider.title ?? "", style: t.titleSm),
                                    const DsGap(DsSpace.sm),
                                    Wrap(
                                      spacing: DsSpace.sm,
                                      runSpacing: DsSpace.xs,
                                      children: [
                                        DsBadge(
                                          label:
                                              '${'Date:'.tr} ${controller.onProviderOrder.value?.scheduleDateTime != null ? DateFormat('dd-MMM-yyyy').format(controller.onProviderOrder.value!.scheduleDateTime!.toDate()) : ""}',
                                          icon: Icons.event_outlined,
                                          small: true,
                                        ),
                                        DsBadge(
                                          label:
                                              '${'Time:'.tr} ${controller.onProviderOrder.value?.scheduleDateTime != null ? DateFormat('hh:mm a').format(controller.onProviderOrder.value!.scheduleDateTime!.toDate()) : ""}',
                                          icon: Icons.schedule_outlined,
                                          small: true,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Worker block.
                        (controller.onProviderOrder.value?.status == Constant.orderAccepted ||
                                    controller.onProviderOrder.value?.status == Constant.orderAssigned ||
                                    controller.onProviderOrder.value?.status == Constant.orderOngoing ||
                                    controller.onProviderOrder.value?.status == Constant.orderCompleted) &&
                                (controller.onProviderOrder.value?.workerId != null && controller.onProviderOrder.value!.workerId!.isNotEmpty)
                            ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                DsSectionHeader(title: 'About Worker'.tr, icon: Icons.engineering_outlined),
                                DsCard.outlined(
                                  padding: const EdgeInsets.all(DsSpace.md),
                                  child: Column(
                                    children: [
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          DsAvatar(
                                            imageUrl: controller.worker.value?.profilePictureURL ?? '',
                                            name: controller.workerName,
                                            size: 56,
                                            ring: true,
                                          ),
                                          const DsGap(DsSpace.md),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                MarkBuilder(
                                                  future: workerMark,
                                                  builder: (context, mark) => ServiceVerified.nameText(controller.workerName, mark: mark, style: t.titleSm),
                                                ),
                                                const DsGap(DsSpace.xs),
                                                Row(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Icon(Icons.location_on_outlined, size: 15, color: context.dsColors.iconDefault),
                                                    const DsGap(DsSpace.xs),
                                                    Expanded(child: Text(displayAddress(controller.worker.value?.address), style: t.bodySm)),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          const DsGap(DsSpace.sm),
                                          // Rating Box
                                          DsBadge(
                                            label:
                                                (controller.worker.value != null && double.parse(controller.worker.value!.reviewsCount.toString()) != 0)
                                                    ? (double.parse(controller.worker.value!.reviewsSum.toString()) / double.parse(controller.worker.value!.reviewsCount.toString()))
                                                        .toStringAsFixed(1)
                                                    : '0',
                                            tone: DsTone.warning,
                                            icon: Icons.star_rounded,
                                            small: true,
                                          ),
                                        ],
                                      ),
                                      Visibility(
                                        visible: controller.onProviderOrder.value?.status == Constant.orderCompleted ? true : false,
                                        child: Padding(
                                          padding: const EdgeInsets.only(top: DsSpace.md),
                                          child: DsButton.tonal(
                                            label: 'Add Review'.tr,
                                            icon: Icons.rate_review_outlined,
                                            expand: true,
                                            onPressed: () async {
                                              final result = await Get.to(() => OnDemandReviewScreen(), arguments: {'order': controller.onProviderOrder.value, 'reviewFor': "Worker"});

                                              // If review was submitted successfully
                                              if (result == true) {
                                                await controller.getData();
                                              }
                                            },
                                          ),
                                        ),
                                      ),
                                      controller.onProviderOrder.value?.status == Constant.orderAccepted ||
                                              controller.onProviderOrder.value?.status == Constant.orderOngoing ||
                                              controller.onProviderOrder.value?.status == Constant.orderAssigned
                                          ? MarkBuilder(
                                              future: workerMark,
                                              // No call or chat with a deleted account (F33).
                                              builder: (context, mark) => mark.isDeleted
                                                  ? const SizedBox()
                                                  : Padding(
                                                  padding: const EdgeInsets.only(top: DsSpace.md),
                                                  child: Row(
                                                    children: [
                                                      Expanded(
                                                        child: DsButton.secondary(
                                                          label: 'Call'.tr,
                                                          icon: Icons.call_rounded,
                                                          onPressed: () async {
                                                            Constant.makePhoneCall(controller.worker.value?.phoneNumber ?? '');
                                                          },
                                                        ),
                                                      ),
                                                      const DsGap(DsSpace.md),
                                                      Expanded(
                                                        child: DsButton.primary(
                                                          label: 'Chat'.tr,
                                                          icon: Icons.chat_bubble_outline_rounded,
                                                          onPressed: () async {
                                                            ShowToastDialog.showLoader("Please wait...".tr);
                                                            ShowToastDialog.closeLoader();

                                                            Get.to(
                                                              const ChatScreen(),
                                                              arguments: {
                                                                "senderName": Constant.userModel?.fullName(),
                                                                "receivedName": "${controller.worker.value?.firstName ?? ''} ${controller.worker.value?.lastName ?? ''}",
                                                                "orderId": controller.onProviderOrder.value?.id,
                                                                "receivedId": controller.worker.value?.id,
                                                                "senderId": Constant.userModel?.id,
                                                                "senderProfileUrl": Constant.userModel?.profilePictureURL,
                                                                "receivedProfileUrl": controller.worker.value?.profilePictureURL,
                                                                "token": controller.worker.value?.fcmToken,
                                                                "chatType": Constant.userRoleWorker,
                                                                "receivedMark": await workerMark,
                                                              },
                                                            );
                                                          },
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                            )
                                          : SizedBox(),
                                    ],
                                  ),
                                ),
                              ],
                            )
                            : SizedBox(),

                        // Provider block.
                        DsSectionHeader(title: "About provider".tr, icon: Icons.storefront_outlined),
                        DsCard.outlined(
                          padding: const EdgeInsets.all(DsSpace.md),
                          child: Column(
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  DsAvatar(
                                    imageUrl: controller.providerUser.value?.profilePictureURL ?? '',
                                    name: controller.providerName,
                                    size: 56,
                                    ring: true,
                                  ),
                                  const DsGap(DsSpace.md),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        MarkBuilder(
                                          future: providerMark,
                                          builder: (context, mark) => ServiceVerified.nameText(controller.providerName, mark: mark, style: t.titleSm),
                                        ),
                                        const DsGap(DsSpace.xs),
                                        Text(controller.providerUser.value?.email ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm),
                                      ],
                                    ),
                                  ),
                                  const DsGap(DsSpace.sm),
                                  // Rating Box
                                  DsBadge(
                                    label:
                                        (controller.providerUser.value != null && double.parse(controller.providerUser.value!.reviewsCount.toString()) != 0)
                                            ? (double.parse(controller.providerUser.value!.reviewsSum.toString()) / double.parse(controller.providerUser.value!.reviewsCount.toString()))
                                                .toStringAsFixed(1)
                                            : '0',
                                    tone: DsTone.warning,
                                    icon: Icons.star_rounded,
                                    small: true,
                                  ),
                                ],
                              ),
                              Visibility(
                                visible: controller.onProviderOrder.value?.status == Constant.orderCompleted ? true : false,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: DsSpace.md),
                                  child: DsButton.tonal(
                                    label: 'Add Review'.tr,
                                    icon: Icons.rate_review_outlined,
                                    expand: true,
                                    onPressed: () async {
                                      final result = await Get.to(() => OnDemandReviewScreen(), arguments: {'order': controller.onProviderOrder.value, 'reviewFor': "Provider"});
                                      if (result == true) {
                                        await controller.getData();
                                      }
                                    },
                                  ),
                                ),
                              ),
                              controller.onProviderOrder.value?.status == Constant.orderAccepted ||
                                      controller.onProviderOrder.value?.status == Constant.orderOngoing ||
                                      controller.onProviderOrder.value?.status == Constant.orderAssigned
                                  ? MarkBuilder(
                                      future: providerMark,
                                      // No call or chat with a deleted account (F33).
                                      builder: (context, mark) => mark.isDeleted
                                          ? const SizedBox()
                                          : Padding(
                                          padding: const EdgeInsets.only(top: DsSpace.md),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: DsButton.secondary(
                                                  label: 'Call'.tr,
                                                  icon: Icons.call_rounded,
                                                  onPressed: () async {
                                                    Constant.makePhoneCall(controller.providerUser.value?.phoneNumber ?? controller.onProviderOrder.value?.provider.phoneNumber ?? '');
                                                  },
                                                ),
                                              ),
                                              if ((Constant.isSubscriptionModelApplied == false && Constant.sectionConstantModel?.adminCommision?.isEnabled == false) ||
                                                  ((Constant.isSubscriptionModelApplied == true || Constant.sectionConstantModel?.adminCommision?.isEnabled == true) &&
                                                      controller.onProviderOrder.value?.provider.subscriptionPlan?.features?.chat == true))
                                                const DsGap(DsSpace.md),
                                              if ((Constant.isSubscriptionModelApplied == false && Constant.sectionConstantModel?.adminCommision?.isEnabled == false) ||
                                                  ((Constant.isSubscriptionModelApplied == true || Constant.sectionConstantModel?.adminCommision?.isEnabled == true) &&
                                                      controller.onProviderOrder.value?.provider.subscriptionPlan?.features?.chat == true))
                                                Expanded(
                                                  child: DsButton.primary(
                                                    label: 'Chat'.tr,
                                                    icon: Icons.chat_bubble_outline_rounded,
                                                    onPressed: () async {
                                                      ShowToastDialog.showLoader("Please wait...".tr);

                                                      ShowToastDialog.closeLoader();

                                                      Get.to(
                                                        const ChatScreen(),
                                                        arguments: {
                                                          "senderName": Constant.userModel?.fullName(),
                                                          "receivedName": "${controller.providerUser.value?.firstName ?? ''} ${controller.providerUser.value?.lastName ?? ''}",
                                                          "orderId": controller.onProviderOrder.value?.id,
                                                          "receivedId": controller.providerUser.value?.id,
                                                          "senderId": Constant.userModel?.id,
                                                          "senderProfileUrl": Constant.userModel?.profilePictureURL,
                                                          "receivedProfileUrl": controller.providerUser.value?.profilePictureURL,
                                                          "token": controller.providerUser.value?.fcmToken,
                                                          "chatType": Constant.userRoleProvider,
                                                          "receivedMark": await providerMark,
                                                        },
                                                      );
                                                    },
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                    )
                                  : SizedBox(),
                            ],
                          ),
                        ),

                        // The tasks of a job over several days.
                        if (controller.onProviderOrder.value != null) TaskJobSection(order: controller.onProviderOrder.value!, focus: focusTasks),

                        // Bill.
                        (controller.onProviderOrder.value?.status != Constant.orderCompleted || controller.onProviderOrder.value?.status != Constant.orderCancelled) &&
                                controller.onProviderOrder.value?.provider.priceUnit == "Fixed"
                            ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                DsSectionHeader(title: "Price Detail".tr, icon: Icons.receipt_long_outlined),
                                priceTotalRow(context, controller),
                              ],
                            )
                            : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                controller.onProviderOrder.value?.paymentStatus == false || controller.onProviderOrder.value?.extraPaymentStatus == false
                                    ? Column(
                                      children: [
                                        controller.couponList.isNotEmpty
                                            ? SizedBox(
                                              height: 92,
                                              child: ListView.builder(
                                                itemCount: controller.couponList.length,
                                                scrollDirection: Axis.horizontal,
                                                padding: EdgeInsets.zero,
                                                itemBuilder: (context, index) {
                                                  final coupon = controller.couponList[index];
                                                  return GestureDetector(onTap: () => controller.applyCoupon(coupon), child: buildOfferItem(context, controller, index));
                                                },
                                              ),
                                            )
                                            : Container(),
                                        buildPromoCode(context, controller),
                                      ],
                                    )
                                    : Offstage(),
                                DsSectionHeader(title: "Price Detail".tr, icon: Icons.receipt_long_outlined),
                                priceTotalRow(context, controller),
                              ],
                            ),

                        // Extra charges: one row per charge, then their total.
                        if (controller.onProviderOrder.value?.hasExtraCharges == true)
                          Padding(
                            padding: const EdgeInsets.only(top: DsSpace.md),
                            child: DsCard.tinted(
                              tone: DsTone.warning,
                              padding: const EdgeInsets.all(DsSpace.md),
                              child: Column(
                                children: [
                                  for (final ExtraCharge charge in controller.onProviderOrder.value!.extraChargeItems)
                                    OrderMoneyRow(
                                      label: charge.description.isEmpty ? "Extra charge".tr : charge.description,
                                      value:
                                          "${Constant.amountShow(amount: charge.amount.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))} · ${(charge.paid ? 'Paid' : 'Pending').tr}",
                                    ),
                                  OrderMoneyRow(
                                    label: "Total Extra Charges : ".tr,
                                    strongLabel: true,
                                    value: Constant.amountShow(
                                      amount: controller.onProviderOrder.value!.extraChargesTotal.toString(),
                                      currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        // The admin's signature (F65) closes the bill.
                        const ReceiptSignatureBlock(),
                        const DsGap(DsSpace.md),

                        // Reschedule + cancel.
                        Visibility(
                          visible: controller.onProviderOrder.value?.status == Constant.orderPlaced || controller.onProviderOrder.value?.newScheduleDateTime != null ? true : false,
                          child: DsCard.outlined(
                            padding: const EdgeInsets.all(DsSpace.md),
                            child: Column(
                              children: [
                                controller.onProviderOrder.value?.newScheduleDateTime != null
                                    ? OrderMoneyRow(
                                      label: "New Date : ".tr,
                                      strongLabel: true,
                                      value: DateFormat('dd-MMM-yyyy hh:mm a').format(controller.onProviderOrder.value!.newScheduleDateTime!.toDate()),
                                    )
                                    : SizedBox(),
                                controller.onProviderOrder.value?.status == Constant.orderPlaced || controller.onProviderOrder.value?.status == Constant.orderAccepted
                                    ? Padding(
                                      padding: const EdgeInsets.only(top: DsSpace.md),
                                      child: DsButton.dangerTonal(
                                        label: "Cancel Booking".tr,
                                        icon: Icons.cancel_outlined,
                                        expand: true,
                                        onPressed: () {
                                          showCancelBookingDialog(context, controller);
                                        },
                                      ),
                                    )
                                    : SizedBox(),
                              ],
                            ),
                          ),
                        ),
                        const DsGap(DsSpace.lg),
                        (controller.onProviderOrder.value?.unpaidExtraChargesTotal ?? 0) > 0 && controller.onProviderOrder.value?.status == Constant.orderOngoing
                            ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                              child: DsButton.primary(
                                label: 'Pay Extra Amount'.tr,
                                icon: Icons.account_balance_wallet_outlined,
                                size: DsButtonSize.lg,
                                expand: true,
                                onPressed: () async {
                                  // Only the charges not paid yet.
                                  final double finalTotalAmount = controller.onProviderOrder.value!.unpaidExtraChargesTotal;
                                  Get.to(() => OnDemandPaymentScreen(), arguments: {'onDemandOrderModel': controller.onProviderOrder, 'totalAmount': finalTotalAmount, 'isExtra': true});
                                },
                              ),
                            )
                            : SizedBox(),
                        controller.onProviderOrder.value?.provider.priceUnit != "Fixed" && controller.onProviderOrder.value?.paymentStatus == false
                            ? Visibility(
                              visible: controller.onProviderOrder.value?.status == Constant.orderOngoing ? true : false,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                                child: DsButton.primary(
                                  label: 'Pay Now'.tr,
                                  icon: Icons.lock_outline_rounded,
                                  size: DsButtonSize.lg,
                                  expand: true,
                                  onPressed: () async {
                                    double finalTotalAmount = 0.0;
                                    // With the extra charges not paid yet (paid ones are not charged twice).
                                    finalTotalAmount = controller.totalAmount.value + controller.onProviderOrder.value!.unpaidExtraChargesTotal;
                                    controller.onProviderOrder.value?.discount = controller.discountAmount.toString();
                                    controller.onProviderOrder.value?.discountType = controller.discountType.toString();
                                    controller.onProviderOrder.value?.discountLabel = controller.discountLabel.toString();
                                    controller.onProviderOrder.value?.couponCode = controller.offerCode.toString();

                                    Get.to(() => OnDemandPaymentScreen(), arguments: {'onDemandOrderModel': controller.onProviderOrder, 'totalAmount': finalTotalAmount, 'isExtra': false});
                                  },
                                ),
                              ),
                            )
                            : SizedBox(),
                      ]),
                    ),
                  ),
        );
      },
    );
  }

  /// Ticket-style coupon chip.
  Widget buildOfferItem(BuildContext context, OnDemandOrderDetailsController controller, int index) {
    return Obx(() {
      final coupon = controller.couponList[index];
      final c = context.dsColors;
      final t = context.dsText;

      return Container(
        margin: const EdgeInsetsDirectional.only(end: DsSpace.md, top: DsSpace.sm, bottom: DsSpace.sm),
        child: DottedBorder(
          options: RoundedRectDottedBorderOptions(strokeWidth: 1, radius: const Radius.circular(DsRadius.md), color: c.brand),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Image(image: AssetImage('assets/images/offer_icon.png'), height: 22, width: 22),
                    const DsGap(DsSpace.sm),
                    Text(
                      coupon.discountType == "Fix Price" ? "${Constant.amountShow(amount: coupon.discount.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))} ${'OFF'.tr}" : "${coupon.discount} ${'% Off'.tr}",
                      style: t.titleSm.tabular,
                    ),
                  ],
                ),
                const DsGap(DsSpace.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(coupon.code ?? '', style: t.labelSm.withColor(c.brandStrong)),
                    Container(margin: const EdgeInsets.symmetric(horizontal: DsSpace.md), width: 1, height: 12, color: c.border),
                    Text("valid till ".tr + controller.getDate(coupon.expiresAt!.toDate().toString()), style: t.caption),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget buildPromoCode(BuildContext context, OnDemandOrderDetailsController controller) {
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.sm),
      child: DsCard.outlined(
        padding: const EdgeInsets.all(DsSpace.md),
        onTap: () {
          Get.bottomSheet(promoCodeSheet(context, controller), isScrollControlled: true, isDismissible: true, backgroundColor: Colors.transparent, enableDrag: true);
        },
        child: Row(
          children: [
            Image.asset("assets/images/reedem.png", height: 44, width: 44),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Promo Code".tr, overflow: TextOverflow.ellipsis, style: t.titleSm),
                  const DsGap(DsSpace.xxs),
                  Text("Apply promo code".tr, overflow: TextOverflow.ellipsis, style: t.bodySm),
                ],
              ),
            ),
            DsIconButton(
              icon: Icons.add_rounded,
              semanticLabel: "Apply promo code".tr,
              variant: DsIconButtonVariant.tonal,
              onPressed: () {
                Get.bottomSheet(promoCodeSheet(context, controller), isScrollControlled: true, isDismissible: true, backgroundColor: Colors.transparent, enableDrag: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget promoCodeSheet(BuildContext context, OnDemandOrderDetailsController controller) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsSheet(
      title: 'Redeem Your Coupons'.tr,
      showClose: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Image(image: AssetImage('assets/images/redeem_coupon.png'), width: 100),
          const DsGap(DsSpace.lg),
          Text("Voucher or Coupon code".tr, textAlign: TextAlign.center, style: t.bodySecondary),
          const DsGap(DsSpace.lg),
          DottedBorder(
            options: RoundedRectDottedBorderOptions(strokeWidth: 1, radius: const Radius.circular(DsRadius.md), color: c.brand),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
              child: TextFormField(
                textAlign: TextAlign.center,
                style: t.titleSm.tabular,
                controller: controller.couponTextController.value,
                decoration: InputDecoration(border: InputBorder.none, hintText: "Write Coupon Code".tr, hintStyle: t.bodySecondary),
              ),
            ),
          ),
          const DsGap(DsSpace.xl),
          DsButton.primary(
            label: "REDEEM NOW".tr,
            size: DsButtonSize.lg,
            expand: true,
            onPressed: () {
              final inputCode = controller.couponTextController.value.text.trim().toLowerCase();
              print("Entered code: $inputCode");
              print("Available coupons: ${controller.couponList.map((e) => e.code).toList()}");

              final matchingCoupon = controller.couponList.firstWhereOrNull((c) => (c.code ?? '').trim().toLowerCase() == inputCode);

              if (matchingCoupon != null) {
                print("✅ Coupon matched: ${matchingCoupon.code}");
                controller.applyCoupon(matchingCoupon);
                Future.delayed(const Duration(milliseconds: 300), () {
                  Get.back();
                });
              } else {
                print("❌ No matching coupon found");
                ShowToastDialog.showToast("Applied coupon not valid.".tr);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget priceTotalRow(BuildContext context, OnDemandOrderDetailsController controller) {
    return Obx(() {
      final c = context.dsColors;
      final t = context.dsText;
      return DsCard.outlined(
        padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
        child: Column(
          children: [
            rowText(
              context,
              "Price".tr,
              //Constant.amountShow(amount: controller.price.value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId)),
              controller.onProviderOrder.value?.provider.disPrice == "" || controller.onProviderOrder.value?.provider.disPrice == "0"
                  ? "${Constant.amountShow(amount: controller.onProviderOrder.value?.provider.price.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))} × ${controller.onProviderOrder.value?.quantity.toStringAsFixed(2)}    ${Constant.amountShow(amount: controller.price.value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))}"
                  : "${Constant.amountShow(amount: controller.onProviderOrder.value?.provider.disPrice.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))} × ${controller.onProviderOrder.value?.quantity.toStringAsFixed(2)}    ${Constant.amountShow(amount: controller.price.value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))}",
            ),
            // The booking's tasks (F66), right after the service line, with
            // their own totals: they are paid apart from the booking.
            if (controller.onProviderOrder.value != null)
              BookingTasksReceiptLive(
                db: FireStoreUtils.fireStore,
                bookingId: controller.onProviderOrder.value!.id,
                booking: controller.onProviderOrder.value!.stored,
                money: (double value) => Constant.amountShow(amount: value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId)),
              ),
            controller.discountAmount.value != 0 ? const DsDivider(spacing: DsSpace.xs) : const SizedBox(),
            controller.discountAmount.value != 0
                ? OrderMoneyRow(
                  label:
                      "${"Discount".tr} ${controller.discountType.value == 'Percentage' || controller.discountType.value == 'Percent' ? "(${controller.discountLabel.value}%)" : "(${Constant.amountShow(amount: controller.discountLabel.value, currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))})"}",
                  labelExtra: Text(controller.offerCode.value, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                  value:
                      "(-${Constant.amountShow(amount: controller.discountAmount.value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))})",
                  valueColor: c.dangerStrong,
                )
                : const SizedBox(),

            const DsDivider(spacing: DsSpace.xs),
            // The fee this booking recorded (what is in its total), if any.
            if (PlatformFeeCharge.parse(controller.onProviderOrder.value?.platformFee) > 0)
              rowText(context, "Platform fee".tr, Constant.amountShow(amount: PlatformFeeCharge.parse(controller.onProviderOrder.value?.platformFee).toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))),
            if (PlatformFeeCharge.parse(controller.onProviderOrder.value?.platformFee) > 0) const DsDivider(spacing: DsSpace.xs),
            InkWell(
              onTap: () {
                showBillBifurcationDialog(context, controller);
              },
              child: rowText(context, "Tax amount".tr, Constant.amountShow(amount: (controller.taxAmount.value).toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId)), underline: true),
            ),
            // Total Amount
            const DsDivider(spacing: DsSpace.xs),
            rowText(context, "Total Amount".tr, Constant.amountShow(amount: controller.totalAmount.value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId)), total: true),
            // A task job: the service and its tasks together. The tasks' own
            // totals are in their section, after the service line (F66).
            if (controller.onProviderOrder.value?.hasTasks == true) ...[
              const DsDivider(spacing: DsSpace.xs),
              rowText(context, "Job total".tr, Constant.amountShow(amount: (controller.totalAmount.value + controller.onProviderOrder.value!.tasksTotal).toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId)), total: true),
            ],
          ],
        ),
      );
    });
  }

  /// Bill line of the price card — the shared row, so it lines up with every
  /// other bill in the app.
  Widget rowText(BuildContext context, String title, String value, {bool? underline, bool total = false}) {
    const EdgeInsets padding = EdgeInsets.symmetric(vertical: DsSpace.sm);
    if (total) return OrderTotalRow(label: title, value: value, divider: false, padding: padding);
    return OrderMoneyRow(label: title, value: value, underline: underline == true, padding: padding);
  }

  /// Mandatory reason (CANCEL-REASON-CONTRACT): backing out of the sheet
  /// changes nothing — no status, refund or wallet movement.
  Future<void> showCancelBookingDialog(BuildContext context, OnDemandOrderDetailsController controller) async {
    final reason = await CancelReasonSheet.show(title: "Why are you cancelling this booking?".tr);
    if (reason == null) return;
    await controller.cancelBooking(reason);
  }

  void showBillBifurcationDialog(BuildContext context, OnDemandOrderDetailsController controller) {
    showDialog(
      context: context,
      builder: (context) {
        return DsDialog(
          title: "Tax Details".tr,
          icon: Icons.receipt_long_outlined,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              amountRow(context, title: "Tax on Order Total".tr, amount: Constant.amountShow(amount: controller.orderTaxAmount.value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))),
              const DsDivider(spacing: DsSpace.sm),
              amountRow(context, title: "Tax on Platform Fee".tr, amount: Constant.amountShow(amount: controller.platformTaxAmount.value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId))),
              const DsDivider(spacing: DsSpace.sm),
              amountRow(context, title: "Total Tax Amount".tr, amount: Constant.amountShow(amount: controller.taxAmount.value.toString(), currency: RegionService.currencyForRecord(controller.onProviderOrder.value?.regionId)), highlight: true),
            ],
          ),
          primaryLabel: "Close".tr,
          onPrimary: () => Navigator.pop(context),
        );
      },
    );
  }

  Widget amountRow(BuildContext context, {required String title, required String amount, bool highlight = false}) {
    if (highlight) return OrderTotalRow(label: title.tr, value: amount, divider: false, padding: EdgeInsets.zero);
    return OrderMoneyRow(label: title.tr, value: amount, padding: EdgeInsets.zero);
  }
}
