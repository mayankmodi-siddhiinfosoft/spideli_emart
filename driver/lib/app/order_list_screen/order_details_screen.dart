import 'package:driver/app/home_screen/home_screen.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/controllers/home_controller.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/app/widgets/cancellation_block.dart';
import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/models/order_model.dart';
import 'package:driver/services/assigned_delivery_orders.dart';
import 'package:driver/app/widgets/order_line_addons.dart';
import 'package:driver/app/widgets/order_ui.dart';
import 'package:driver/app/widgets/pod_block.dart';
import 'package:driver/utils/address_format.dart';
import 'package:driver/utils/region_service.dart';
import 'package:driver/utils/traffic_bill.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/order_details_controller.dart';
import 'package:driver/models/cart_product_model.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/themes/theme_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:driver/widget/account_mark_of.dart';
import 'package:driver/utils/receipt_signature.dart';

/// Archetype J (detail) — receipt. A tinted summary header with the order id
/// and status, the route below it, then the item manifest and a bill card
/// whose "To Pay" line is the emphasised total.
class OrderDetailsScreen extends StatelessWidget {
  const OrderDetailsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeController = Get.find<ThemeController>();
    // Kept as the observable read that rebuilds this screen on a theme change;
    // colors now come from `context.dsColors`.
    themeController.isDark.value;
    return GetX(
        init: OrderDetailsController(),
        builder: (controller) {
          final bool isLoading = controller.isLoading.value;
          final OrderModel order = controller.orderModel.value;
          return DsScaffold(
            title: "Order Details".tr,
            // This screen is a receipt; an order still assigned to the driver
            // gets a way back to the screen where it can be picked up and
            // delivered, instead of a dead end with no action at all. Decided
            // on the LIVE order: this one is the Orders list's one-time read.
            bottomBar: !isLoading && order.id != null && !AssignedDeliveryOrders.terminalStatuses.contains(order.status)
                ? _ContinueDeliveryBar(key: ValueKey(order.id), order: order)
                : null,
            body: DsAsync(
              isLoading: isLoading,
              skeleton: const DsSkeletonDetail(mediaHeight: 120),
              builder: (context) => ListView(
                padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
                children: DsFadeSlideIn.stagger([
                  Padding(padding: const EdgeInsets.only(bottom: DsSpace.lg), child: _summaryCard(context, controller)),
                  if (_cancellation(controller) != null)
                    Padding(padding: const EdgeInsets.only(bottom: DsSpace.lg), child: CancellationBlock(summary: _cancellation(controller))),
                  // Proof of delivery by customer OTP: only once verified.
                  if (controller.orderModel.value.pod?.isVerified == true)
                    Padding(padding: const EdgeInsets.only(bottom: DsSpace.lg), child: PodVerifiedBlock(pod: controller.orderModel.value.pod)),
                  Padding(padding: const EdgeInsets.only(bottom: DsSpace.xl), child: _routeCard(context, controller)),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DsSectionHeader(title: "Order Details".tr, icon: Icons.shopping_bag_outlined, padding: EdgeInsets.zero),
                      const DsGap(DsSpace.md),
                      _productsCard(context, controller),
                      const DsGap(DsSpace.xl),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DsSectionHeader(title: "Bill Details".tr, icon: Icons.receipt_long_outlined, padding: EdgeInsets.zero),
                      const DsGap(DsSpace.md),
                      controller.orderModel.value.paymentMethod == 'cod' ? _codBillCard(context, controller) : _payoutBillCard(context, controller),
                      // The admin's signature (F65) closes the bill.
                      const ReceiptSignatureBlock(),
                    ],
                  ),
                ]),
              ),
            ),
          );
        });
  }

  CancellationSummary? _cancellation(OrderDetailsController controller) {
    final order = controller.orderModel.value;
    return CancellationSummary.of(status: order.status, info: order.cancellation, storeWord: CancellationSummary.storeWordFor(order.sectionId));
  }

  Widget _summaryCard(BuildContext context, OrderDetailsController controller) {
    final status = controller.orderModel.value.status.toString();
    return DsCard.tinted(
      tone: DsTone.fromStatus(status),
      padding: const EdgeInsets.all(DsSpace.lg),
      child: OrderIdHeader(
        label: "Order".tr,
        id: controller.orderModel.value.id.toString(),
        copiedMessage: "Order ID copied to clipboard".tr,
        trailing: DsStatusChip(label: status.tr, status: status, pulse: DsTone.fromStatus(status) == DsTone.info),
      ),
    );
  }

  Widget _routeCard(BuildContext context, OrderDetailsController controller) {
    return DsCard(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: DsRouteStops(
        stops: [
          DsRouteStop(
            kind: DsStopKind.pickup,
            label: "${controller.orderModel.value.vendor!.title}",
            labelBadge: RecordBadge(id: controller.orderModel.value.vendorID, kind: AccountKind.store, size: 14),
            address: AddressFormat.clean(controller.orderModel.value.vendor?.location),
          ),
          DsRouteStop(
            kind: DsStopKind.drop,
            label: AddressFormat.join([controller.orderModel.value.address?.addressAs, controller.orderModel.value.author?.fullName()], separator: ' · '),
            labelBadge: RecordBadge(id: controller.orderModel.value.authorID, size: 14),
            address: controller.orderModel.value.address?.getFullAddress() ?? '',
          ),
        ],
      ),
    );
  }

  Widget _productsCard(BuildContext context, OrderDetailsController controller) {
    final t = context.dsText;
    final products = controller.orderModel.value.products ?? <CartProductModel>[];
    final currency = RegionService.currencyForRecord(controller.orderModel.value.regionId);

    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.sm),
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: products.length,
        physics: const NeverScrollableScrollPhysics(),
        separatorBuilder: (context, index) => const DsDivider(spacing: DsSpace.md),
        itemBuilder: (context, index) {
          CartProductModel cartProductModel = products[index];
          final bool discounted =
              double.parse(cartProductModel.discountPrice == null || cartProductModel.discountPrice!.isEmpty ? "0.0" : cartProductModel.discountPrice.toString()) > 0;
          return OrderItemRow(
            name: "${cartProductModel.name}",
            imageUrl: cartProductModel.photo.toString(),
            quantityLabel: "x ${cartProductModel.quantity}",
            price: discounted
                ? Constant.amountShow(currency: currency, amount: cartProductModel.discountPrice.toString())
                : Constant.amountShow(currency: currency, amount: cartProductModel.price),
            originalPrice: discounted ? Constant.amountShow(currency: currency, amount: cartProductModel.price) : null,
            details: [
              if (!(cartProductModel.variantInfo == null || cartProductModel.variantInfo!.variantOptions!.isEmpty)) ...[
                const DsGap(DsSpace.md),
                Text("Variants".tr, style: t.labelSm),
                const DsGap(DsSpace.xs),
                Wrap(
                  spacing: DsSpace.sm,
                  runSpacing: DsSpace.sm,
                  children: List.generate(
                    cartProductModel.variantInfo!.variantOptions!.length,
                    (i) => DsBadge(
                      label:
                          "${cartProductModel.variantInfo!.variantOptions!.keys.elementAt(i)} : ${cartProductModel.variantInfo!.variantOptions![cartProductModel.variantInfo!.variantOptions!.keys.elementAt(i)]}",
                      small: true,
                    ),
                  ).toList(),
                ),
              ],
              OrderLineAddons(product: cartProductModel, currency: currency),
            ],
          );
        },
      ),
    );
  }

  /// The delivery fee as the bill shows it: what the traffic added has its own
  /// row (client point 103). A free delivery holds none.
  ({double base, double charge}) _deliveryFee(OrderDetailsController controller, int? decimals) {
    final OrderModel order = controller.orderModel.value;
    final bool free = order.vendor?.isSelfDelivery == true || order.isFreeDelivery == true;
    return TrafficBill.split(controller.deliveryCharges.value, free ? 0 : TrafficBill.chargeOf(order.trafficPricing), decimals: decimals ?? 2);
  }

  /// Cash-on-delivery: the driver collects the full customer bill.
  Widget _codBillCard(BuildContext context, OrderDetailsController controller) {
    final c = context.dsColors;
    final t = context.dsText;
    final currency = RegionService.currencyForRecord(controller.orderModel.value.regionId);
    final bool showTips = !(controller.orderModel.value.takeAway == true ||
        controller.orderModel.value.vendor!.isSelfDelivery == true ||
        controller.orderModel.value.isFreeDelivery == true);
    final fee = _deliveryFee(controller, currency?.decimalDigits);

    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.sm),
      child: Column(
        children: [
          /// Item Total
          OrderMoneyRow(
            label: "Item totals".tr,
            value: Constant.amountShow(currency: currency, amount: controller.subTotal.value.toString()),
            divider: true,
          ),

          /// Coupon Discount
          OrderMoneyRow(
            label: "Coupon Discount".tr,
            value: "- (${Constant.amountShow(currency: currency, amount: controller.couponAmount.value.toString())})",
            valueTone: DsTone.danger,
            divider: true,
          ),

          /// Special Discount
          if (controller.orderModel.value.vendor!.specialDiscountEnable == true)
            OrderMoneyRow(
              label: "Special Discount".tr,
              value: "- (${Constant.amountShow(currency: currency, amount: controller.specialDiscountAmount.value.toString())})",
              valueTone: DsTone.danger,
              divider: true,
            ),

          /// Packaging
          OrderMoneyRow(
            label: "Packaging charge".tr,
            value: Constant.amountShow(currency: currency, amount: controller.packagingCharge.value.toString()),
            divider: true,
          ),

          /// Delivery Fee
          if (controller.orderModel.value.takeAway == false)
            OrderMoneyRow(
              label: "Delivery Fee".tr,
              divider: true,
              valueWidget: (controller.orderModel.value.vendor!.isSelfDelivery == true || controller.orderModel.value.isFreeDelivery == true)
                  ? Text(
                      'Free Delivery'.tr,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyStrong.withColor(c.successStrong),
                    )
                  : Text(
                      Constant.amountShow(currency: currency, amount: fee.base.toString()),
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyStrong.tabular,
                    ),
            ),

          /// What the traffic added to the fee (client point 103)
          if (controller.orderModel.value.takeAway == false && fee.charge > 0)
            OrderMoneyRow(label: "Traffic charge".tr, divider: true, value: Constant.amountShow(currency: currency, amount: fee.charge.toString())),

          /// Delivery Tips
          if (showTips)
            OrderMoneyRow(
              label: "Delivery Tips".tr,
              value: Constant.amountShow(currency: currency, amount: controller.deliveryTips.toString()),
              divider: true,
            ),

          /// Platform Fee
          OrderMoneyRow(
            label: "Platform fee".tr,
            value: Constant.amountShow(currency: currency, amount: controller.platformFee.value.toString()),
            divider: true,
          ),

          /// Tax
          InkWell(
            onTap: () {
              showBillBifurcationDialog(context, controller);
            },
            child: OrderMoneyRow(
              label: "Tax amount".tr,
              labelIcon: Icons.info_outline_rounded,
              divider: true,
              valueWidget: Text(
                Constant.amountShow(currency: currency, amount: controller.totalTaxAmount.value.toString()),
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.bodyStrong.withColor(c.brandStrong).tabular,
              ),
            ),
          ),

          /// To Pay
          OrderTotalRow(
            label: "To Pay".tr,
            value: Constant.amountShow(currency: currency, amount: controller.totalAmount.value.toString()),
            divider: false,
          ),
        ],
      ),
    );
  }

  /// Prepaid orders: the driver only sees their own delivery payout.
  Widget _payoutBillCard(BuildContext context, OrderDetailsController controller) {
    final c = context.dsColors;
    final t = context.dsText;
    final currency = RegionService.currencyForRecord(controller.orderModel.value.regionId);
    final bool showTips = !(controller.orderModel.value.takeAway == true ||
        controller.orderModel.value.vendor!.isSelfDelivery == true ||
        controller.orderModel.value.isFreeDelivery == true);
    final bool driverTaxed = controller.orderModel.value.takeAway != true && controller.orderModel.value.vendor?.isSelfDelivery != true;
    final driverDeliveryTax = controller.orderModel.value.driverDeliveryTax ?? [];
    final fee = _deliveryFee(controller, currency?.decimalDigits);

    return DsCard(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.sm),
      child: Column(
        children: [
          OrderMoneyRow(
            label: "Delivery Fee".tr,
            divider: true,
            valueWidget: (controller.orderModel.value.vendor!.isSelfDelivery == true || controller.orderModel.value.isFreeDelivery == true)
                ? Text(
                    'Free Delivery'.tr,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyStrong.withColor(c.successStrong),
                  )
                : Text(
                    Constant.amountShow(currency: currency, amount: fee.base.toString()),
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyStrong.tabular,
                  ),
          ),

          /// What the traffic added to the fee (client point 103)
          if (fee.charge > 0) OrderMoneyRow(label: "Traffic charge".tr, divider: true, value: Constant.amountShow(currency: currency, amount: fee.charge.toString())),

          /// Delivery Tips
          if (showTips)
            OrderMoneyRow(
              label: "Delivery Tips".tr,
              value: Constant.amountShow(currency: currency, amount: controller.deliveryTips.toString()),
              divider: true,
            ),

          if (driverTaxed)
            for (int index = 0; index < driverDeliveryTax.length; index++)
              OrderMoneyRow(
                label: "${driverDeliveryTax[index].title} ${'Tax on Delivery Fee'.tr}",
                value: Constant.amountShow(
                    currency: currency,
                    amount: Constant.calculateTax(
                      taxModel: driverDeliveryTax[index],
                      amount: (controller.deliveryCharges.value).toString(),
                    ).toString()),
                divider: true,
              ),

          /// To Pay
          OrderTotalRow(
            label: "To Pay".tr,
            value: Constant.amountShow(currency: currency, amount: controller.totalAmount.value.toString()),
            divider: false,
          ),
        ],
      ),
    );
  }
}

void showBillBifurcationDialog(BuildContext context, OrderDetailsController controller) {
  final currency = RegionService.currencyForRecord(controller.orderModel.value.regionId);
  final bool driverTaxed = controller.orderModel.value.takeAway != true && controller.orderModel.value.vendor?.isSelfDelivery != true;
  final driverDeliveryTax = controller.orderModel.value.driverDeliveryTax ?? [];
  final packagingTax = controller.orderModel.value.packagingTax ?? [];
  final platformTax = controller.orderModel.value.platformTax ?? [];

  showDialog(
    context: context,
    builder: (context) {
      return DsDialog(
        title: "Tax Details".tr,
        icon: Icons.percent_rounded,
        primaryLabel: "Close".tr,
        onPrimary: () => Navigator.pop(context),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            controller.orderModel.value.taxScope == 'product'
                ? OrderMoneyRow(
                    label: "Tax on item total".tr,
                    value: Constant.amountShow(currency: currency, amount: controller.productTaxAmount.value.toString()),
                    divider: true,
                  )
                : OrderMoneyRow(
                    label: "Tax on Order Total".tr,
                    value: Constant.amountShow(currency: currency, amount: controller.orderTaxAmount.value.toString()),
                    divider: true,
                  ),
            if (driverTaxed)
              for (int index = 0; index < driverDeliveryTax.length; index++)
                OrderMoneyRow(
                  label: "${driverDeliveryTax[index].title} ${'Tax on Delivery Fee'.tr}",
                  value: Constant.amountShow(
                      currency: currency,
                      amount: Constant.calculateTax(
                        taxModel: driverDeliveryTax[index],
                        amount: (controller.deliveryCharges.value).toString(),
                      ).toString()),
                  divider: true,
                ),
            for (int index = 0; index < packagingTax.length; index++)
              OrderMoneyRow(
                label: "${packagingTax[index].title} ${'Tax on Packaging Fee'.tr}",
                value: controller.packagingCharge.value == 0.0
                    ? Constant.amountShow(currency: currency, amount: controller.packagingCharge.value.toString())
                    : Constant.amountShow(
                        currency: currency,
                        amount: Constant.calculateTax(
                          taxModel: packagingTax[index],
                          amount: controller.packagingCharge.value.toString(),
                        ).toString()),
                divider: true,
              ),
            for (int index = 0; index < platformTax.length; index++)
              OrderMoneyRow(
                label: "${platformTax[index].title} ${'Tax on Platform Fee'.tr}",
                value: controller.platformFee.value == 0.0
                    ? Constant.amountShow(currency: currency, amount: controller.platformFee.value.toString())
                    : Constant.amountShow(
                        currency: currency,
                        amount: Constant.calculateTax(
                          taxModel: platformTax[index],
                          amount: controller.platformFee.value.toString(),
                        ).toString()),
                divider: true,
              ),
            OrderTotalRow(
              label: "Total Tax Amount".tr,
              value: Constant.amountShow(currency: currency, amount: controller.totalTaxAmount.value.toString()),
              divider: false,
            ),
          ],
        ),
      );
    },
  );
}

/// "Continue delivery": shown only once the order, re-read now, is still
/// this driver's to work, and re-read again when pressed. The Orders list
/// reads its orders once, so the button could appear for an order already
/// completed or handed to someone else.
class _ContinueDeliveryBar extends StatefulWidget {
  final OrderModel order;

  const _ContinueDeliveryBar({super.key, required this.order});

  @override
  State<_ContinueDeliveryBar> createState() => _ContinueDeliveryBarState();
}

class _ContinueDeliveryBarState extends State<_ContinueDeliveryBar> {
  OrderModel? _live;
  bool _busy = false;

  static bool _canContinue(OrderModel order) {
    final String? uid = Constant.userModel?.id;
    if (!AssignedDeliveryOrders.isWorkableFor(order, uid)) return false;
    return AssignedDeliveryOrders.isNamedFor(order, uid) || (Constant.userModel?.inProgressOrderID ?? const []).contains(order.id);
  }

  @override
  void initState() {
    super.initState();
    _read().then((live) {
      if (mounted) setState(() => _live = live);
    });
  }

  Future<OrderModel?> _read() async {
    final String? id = widget.order.id;
    return id == null ? null : FireStoreUtils.getOrderById(id);
  }

  Future<void> _continue() async {
    if (_busy) return;
    _busy = true;
    ShowToastDialog.showLoader("Please wait".tr);
    final OrderModel? live = await _read();
    ShowToastDialog.closeLoader();
    _busy = false;
    if (!mounted) return;
    if (live == null || live.id == null || !_canContinue(live)) {
      setState(() => _live = live);
      ShowToastDialog.showToast("This order is no longer assigned to you.".tr);
      return;
    }
    if (Constant.singleOrderReceive == true) {
      // Single-order mode: the dashboard's home tab is the job screen. It is
      // told which order to show; on its own it showed whatever it selected
      // (another job, or nothing for an order missing from the driver's
      // `inProgressOrderID`).
      HomeController.continueDelivery(live.id!);
      Get.back();
      if (Get.isRegistered<DashBoardController>()) {
        Get.find<DashBoardController>().drawerIndex.value = 0;
      }
    } else {
      Get.to(const HomeScreen(isAppBarShow: true), arguments: {"orderModel": live});
    }
  }

  @override
  Widget build(BuildContext context) {
    final OrderModel? live = _live;
    if (live == null || !_canContinue(live)) return const SizedBox.shrink();
    return DsStickyBar(
      child: DsButton.primary(
        label: "Continue delivery".tr,
        icon: Icons.delivery_dining_rounded,
        expand: true,
        onPressed: _continue,
      ),
    );
  }
}
