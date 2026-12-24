import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:get/get.dart';
import 'package:vendor/utils/multi_store_note.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/themes/theme_controller.dart';
import 'package:vendor/app/product_rating_view_screen/product_rating_view_screen.dart';
import 'package:vendor/app/widgets/order_ui.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/order_details_controller.dart';
import 'package:vendor/models/cart_product_model.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/utils/account_marks.dart';
import 'package:vendor/utils/account_status.dart';
import 'package:vendor/utils/cancellation.dart';
import 'package:vendor/utils/pod_otp.dart';
import 'package:vendor/utils/store_order_write.dart';
import 'package:vendor/widget/cancellation_block.dart';
import 'package:vendor/widget/order_attachment_view.dart';
import 'package:vendor/widget/pod_block.dart';
import 'package:vendor/utils/receipt_signature.dart';
import 'package:vendor/widget/order_line_addons.dart';
import 'package:vendor/widget/wholesale_tag.dart';

/// Order detail: a status hero, customer / items / bill / driver sections
/// (two panes on tablets) and the receipt + print actions in a sticky bar.
class OrderDetailsScreen extends StatelessWidget {
  const OrderDetailsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeController = Get.find<ThemeController>();
    final isDark = themeController.isDark.value;
    return GetX(
      init: OrderDetailsController(),
      builder: (controller) {
        final c = context.dsColors;
        final t = context.dsText;
        final l = context.dsLayout;

        if (controller.isLoading.value) {
          return DsScaffold(title: "Order Summary".tr, body: const DsSkeletonDetail(mediaHeight: 140));
        }

        final OrderModel order = controller.orderModel.value;
        final String status = order.status.toString();
        final DsTone statusTone = DsTone.fromStatus(status);

        // ---------------- Status hero ----------------
        // One heading, one value: the id never wraps and the status chip sits
        // on the heading's first line.
        final Widget statusHero = DsCard.gradient(
          gradient: DsGradients.tone(context, statusTone == DsTone.neutral ? DsTone.brand : statusTone),
          child: Row(
            children: [
              DsIconWell(icon: _statusIcon(statusTone), onBrand: true, size: 52),
              DsGap.lg,
              Expanded(
                child: OrderIdHeader(
                  label: "Order".tr,
                  shortId: Constant.orderId(orderId: controller.orderModel.value.id.toString()),
                  fullId: controller.orderModel.value.id.toString(),
                  onGradient: true,
                  statusChip: Container(
                    padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: DsRadius.brPill),
                    child: Text(
                      controller.orderModel.value.status.toString().tr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.labelSm.copyWith(color: Colors.white),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

        // ---------------- Customer ----------------
        final Widget customer = DsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  DsAvatar(imageUrl: controller.orderModel.value.author?.profilePictureURL, name: controller.orderModel.value.author?.fullName(), size: 48),
                  DsGap.md,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // The customer's badge (F33): green, grey, or black when
                        // the account was deleted (the order keeps its name).
                        RecordName(
                          id: order.authorID ?? order.author?.id,
                          rule: PersonRule.customer,
                          text: (mark) => Text(UserModel.nameOf(controller.orderModel.value.author, deleted: mark.isDeleted), style: t.titleSm),
                        ),
                        const DsGap(DsSpace.xxs),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Icon(controller.orderModel.value.takeAway == true ? Icons.shopping_bag_outlined : Icons.location_on_outlined, size: 15, color: c.textMuted),
                            ),
                            DsGap.xs,
                            Expanded(
                              child: controller.orderModel.value.takeAway == true
                                  ? Text("Take Away".tr, style: t.bodySm)
                                  : Text(
                                      // Formatter drops "null" / blank parts
                                      // (report #17).
                                      (controller.orderModel.value.address?.getFullAddress() ?? '').isEmpty
                                          ? "No address on this order".tr
                                          : controller.orderModel.value.address!.getFullAddress(),
                                      style: t.bodySm,
                                    ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (controller.orderModel.value.scheduleTime != null) ...[
                DsGap.md,
                DsCard.tinted(
                  tone: DsTone.warning,
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
                  radius: DsRadius.md,
                  child: Row(
                    children: [
                      Icon(Icons.event_outlined, size: 18, color: c.warningStrong),
                      DsGap.sm,
                      Expanded(child: Text("Schedule Time".tr, style: t.bodySm.copyWith(color: c.textPrimary))),
                      Text(Constant.timestampToDateTime(controller.orderModel.value.scheduleTime!).tr, style: t.label.copyWith(color: c.warningStrong)),
                    ],
                  ),
                ),
              ],
              if (!(controller.orderModel.value.notes == null || controller.orderModel.value.notes!.isEmpty)) ...[
                DsGap.xs,
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DsButton.ghost(
                    label: "View Remarks".tr,
                    icon: Icons.sticky_note_2_outlined,
                    size: DsButtonSize.sm,
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return viewRemarkDialog(controller, isDark, controller.orderModel.value);
                        },
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        );

        // ---------------- Items ----------------
        final List<CartProductModel> products = controller.orderModel.value.products!;
        final Widget items = DsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int index = 0; index < products.length; index++) ...[
                if (index > 0) Padding(padding: const EdgeInsets.symmetric(vertical: DsSpace.md), child: Divider(height: 1, thickness: 1, color: c.divider)),
                _productBlock(context, controller, products[index], isDark),
              ],
            ],
          ),
        );

        // ---------------- Bill ----------------
        // One money row per line: muted label left, tabular amount right, so
        // every figure in the block lines up in one column.
        final Widget bill = DsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              /// Item Total
              OrderMoneyRow(
                label: "Item totals".tr,
                value: Constant.amountShow(currency: controller.orderCurrency, amount: controller.subTotal.value.toString()),
              ),

              /// Coupon Discount
              OrderMoneyRow(
                label: "Coupon Discount".tr,
                value: "- (${Constant.amountShow(currency: controller.orderCurrency, amount: controller.couponAmount.value.toString())})",
                valueColor: c.dangerStrong,
              ),

              /// Special Discount
              if (controller.orderModel.value.vendor?.specialDiscountEnable == true)
                OrderMoneyRow(
                  label: "Special Discount".tr,
                  value: "- (${Constant.amountShow(currency: controller.orderCurrency, amount: controller.specialDiscountAmount.value.toString())})",
                  valueColor: c.dangerStrong,
                ),

              if (controller.orderModel.value.packagingChargeEnable == true)
                OrderMoneyRow(
                  label: "Packaging charge".tr,
                  value: Constant.amountShow(currency: controller.orderCurrency, amount: controller.packagingCharge.value.toString()),
                ),
              sectionDivider(isDark),

              /// Tax
              InkWell(
                borderRadius: DsRadius.brSm,
                onTap: () {
                  showBillBifurcationDialog(context, isDark, controller);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Center(
                    child: OrderMoneyRow(
                      label: "Tax amount".tr,
                      value: Constant.amountShow(currency: controller.orderCurrency, amount: controller.totalTaxAmount.value.toString()),
                      labelColor: c.brandStrong,
                      underlineLabel: true,
                    ),
                  ),
                ),
              ),

              /// To Pay
              OrderTotalRow(
                label: "To Pay".tr,
                value: Constant.amountShow(currency: controller.orderCurrency, amount: controller.totalAmount.value.toString()),
                background: c.brandSoft,
                borderRadius: DsRadius.brMd,
              ),
            ],
          ),
        );

        // ---------------- Delivery man ----------------
        // Shown once someone has the order: the store's own delivery man, or
        // a platform driver who accepted the dispatch offer ("Driver
        // Accepted", then "Order Shipped" - DRIVER_DISPATCH_DOCUMENTATION.md
        // §5C) - and after delivery. Not while the offer is only pending.
        final UserModel? deliveryMan = controller.deliveryMan.value;
        final bool showDriver = StoreOrderWrite.showsDeliveryMan(
          status: order.status,
          driverId: (order.driverID ?? '').trim().isNotEmpty ? order.driverID : deliveryMan?.id,
          takeAway: order.takeAway == true,
          isPosOrder: order.isPosOrder == true,
        );
        // The delivery man's badge (F33, documents rule): the account the
        // order names, read from the server; no call to a deleted account.
        final String driverId = (order.driverID ?? '').trim().isNotEmpty ? order.driverID!.trim() : (deliveryMan?.id ?? '');
        final Widget? driver = showDriver
            ? PersonMark(
                id: driverId,
                rule: PersonRule.documents,
                builder: (context, driverMark) => DsCard(
                  child: Row(
                    children: [
                      DsAvatar(imageUrl: deliveryMan?.profilePictureURL ?? '', name: deliveryMan?.fullName(), size: 44, fallbackIcon: Icons.delivery_dining_rounded),
                      DsGap.md,
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AccountName(
                              mark: driverMark,
                              // No copy on the order and no profile: the account is gone.
                              child: Text(driverMark.isDeleted ? UserModel.nameOf(deliveryMan, deleted: true) : deliveryMan?.fullName().trim() ?? '', style: t.bodyStrong),
                            ),
                            Text(deliveryMan?.email ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm),
                          ],
                        ),
                      ),
                      if ((deliveryMan?.phoneNumber ?? '').trim().isNotEmpty && !driverMark.isDeleted)
                        DsIconButton(
                          semanticLabel: "Call".tr,
                          variant: DsIconButtonVariant.brand,
                          size: 48,
                          onPressed: () {
                            Constant.makePhoneCall(deliveryMan?.phoneNumber ?? '');
                          },
                          child: SvgPicture.asset("assets/icons/ic_phone_call.svg", width: 22, height: 22, colorFilter: ColorFilter.mode(c.brandStrong, BlendMode.srcIn)),
                        ),
                    ],
                  ),
                ),
              )
            : null;

        Widget section(String? title, IconData? icon, Widget child) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null) DsSectionHeader(title: title, icon: icon, padding: const EdgeInsets.only(top: DsSpace.xl, bottom: DsSpace.sm)),
            child,
          ],
        );

        final List<Widget> primaryColumn = [
          statusHero,
          // Client point 115: the customer bought from several stores at once.
          if (order.isMultiStore)
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.lg),
              child: DsInlineAlert(
                key: const Key('multi_store_note'),
                tone: DsTone.info,
                icon: Icons.storefront_outlined,
                title: MultiStoreNote.badge(order.multiStoreCount),
                message: MultiStoreNote.message(order.multiStoreCount),
              ),
            ),
          // Spec F52: the customer's document (a prescription), at the top.
          if (order.attachment != null) Padding(padding: const EdgeInsets.only(top: DsSpace.lg), child: OrderAttachmentTile(document: order.attachment!)),
          section(null, null, Padding(padding: const EdgeInsets.only(top: DsSpace.lg), child: customer)),
          section("Items".tr, Icons.receipt_long_outlined, items),
        ];
        // Who cancelled / rejected the order, why and when, with the drivers
        // who passed on it (2 Oct 2026 contract). Every ended order shows it,
        // "No reason recorded" for one from before reasons were required.
        final bool ended = CancellationDetails.isEndedStatus(order.status);
        final Widget? cancellation = ended ? CancellationBlock(details: order.cancellation, showDriverRejections: true) : null;
        // A live order a driver passed on still lists who passed and why.
        final Widget? driverPasses = !ended && order.driverRejections.isNotEmpty ? DsCard(child: DriverPassesList(passes: order.driverRejections)) : null;

        // Proof of delivery (3 Oct 2026 contract): who delivered and when
        // the customer's code was verified, or that a code is awaited. An
        // order from before the contract has no `pod` and shows neither.
        final Widget? proofOfDelivery = OrderPod.showsVerified(order.pod)
            ? PodVerifiedBlock(pod: order.pod!, takeAway: order.takeAway == true)
            : OrderPod.showsWaiting(order.pod, order.status)
            ? PodWaitingNote(takeAway: order.takeAway == true)
            : null;

        final List<Widget> secondaryColumn = [
          if (proofOfDelivery != null) section("Proof of delivery".tr, Icons.verified_outlined, proofOfDelivery),
          if (cancellation != null) section(order.cancellation.isRejected ? "Rejection".tr : "Cancellation".tr, Icons.cancel_outlined, cancellation),
          if (driverPasses != null) section("Passed by drivers".tr, Icons.delivery_dining_outlined, driverPasses),
          section("Bill details".tr, Icons.payments_outlined, bill),
          if (driver != null) section("Delivery Man Information".tr, Icons.delivery_dining_outlined, driver),
        ];

        final Widget content = l.isWide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: DsFadeSlideIn.stagger(primaryColumn))),
                  DsGap.xl,
                  Expanded(
                    flex: 2,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: DsFadeSlideIn.stagger(secondaryColumn, delay: DsMotion.stagger * 2)),
                  ),
                ],
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: DsFadeSlideIn.stagger([...primaryColumn, ...secondaryColumn]));

        return DsScaffold(
          title: "Order Summary".tr,
          body: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.md, l.gutter, DsSpace.xxl),
            // The admin's signature (F65) closes the receipt, under both
            // columns on a tablet.
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [content, const ReceiptSignatureBlock()]),
          ),
          bottomBar: DsStickyBar(
            maxWidth: DsLayout.wideMax,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DsButton.secondary(label: "Download receipt".tr, icon: Icons.download_rounded, onPressed: () => controller.downloadReceipt()),
                    ),
                    DsGap.md,
                    Expanded(
                      child: DsButton.primary(label: "Share receipt".tr, icon: Icons.ios_share_rounded, onPressed: () => controller.shareReceipt()),
                    ),
                  ],
                ),
                DsGap.sm,
                DsButton.tonal(
                  label: "Print Invoice".tr,
                  icon: Icons.print_outlined,
                  expand: true,
                  onPressed: () async {
                    controller.printTicket(context);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static IconData _statusIcon(DsTone tone) => switch (tone) {
    DsTone.success => Icons.task_alt_rounded,
    DsTone.danger => Icons.block_rounded,
    DsTone.warning => Icons.schedule_rounded,
    DsTone.info => Icons.local_shipping_outlined,
    _ => Icons.receipt_long_rounded,
  };

  Widget _productBlock(BuildContext context, OrderDetailsController controller, CartProductModel product, bool isDark) {
    final c = context.dsColors;
    final t = context.dsText;
    Widget chip(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
      decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: DsRadius.brSm, border: Border.all(color: c.border)),
      child: Text(text, textAlign: TextAlign.start, style: t.bodySm),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OrderItemRow(
          name: "${product.name}".tr,
          quantityLabel: "×${product.quantity}",
          price: Constant.amountShow(currency: controller.orderCurrency, amount: (product.unitPrice * double.parse(product.quantity.toString())).toString()),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              WholesaleTag(product: product, isDark: isDark),
              product.taxSetting!.isEmpty
                  ? const SizedBox()
                  : Padding(
                      padding: const EdgeInsets.only(top: DsSpace.xxs),
                      child: Text(
                        "Tax: ${Constant.getTaxDisplayText(product.taxSetting, currency: controller.orderCurrency)}",
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.caption.copyWith(color: c.brandStrong),
                      ),
                    ),
            ],
          ),
          trailing: Semantics(
            button: true,
            child: InkWell(
              borderRadius: DsRadius.brXs,
              splashColor: Colors.transparent,
              onTap: () {
                Get.to(const ProductRatingViewScreen(), arguments: {"orderModel": controller.orderModel.value, "productId": product.id});
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.star_rounded, size: 16, color: c.warning),
                    const DsGap(DsSpace.xxs),
                    Text("View Ratings".tr, style: t.link.copyWith(fontSize: 13)),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!(product.variantInfo == null || product.variantInfo!.variantOptions!.isEmpty)) ...[
          const DsGap(DsSpace.xs),
          Text("Variants".tr.toUpperCase(), textAlign: TextAlign.start, style: t.overline),
          const DsGap(DsSpace.xs),
          Wrap(
            spacing: 6.0,
            runSpacing: 6.0,
            children: List.generate(product.variantInfo!.variantOptions!.length, (i) {
              return chip(
                "${product.variantInfo!.variantOptions!.keys.elementAt(i)} : ${product.variantInfo!.variantOptions![product.variantInfo!.variantOptions!.keys.elementAt(i)]}",
              );
            }).toList(),
          ),
        ],
        OrderLineAddons(product: product, currency: controller.orderCurrency),
      ],
    );
  }

  Dialog viewRemarkDialog(OrderDetailsController controller, isDark, OrderModel orderModel) {
    return Dialog(
      insetPadding: const EdgeInsets.all(DsSpace.lg),
      clipBehavior: Clip.antiAlias,
      child: Builder(
        builder: (context) {
          final t = context.dsText;
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(DsSpace.xxl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const DsIconWell(icon: Icons.sticky_note_2_outlined),
                      DsGap.md,
                      Expanded(child: Text("View Remarks".tr, style: t.title)),
                    ],
                  ),
                  DsGap.xl,
                  Text(orderModel.notes.toString(), textAlign: TextAlign.start, style: t.bodyLg),
                  DsGap.xxl,
                  DsButton.secondary(
                    label: "Cancel".tr,
                    expand: true,
                    onPressed: () async {
                      Get.back();
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget sectionDivider(bool isDark) {
    return Builder(
      builder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Divider(height: 1, thickness: 1, color: context.dsColors.divider),
      ),
    );
  }

  void showBillBifurcationDialog(BuildContext context, bool isDark, OrderDetailsController controller) {
    showDialog(
      context: context,
      builder: (context) {
        final t = context.dsText;
        return Dialog(
          insetPadding: const EdgeInsets.all(DsSpace.lg),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(DsSpace.xxl, DsSpace.xxl, DsSpace.xxl, DsSpace.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const DsIconWell(icon: Icons.receipt_long_outlined),
                      DsGap.md,
                      Expanded(child: Text("Tax Details".tr, style: t.title)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (controller.productTaxAmount.value > 0)
                    OrderMoneyRow(
                      label: "Tax on item total".tr,
                      value: Constant.amountShow(currency: controller.orderCurrency, amount: controller.productTaxAmount.value.toString()),
                    ),
                  if (controller.orderTaxAmount.value > 0)
                    OrderMoneyRow(
                      label: "Tax on Order Total".tr,
                      value: Constant.amountShow(currency: controller.orderCurrency, amount: controller.orderTaxAmount.value.toString()),
                    ),
                  sectionDivider(isDark),
                  if (controller.packagingTaxAmount.value > 0)
                    for (int index = 0; index < controller.orderModel.value.packagingTax!.length; index++)
                      OrderMoneyRow(
                        label: "${controller.orderModel.value.packagingTax![index].title} ${'Tax on Packaging Fee'.tr}".tr,
                        value: Constant.amountShow(
                          currency: controller.orderCurrency,
                          amount: Constant.calculateTax(taxModel: controller.orderModel.value.packagingTax![index], amount: controller.packagingCharge.value.toString()).toString(),
                        ),
                      ),
                  if (controller.packagingTaxAmount.value > 0) sectionDivider(isDark),

                  /// To Pay
                  OrderTotalRow(
                    label: "Total Tax Amount".tr,
                    value: Constant.amountShow(currency: controller.orderCurrency, amount: controller.totalTaxAmount.value.toString()),
                    divider: false,
                    padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                  ),
                  const SizedBox(height: 20),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: DsButton.ghost(label: "Close".tr, onPressed: () => Navigator.pop(context)),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
