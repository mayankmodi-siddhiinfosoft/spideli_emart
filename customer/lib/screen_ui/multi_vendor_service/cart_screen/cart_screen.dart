import 'package:customer/utils/address_type_label.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cart_controller.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/screen_ui/location_enable_screens/address_list_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/cart_screen/select_payment_screen.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/order_attachment.dart';
import 'package:customer/widget/order_attachment_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';

import '../../../models/currency_model.dart';
import '../../../models/user_model.dart';
import '../../../service/fire_store_utils.dart';
import '../../../themes/show_toast_dialog.dart';
import '../../../utils/gateway_request.dart';
import '../../../utils/product_delivery_charge.dart';
import '../../../utils/transaction_guard.dart';
import '../../../utils/wholesale_pricing.dart';
import '../../../widget/checkout_add_more_card.dart';
import '../../../widget/line_addons_view.dart';
import '../../../widget/quantity_stepper.dart';
import '../../../widget/schedule_picker.dart';
import '../../../widget/shop_widgets.dart';
import '../../widgets/order_ui.dart';
import '../restaurant_details_screen/restaurant_details_screen.dart';
import '../wallet_screen/wallet_screen.dart';
import 'coupon_list_screen.dart';
import 'package:customer/utils/section_words.dart';

/// Archetype C — cart + checkout. One vertical stack of labelled steps:
/// fulfilment, address, items, delivery timing, offers, bill, tip and remarks.
/// The payment method and the Pay Now button live in a sticky bar, with the
/// cashback note riding above them.
class CartScreen extends StatelessWidget {
  const CartScreen({super.key});

  /// "Add more": the cart's store, opened on top of this checkout so items go
  /// into the same cart. Coming back (Back, or the store's cart buttons) lands
  /// on this checkout as it was left - address, timing, coupon, tip, payment -
  /// and the cart is re-read so the bill covers what was added.
  Future<void> _addMore(CartController controller) async {
    final store = await controller.cartStore();
    if (store == null) return;
    await Get.to(const RestaurantDetailsScreen(returnToCart: true), arguments: {"vendorModel": store});
    await controller.reloadCart();
  }

  @override
  Widget build(BuildContext context) {
    return GetX(
      init: CartController(),
      builder: (controller) {
        final c = context.dsColors;
        final t = context.dsText;
        final isDark = context.dsIsDark;

        // Observables are read here, inside the tracked builder.
        final bool isEmpty = cartItem.isEmpty;
        final String foodType = controller.selectedFoodType.value;
        final bool isTakeAway = foodType == 'TakeAway';
        // Client point 115: a cart with products from several stores.
        final List<StoreBill> storeBills = controller.storeBills.toList();
        final bool multiStore = storeBills.length > 1;
        final bool selfDelivery = multiStore
            ? Constant.isSelfDeliveryFeature == true && storeBills.every((b) => b.store.isSelfDelivery == true)
            : controller.vendorModel.value.isSelfDelivery == true && Constant.isSelfDeliveryFeature == true;
        // Doc 60: with product delivery charges the fee comes from the
        // products' tiers, so it is "Free Delivery" only when that comes to 0.
        final bool freeDelivery = controller.productDeliveryChargeMode.value || multiStore ? controller.deliveryCharges.value <= 0 : selfDelivery;
        // Each store's products together, under its name.
        final List<CartProductModel> lines = multiStore ? storeBills.expand((b) => b.lines).toList() : cartItem.toList();
        String? storeNameOf(int index) {
          if (!multiStore) return null;
          final String? vendorId = lines[index].vendorID;
          if (index > 0 && lines[index - 1].vendorID == vendorId) return null;
          return storeBills.firstWhereOrNull((b) => b.store.id == vendorId)?.store.title ?? '';
        }
        final deliveryBreakdown = controller.productDeliveryBreakdown.toList();
        // Shimmer, not amounts, until the bill has been worked out once.
        final bool billLoading = !controller.isBillReady.value;
        final String deliveryType = controller.deliveryType.value;
        final double tips = controller.deliveryTips.value;
        final bool cashbackApply = controller.isCashbackApply.value;
        final String paymentMethod = controller.selectedPaymentMethod.value;
        final currency = controller.storeCurrency;
        // Spec F52: the section's Attached Document.
        final AttachmentMode attachmentMode = controller.attachmentMode.value;
        final OrderAttachment? attachment = controller.attachment.value;
        final String? attachmentPreview = controller.attachmentPreview.value;
        final bool attachmentUploading = controller.attachmentUploading.value;
        final bool placing = controller.isOrderPlaced.value;

        return DsScaffold(
          title: "Cart".tr,
          maxContentWidth: DsLayout.contentMax,
          body: isEmpty
              ? DsEmptyState(icon: Icons.shopping_cart_outlined, title: "Item Not available".tr)
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(DsSpace.lg, 0, DsSpace.lg, DsSpace.xxl),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Delivery / TakeAway at checkout; products the mode doesn't allow are flagged and blocked.
                      Padding(
                        padding: const EdgeInsets.only(bottom: DsSpace.lg),
                        child: OrderTypeToggle(value: foodType, isDark: isDark, onChanged: controller.setFoodType),
                      ),
                      isTakeAway
                          ? const SizedBox()
                          : DsCard.outlined(
                              margin: const EdgeInsets.only(bottom: DsSpace.xl),
                              padding: const EdgeInsets.all(DsSpace.lg),
                              semanticLabel: "Delivery Address".tr,
                              onTap: () {
                                Get.to(AddressListScreen())!.then((value) {
                                  if (value != null) {
                                    ShippingAddress shippingAddress = value;
                                    if (Constant.checkZoneCheck(shippingAddress.location!.latitude ?? 0.0, shippingAddress.location!.longitude ?? 0.0)) {
                                      controller.deliveryAddressChanged(shippingAddress);
                                    } else {
                                      ShowToastDialog.showToast("Service not available in this area".tr);
                                    }
                                  }
                                });
                              },
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.start,
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      Icon(Icons.near_me_outlined, size: 20, color: c.brandStrong),
                                      const DsGap(DsSpace.sm),
                                      Expanded(child: Text((controller.selectedAddress.value.addressAs ?? '').trim().isEmpty ? 'Delivery Address'.tr : addressTypeLabel(controller.selectedAddress.value.addressAs), style: t.label.withColor(c.brandStrong))),
                                      Icon(Icons.expand_more_rounded, color: c.iconDefault),
                                    ],
                                  ),
                                  const DsGap(DsSpace.xs),
                                  Text(controller.selectedAddress.value.getFullAddress(), style: t.bodySecondary),
                                ],
                              ),
                            ),
                      if (multiStore)
                        Padding(
                          padding: const EdgeInsets.only(bottom: DsSpace.md),
                          child: DsInlineAlert(
                            key: const Key('multi_store_note'),
                            tone: DsTone.info,
                            icon: Icons.storefront_outlined,
                            message: MultiStoreTexts.note.trParams({'count': '${storeBills.length}'}),
                          ),
                        ),
                      DsCard(
                        padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.md),
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemCount: lines.length,
                          physics: const NeverScrollableScrollPhysics(),
                          itemBuilder: (context, index) {
                            CartProductModel cartProductModel = lines[index];
                            final String? storeName = storeNameOf(index);
                            ProductModel? productModel;
                            FireStoreUtils.getProductById(cartProductModel.id!.split('~').first).then((value) {
                              productModel = value;
                            });
                            return DsPressable(
                              onTap: () async {
                                await FireStoreUtils.getVendorById(productModel!.vendorID.toString()).then((value) {
                                  if (value != null) {
                                    Get.to(const RestaurantDetailsScreen(), arguments: {"vendorModel": value});
                                  }
                                });
                              },
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (storeName != null)
                                    Padding(
                                      padding: EdgeInsets.only(top: index == 0 ? 0 : DsSpace.md, bottom: DsSpace.md),
                                      child: Row(
                                        children: [
                                          Icon(Icons.storefront_outlined, size: 18, color: c.brandStrong),
                                          const DsGap(DsSpace.xs),
                                          Expanded(child: Text(storeName, key: Key('cart_store_${cartProductModel.vendorID}'), style: t.label.withColor(c.brandStrong), maxLines: 1, overflow: TextOverflow.ellipsis)),
                                        ],
                                      ),
                                    ),
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      DsImage(url: cartProductModel.photo.toString(), height: 72, width: 72, radius: DsRadius.md, fit: BoxFit.cover, errorIcon: Icons.fastfood_outlined),
                                      const DsGap(DsSpace.md),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text("${cartProductModel.name}", style: t.bodyStrong),
                                            const DsGap(DsSpace.xxs),
                                            // Shimmer until the store (and so its currency) is
                                            // loaded: the price used to flip from one currency
                                            // to the other.
                                            billLoading
                                                ? const Padding(padding: EdgeInsets.symmetric(vertical: DsSpace.xxs), child: _AmountSkeleton(width: 96, height: 18))
                                                // Wholesale tier reached by this line's quantity (spec 8.2).
                                                : cartProductModel.linePrice.isWholesale
                                                ? Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      // Wrap, not Row: next to the stepper a long price
                                                      // would overflow, so the old price drops below.
                                                      Wrap(
                                                        spacing: DsSpace.xs,
                                                        crossAxisAlignment: WrapCrossAlignment.center,
                                                        children: [
                                                          Text(
                                                            Constant.amountShow(amount: cartProductModel.chargedUnitPrice.toString(), currency: currency),
                                                            style: t.titleSm.tabular.withColor(c.brandStrong),
                                                          ),
                                                          if (cartProductModel.lineMeta?.isWholesaleOnly != true)
                                                            Text(
                                                              Constant.amountShow(amount: cartProductModel.retailUnitPrice.toString(), currency: currency),
                                                              style: t.bodySm.tabular.strike,
                                                            ),
                                                        ],
                                                      ),
                                                      Text("${'Wholesale price'.tr} · ${'from'.tr} ${cartProductModel.linePrice.minQty} ${'pcs'.tr}", style: t.labelSm.withColor(c.brandStrong)),
                                                    ],
                                                  )
                                                : double.parse(cartProductModel.discountPrice.toString()) <= 0 ||
                                                      cartProductModel.retailUnitPrice != double.parse(cartProductModel.discountPrice.toString())
                                                ? Text(
                                                    Constant.amountShow(amount: cartProductModel.price, currency: currency),
                                                    style: t.titleSm.tabular.withColor(c.brandStrong),
                                                  )
                                                : Wrap(
                                                    spacing: DsSpace.xs,
                                                    crossAxisAlignment: WrapCrossAlignment.center,
                                                    children: [
                                                      Text(
                                                        Constant.amountShow(amount: cartProductModel.discountPrice.toString(), currency: currency),
                                                        style: t.titleSm.tabular.withColor(c.brandStrong),
                                                      ),
                                                      Text(
                                                        Constant.amountShow(amount: cartProductModel.price, currency: currency),
                                                        style: t.bodySm.tabular.strike,
                                                      ),
                                                    ],
                                                  ),
                                            Builder(
                                              builder: (context) {
                                                // Next cheaper tier, so the customer sees when the price
                                                // switches - the same helper the product page's note uses.
                                                if (billLoading) return const SizedBox.shrink();
                                                final next = LinePrice.nextTier(
                                                  tiers: cartProductModel.activeTiers,
                                                  quantity: cartProductModel.quantity ?? 0,
                                                  currentUnit: cartProductModel.chargedUnitPrice,
                                                );
                                                if (next == null) return const SizedBox.shrink();
                                                return Text(
                                                  "${'Buy'.tr} ${next.minQtyValue}+ ${'for'.tr} ${Constant.amountShow(amount: next.price, currency: currency)} ${'each'.tr}",
                                                  style: t.caption,
                                                );
                                              },
                                            ),
                                            // Sold in packs: the floor this line may not go below (zero still removes it).
                                            if (cartProductModel.lineMeta?.isWholesaleOnly == true && cartProductModel.minOrderQuantity > 1)
                                              Text(WholesalePricing.minimumLabel(cartProductModel.minOrderQuantity), style: t.labelSm.withColor(c.brandStrong)),
                                            if (cartProductModel.lineMeta != null && !cartProductModel.lineMeta!.fulfilment.contains(foodTypeToFulfilment(foodType)))
                                              Padding(
                                                padding: const EdgeInsets.only(top: DsSpace.xs),
                                                child: DsBadge(label: "${'Not available for'.tr} ${foodType.tr}", tone: DsTone.danger, icon: Icons.error_outline_rounded, small: true),
                                              ),
                                            if (Constant.taxScope == "product")
                                              cartProductModel.taxSetting?.isEmpty == true
                                                  ? const SizedBox()
                                                  : Text(
                                                      "${'Tax:'.tr} ${Constant.getTaxDisplayText(cartProductModel.taxSetting, currency: currency)}",
                                                      maxLines: 2,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: t.caption,
                                                    ),
                                          ],
                                        ),
                                      ),
                                      const DsGap(DsSpace.sm),
                                      QuantityStepper(
                                        quantity: cartProductModel.quantity ?? 0,
                                        label: cartProductModel.name ?? "Quantity".tr,
                                        // The line's pack floor, and the stock of
                                        // the exact variant this line holds.
                                        minQuantity: cartProductModel.minOrderQuantity,
                                        maxQuantity: _lineStock(productModel, cartProductModel),
                                        // Zero still removes the line.
                                        allowZero: true,
                                        onQuantity: (value) {
                                          controller.addToCart(cartProductModel: cartProductModel, isIncrement: value > (cartProductModel.quantity ?? 0), quantity: value);
                                        },
                                        onRemove: () {
                                          // Below a wholesale-only product's minimum quantity the line is removed.
                                          final int next = cartProductModel.quantity! - 1;
                                          controller.addToCart(cartProductModel: cartProductModel, isIncrement: false, quantity: next < cartProductModel.minOrderQuantity ? 0 : next);
                                        },
                                        onAdd: () {
                                          if (productModel!.itemAttribute != null) {
                                            if (productModel!.itemAttribute!.variants!.where((element) => element.variantSku == cartProductModel.variantInfo!.variantSku).isNotEmpty) {
                                              if (int.parse(
                                                        productModel!.itemAttribute!.variants!
                                                            .where((element) => element.variantSku == cartProductModel.variantInfo!.variantSku)
                                                            .first
                                                            .variantQuantity
                                                            .toString(),
                                                      ) >
                                                      (cartProductModel.quantity ?? 0) ||
                                                  int.parse(
                                                        productModel!.itemAttribute!.variants!
                                                            .where((element) => element.variantSku == cartProductModel.variantInfo!.variantSku)
                                                            .first
                                                            .variantQuantity
                                                            .toString(),
                                                      ) ==
                                                      -1) {
                                                controller.addToCart(cartProductModel: cartProductModel, isIncrement: true, quantity: cartProductModel.quantity! + 1);
                                              } else {
                                                ShowToastDialog.showToast("Out of stock".tr);
                                              }
                                            } else {
                                              if ((productModel!.quantity ?? 0) > (cartProductModel.quantity ?? 0) || productModel!.quantity == -1) {
                                                controller.addToCart(cartProductModel: cartProductModel, isIncrement: true, quantity: cartProductModel.quantity! + 1);
                                              } else {
                                                ShowToastDialog.showToast("Out of stock".tr);
                                              }
                                            }
                                          } else {
                                            if ((productModel!.quantity ?? 0) > (cartProductModel.quantity ?? 0) || productModel!.quantity == -1) {
                                              controller.addToCart(cartProductModel: cartProductModel, isIncrement: true, quantity: cartProductModel.quantity! + 1);
                                            } else {
                                              ShowToastDialog.showToast("Out of stock".tr);
                                            }
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                  cartProductModel.variantInfo == null || cartProductModel.variantInfo!.variantOptions == null || cartProductModel.variantInfo!.variantOptions!.isEmpty
                                      ? const SizedBox()
                                      : Padding(
                                          padding: const EdgeInsets.only(top: DsSpace.md),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text("Variants".tr, style: t.labelSm),
                                              const DsGap(DsSpace.xs),
                                              Wrap(
                                                spacing: DsSpace.xs,
                                                runSpacing: DsSpace.xs,
                                                children: List.generate(cartProductModel.variantInfo!.variantOptions!.length, (i) {
                                                  return _MetaPill(
                                                    label:
                                                        "${cartProductModel.variantInfo!.variantOptions!.keys.elementAt(i)} : ${cartProductModel.variantInfo!.variantOptions![cartProductModel.variantInfo!.variantOptions!.keys.elementAt(i)]}",
                                                  );
                                                }).toList(),
                                              ),
                                            ],
                                          ),
                                        ),
                                  // Each add-on at its own quantity: the stepper
                                  // above changes the product only.
                                  LineAddonsView(
                                    product: cartProductModel,
                                    currency: currency,
                                    onQuantity: (addon, quantity) => controller.setAddonQuantity(cartProductModel: cartProductModel, addon: addon, quantity: quantity),
                                  ),
                                ],
                              ),
                            );
                          },
                          separatorBuilder: (context, index) {
                            return const DsDivider(spacing: DsSpace.md);
                          },
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: DsSpace.md),
                        child: CheckoutAddMoreCard(onAddMore: () => _addMore(controller)),
                      ),
                      DsSectionHeader(title: "${'Delivery Type'.tr} ($foodType)".tr, icon: Icons.schedule_outlined),
                      isTakeAway
                          ? const SizedBox()
                          : _ChoiceRow(
                              title: "Instant Delivery".tr,
                              subtitle: "Standard".tr,
                              selected: deliveryType == "instant",
                              onTap: () {
                                controller.deliveryType.value = "instant";
                              },
                            ),
                      if (!isTakeAway) const DsGap(DsSpace.md),
                      _ChoiceRow(
                        title: "Schedule Time".tr,
                        subtitle: "${'Your preferred time'.tr} ${deliveryType == "schedule" ? Constant.timestampToDateTime(Timestamp.fromDate(controller.scheduleDateTime.value)) : ""}",
                        selected: deliveryType == "schedule",
                        onTap: () {
                          controller.deliveryType.value = "schedule";
                          final DateTime now = DateTime.now();
                          showSchedulePicker(
                            context: context,
                            title: 'Schedule Time'.tr,
                            // A time picked earlier in the session (now in the
                            // past) is folded back onto the lower bound instead
                            // of leaving the sheet empty.
                            initialDateTime: controller.scheduleDateTime.value,
                            minDateTime: now,
                            onPicked: (value) {
                              controller.scheduleDateTime.value = value;
                            },
                          );
                        },
                      ),
                      DsSectionHeader(title: "Offers & Benefits".tr, icon: Icons.redeem_outlined),
                      DsCard.tinted(
                        semanticLabel: "Apply Coupons".tr,
                        padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.lg),
                        onTap: () {
                          Get.to(const CouponListScreen());
                        },
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(Icons.confirmation_number_outlined, size: 20, color: c.brandStrong),
                            const DsGap(DsSpace.sm),
                            Expanded(child: Text("Apply Coupons".tr, style: t.titleSm)),
                            Icon(Icons.keyboard_arrow_right, color: c.iconDefault),
                          ],
                        ),
                      ),
                      DsSectionHeader(title: "Bill Details".tr, icon: Icons.receipt_long_outlined),
                      DsCard(
                        padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.lg),
                        child: Column(
                          children: [
                            amountRow(
                              title: "Item totals".tr,
                              amount: Constant.amountShow(amount: controller.subTotal.value.toString(), currency: currency),
                              isDark: isDark,
                              loading: billLoading,
                            ),
                            sectionDivider(isDark),
                            amountRow(
                              title: "Coupon Discount".tr,
                              amount: "- (${Constant.amountShow(amount: controller.couponAmount.value.toString(), currency: currency)})",
                              isDark: isDark,
                              loading: billLoading,
                              amountColor: c.dangerStrong,
                            ),
                            (multiStore ? controller.specialDiscountAmount.value > 0 : controller.vendorModel.value.specialDiscountEnable == true) && Constant.specialDiscountOffer == true
                                ? Padding(
                                    padding: const EdgeInsets.only(top: DsSpace.md),
                                    child: amountRow(
                                      title: "Special Discount".tr,
                                      amount: "- (${Constant.amountShow(amount: controller.specialDiscountAmount.value.toString(), currency: currency)})",
                                      isDark: isDark,
                                      loading: billLoading,
                                      amountColor: c.dangerStrong,
                                    ),
                                  )
                                : const SizedBox(),
                            const DsGap(DsSpace.md),
                            if (Constant.sectionConstantModel?.packagingChargeEnable == true)
                              amountRow(
                                title: "Packaging charge".tr,
                                amount: Constant.amountShow(amount: controller.packagingCharge.value.toString(), currency: currency),
                                isDark: isDark,
                                loading: billLoading,
                              ),
                            if (Constant.sectionConstantModel?.packagingChargeEnable == true) const DsGap(DsSpace.md),
                            isTakeAway
                                ? const SizedBox()
                                : amountRow(
                                    title: "Delivery Fee".tr,
                                    amount: freeDelivery ? 'Free Delivery'.tr : Constant.amountShow(amount: controller.deliveryCharges.value.toString(), currency: currency),
                                    isDark: isDark,
                                    loading: billLoading,
                                    amountColor: freeDelivery ? c.successStrong : null,
                                    // Doc 60: tap for each product's share.
                                    onTap: billLoading || deliveryBreakdown.isEmpty
                                        ? null
                                        : () => DsBottomSheet.show(
                                            title: "Delivery Fee".tr,
                                            subtitle: "Charged for each product, by quantity".tr,
                                            child: _DeliveryChargeBreakdown(lines: deliveryBreakdown, total: controller.deliveryCharges.value, currency: currency),
                                          ),
                                  ),
                            // Client point 115: each store delivers from its own address.
                            if (!isTakeAway && multiStore && !billLoading)
                              for (final StoreBill bill in storeBills)
                                Padding(
                                  key: Key('store_delivery_${bill.store.id}'),
                                  padding: const EdgeInsets.only(top: DsSpace.xs, left: DsSpace.md),
                                  child: Row(
                                    children: [
                                      Expanded(child: Text(bill.store.title ?? '', style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                      Text(
                                        bill.deliveryCharge <= 0 ? 'Free Delivery'.tr : Constant.amountShow(amount: bill.deliveryCharge.toString(), currency: currency),
                                        style: t.caption.tabular,
                                      ),
                                    ],
                                  ),
                                ),
                            if (!isTakeAway) const DsGap(DsSpace.md),
                            isTakeAway || selfDelivery
                                ? const SizedBox()
                                : amountRow(
                                    title: "Delivery Tips".tr,
                                    amount: Constant.amountShow(amount: controller.deliveryTips.toString(), currency: currency),
                                    isDark: isDark,
                                    loading: billLoading,
                                    leadingExtra: tips == 0
                                        ? null
                                        : DsButton.ghost(
                                            label: "Remove".tr,
                                            size: DsButtonSize.sm,
                                            onPressed: () {
                                              controller.deliveryTips.value = 0;
                                              controller.calculatePrice();
                                            },
                                          ),
                                  ),
                            isTakeAway || selfDelivery ? const SizedBox() : const DsGap(DsSpace.md),
                            if (controller.platformFee.value > 0)
                              amountRow(
                                title: "Platform fee".tr,
                                amount: Constant.amountShow(amount: controller.platformFee.value.toString(), currency: currency),
                                isDark: isDark,
                                loading: billLoading,
                              ),
                            if (controller.platformFee.value > 0) const DsGap(DsSpace.md),
                            sectionDivider(isDark),
                            DsPressable(
                              onTap: () {
                                showBillBifurcationDialog(context, isDark, controller);
                              },
                              child: amountRow(
                                title: "Tax amount".tr,
                                amount: Constant.amountShow(amount: controller.totalTaxAmount.value.toString(), currency: currency),
                                isDark: isDark,
                                loading: billLoading,
                                textColour: c.textSecondary,
                                underline: true,
                              ),
                            ),
                            OrderTotalRow(
                              label: "To Pay".tr,
                              value: Constant.amountShow(amount: controller.totalAmount.value.toString(), currency: currency),
                              valueWidget: billLoading ? const _AmountSkeleton(width: 96, height: 18) : null,
                            ),
                          ],
                        ),
                      ),
                      isTakeAway || selfDelivery
                          ? const SizedBox()
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                DsSectionHeader(title: "Thanks with a tip!".tr, icon: Icons.volunteer_activism_outlined),
                                DsCard(
                                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.lg),
                                  child: Column(
                                    children: [
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Expanded(child: Text("Around the clock, our delivery partners make it happen. Show gratitude with a tip..".tr, style: t.bodySecondary)),
                                          const DsGap(DsSpace.md),
                                          SvgPicture.asset("assets/images/ic_tips.svg"),
                                        ],
                                      ),
                                      const DsGap(DsSpace.xl),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: _TipChip(
                                              label: Constant.amountShow(amount: "20", currency: currency),
                                              selected: tips == 20,
                                              onTap: () {
                                                controller.deliveryTips.value = 20;
                                                controller.calculatePrice();
                                              },
                                            ),
                                          ),
                                          const DsGap(DsSpace.sm),
                                          Expanded(
                                            child: _TipChip(
                                              label: Constant.amountShow(amount: "30", currency: currency),
                                              selected: tips == 30,
                                              onTap: () {
                                                controller.deliveryTips.value = 30;
                                                controller.calculatePrice();
                                              },
                                            ),
                                          ),
                                          const DsGap(DsSpace.sm),
                                          Expanded(
                                            child: _TipChip(
                                              label: Constant.amountShow(amount: "40", currency: currency),
                                              selected: tips == 40,
                                              onTap: () {
                                                controller.deliveryTips.value = 40;
                                                controller.calculatePrice();
                                              },
                                            ),
                                          ),
                                          const DsGap(DsSpace.sm),
                                          Expanded(
                                            child: _TipChip(
                                              label: 'Other'.tr,
                                              selected: false,
                                              onTap: () {
                                                showDialog(
                                                  context: context,
                                                  builder: (BuildContext context) {
                                                    return tipsDialog(controller, isDark);
                                                  },
                                                );
                                              },
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                      DsSectionHeader(title: 'Remarks'.tr, icon: Icons.sticky_note_2_outlined),
                      DsTextField(controller: controller.reMarkController.value, hint: 'Write remarks for the store'.tr, maxLines: 4, bottomSpacing: 0),
                      // Spec F52: a prescription for the pharmacy, for example.
                      OrderAttachmentField(
                        mode: attachmentMode,
                        document: attachment,
                        previewPath: attachmentPreview,
                        uploading: attachmentUploading,
                        busy: placing,
                        onPick: controller.pickAttachment,
                        onRemove: controller.removeAttachment,
                      ),
                    ],
                  ),
                ),
          bottomBar: isEmpty
              ? null
              : DsStickyBar(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (cashbackApply)
                        Padding(
                          padding: const EdgeInsets.only(bottom: DsSpace.md),
                          child: DsCard.tinted(
                            tone: DsTone.success,
                            padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text("Cashback Offer".tr, style: t.labelSm.withColor(c.textPrimary)),
                                Text("${"Cashback Name :".tr} ${controller.bestCashback.value.title ?? ''}", style: t.caption.withColor(c.successStrong)),
                                Text(
                                  "${"You will get".tr} ${Constant.amountShow(amount: controller.bestCashback.value.cashbackValue?.toStringAsFixed(2), currency: currency)} ${"cashback after completing the order.".tr}",
                                  style: t.caption.withColor(c.successStrong),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: DsPressable(
                              onTap: () {
                                Get.to(const SelectPaymentScreen())?.then((v) {
                                  controller.getCashback();
                                });
                              },
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.start,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  paymentMethod == ''
                                      ? cardDecoration(controller, PaymentGateway.wallet, isDark, "")
                                      : paymentMethod == PaymentGateway.wallet.name
                                      ? cardDecoration(controller, PaymentGateway.wallet, isDark, "assets/images/ic_wallet.png")
                                      : paymentMethod == PaymentGateway.cod.name
                                      ? cardDecoration(controller, PaymentGateway.cod, isDark, "assets/images/ic_cash.png")
                                      : paymentMethod == PaymentGateway.stripe.name
                                      ? cardDecoration(controller, PaymentGateway.stripe, isDark, "assets/images/stripe.png")
                                      : paymentMethod == PaymentGateway.paypal.name
                                      ? cardDecoration(controller, PaymentGateway.paypal, isDark, "assets/images/paypal.png")
                                      : paymentMethod == PaymentGateway.payStack.name
                                      ? cardDecoration(controller, PaymentGateway.payStack, isDark, "assets/images/paystack.png")
                                      : paymentMethod == PaymentGateway.mercadoPago.name
                                      ? cardDecoration(controller, PaymentGateway.mercadoPago, isDark, "assets/images/mercado-pago.png")
                                      : paymentMethod == PaymentGateway.flutterWave.name
                                      ? cardDecoration(controller, PaymentGateway.flutterWave, isDark, "assets/images/flutterwave_logo.png")
                                      : paymentMethod == PaymentGateway.payFast.name
                                      ? cardDecoration(controller, PaymentGateway.payFast, isDark, "assets/images/payfast.png")
                                      : paymentMethod == PaymentGateway.midTrans.name
                                      ? cardDecoration(controller, PaymentGateway.midTrans, isDark, "assets/images/midtrans.png")
                                      : paymentMethod == PaymentGateway.orangeMoney.name
                                      ? cardDecoration(controller, PaymentGateway.orangeMoney, isDark, "assets/images/orange_money.png")
                                      : paymentMethod == PaymentGateway.xendit.name
                                      ? cardDecoration(controller, PaymentGateway.xendit, isDark, "assets/images/xendit.png")
                                      : HostedGateways.isHosted(paymentMethod)
                                      ? cardDecoration(controller, PaymentGateway.values.byName(paymentMethod), isDark, HostedGateways.of(paymentMethod)!.logo)
                                      : cardDecoration(controller, PaymentGateway.razorpay, isDark, "assets/images/razorpay.png"),
                                  const DsGap(DsSpace.sm),
                                  Flexible(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text("Pay Via".tr, style: t.caption),
                                            const DsGap(DsSpace.xs),
                                            Flexible(child: Text("(Change)".tr, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelSm.withColor(c.brandStrong))),
                                          ],
                                        ),
                                        paymentMethod == ''
                                            ? Padding(
                                                padding: const EdgeInsets.only(top: DsSpace.xs),
                                                child: DsShimmer(child: DsSkeleton.line(width: 60, height: 12)),
                                              )
                                            : Text(HostedGateways.of(paymentMethod)?.label ?? paymentMethod, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const DsGap(DsSpace.md),
                          // As wide as its words need ("Payer maintenant" is
                          // twice "Pay Now"), and the payment method gets the rest.
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: _PayNowButton(
                              ready: paymentMethod != '',
                              loading: controller.isOrderPlaced.value,
                              onPressed: () => controller.oneTap(() async {
                                // Spec F52: the document still uploading, or
                                // required and not attached.
                                final String? documentProblem = controller.attachmentProblem;
                                if (documentProblem != null) {
                                  ShowToastDialog.showToast(documentProblem.tr);
                                  return;
                                }
                                if (controller.deliveryType.value == "schedule") {
                                  bool isOpen = controller.isSelectedDateRestaurantOpen(selectedDateTime: controller.scheduleDateTime.value);
                                  if (isOpen == false) {
                                    ShowToastDialog.showToast(controller.isMultiStore
                                        ? MultiStoreTexts.scheduleClosed.tr
                                        : SectionWords.pick(
                                            "The restaurant will be closed at the selected scheduled time. Please choose a different date and time.",
                                            "The store will be closed at the selected scheduled time. Please choose a different date and time.",
                                          ));
                                    return;
                                  }
                                }
                                if ((controller.couponAmount.value >= 1) && (controller.couponAmount.value > controller.totalAmount.value)) {
                                  ShowToastDialog.showToast("The total price must be greater than or equal to the coupon discount value for the code to apply. Please review your cart total.".tr);
                                  return;
                                }
                                if ((controller.specialDiscountAmount.value >= 1) && (controller.specialDiscountAmount.value > controller.totalAmount.value)) {
                                  ShowToastDialog.showToast("The total price must be greater than or equal to the special discount value for the code to apply. Please review your cart total.".tr);
                                  return;
                                }
                                // Delivery / TakeAway allowed for every product, business-only
                                // and minimum-quantity rules - before any payment starts.
                                if (!await GatewayRequest.online()) return;
                                if (!await controller.validateCartBeforePayment()) {
                                  return;
                                }
                                await TransactionGuard.after(controller.getCashback);
                                final String method = controller.selectedPaymentMethod.value;
                                if (method != '' && method != PaymentGateway.cod.name && method != PaymentGateway.wallet.name && !await controller.prepareOrder()) {
                                  return;
                                }
                                if (!context.mounted) return;
                                if (controller.selectedPaymentMethod.value == PaymentGateway.stripe.name) {
                                  await controller.stripeMakePayment(amount: controller.totalAmount.value.toString());
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.paypal.name) {
                                  await controller.paypalPaymentSheet(controller.totalAmount.value.toString(), context);
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.payStack.name) {
                                  await controller.payStackPayment(controller.totalAmount.value.toString());
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.mercadoPago.name) {
                                  await controller.mercadoPagoMakePayment(context: context, amount: controller.totalAmount.value.toString());
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.flutterWave.name) {
                                  await controller.flutterWaveInitiatePayment(context: context, amount: controller.totalAmount.value.toString());
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.payFast.name) {
                                  await controller.payFastPayment(context: context, amount: controller.totalAmount.value.toString());
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.cod.name) {
                                  await controller.placeOrder();
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.wallet.name) {
                                  await controller.placeOrder();
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.midTrans.name) {
                                  await controller.midtransMakePayment(context: context, amount: controller.totalAmount.value.toString());
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.orangeMoney.name) {
                                  await controller.orangeMakePayment(context: context, amount: controller.totalAmount.value.toString());
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.xendit.name) {
                                  await controller.xenditPayment(context, controller.totalAmount.value.toString());
                                } else if (controller.selectedPaymentMethod.value == PaymentGateway.razorpay.name) {
                                  await controller.razorpayMakePayment(amount: controller.totalAmount.value.toString());
                                } else if (HostedGateways.isHosted(controller.selectedPaymentMethod.value)) {
                                  await controller.hostedGatewayPayment(amount: controller.totalAmount.value.toString());
                                } else {
                                  ShowToastDialog.showToast("Please select payment method".tr);
                                }
                              }),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }

  void showBillBifurcationDialog(BuildContext context, bool isDark, CartController controller) {
    showDialog(
      context: context,
      builder: (context) {
        final c = DsColors.of(context);
        final t = DsTextTheme(c);
        return Dialog(
          backgroundColor: c.surfaceRaised,
          insetPadding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
          shape: const RoundedRectangleBorder(borderRadius: DsRadius.brLg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: DsLayout.contentMax),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(DsSpace.xl, DsSpace.xl, DsSpace.xl, DsSpace.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(header: true, child: Text("Tax Details".tr, style: t.title)),
                  const DsGap(DsSpace.sm),
                  sectionDivider(isDark),
                  Constant.taxScope == 'product'
                      ? amountRow(
                          title: "Tax on item total".tr,
                          amount: Constant.amountShow(amount: controller.productTaxAmount.value.toString(), currency: controller.storeCurrency),
                          isDark: isDark,
                        )
                      : amountRow(
                          title: "Tax on Order Total".tr,
                          amount: Constant.amountShow(amount: controller.orderTaxAmount.value.toString(), currency: controller.storeCurrency),
                          isDark: isDark,
                        ),
                  // Client point 115: each store's delivery is taxed on its own.
                  if (controller.storeBills.length > 1 && controller.selectedFoodType.value != 'TakeAway' && Constant.driverDeliveryTaxList!.isNotEmpty == true) ...[
                    sectionDivider(isDark),
                    amountRow(
                      title: "Tax on Delivery Fee".tr,
                      amount: Constant.amountShow(amount: controller.driverDeliveryTaxAmount.value.toString(), currency: controller.storeCurrency),
                      isDark: isDark,
                    ),
                  ],
                  if (controller.storeBills.length < 2 && controller.selectedFoodType.value != 'TakeAway' && controller.vendorModel.value.isSelfDelivery != true && Constant.driverDeliveryTaxList!.isNotEmpty == true)
                    sectionDivider(isDark),
                  if (controller.storeBills.length < 2 && controller.selectedFoodType.value != 'TakeAway' && controller.vendorModel.value.isSelfDelivery != true)
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      itemCount: Constant.driverDeliveryTaxList!.length,
                      itemBuilder: (context, index) {
                        return amountRow(
                          title: "${Constant.driverDeliveryTaxList?[index].title} ${'Tax on Delivery Fee'.tr}",
                          amount: Constant.amountShow(
                            amount: Constant.calculateTax(taxModel: Constant.driverDeliveryTaxList![index], amount: (controller.deliveryCharges.value).toString()).toString(),
                            currency: controller.storeCurrency,
                          ),
                          isDark: isDark,
                        );
                      },
                    ),
                  if (Constant.packagingTaxList?.isNotEmpty == true) sectionDivider(isDark),
                  ListView.builder(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: Constant.packagingTaxList!.length,
                    itemBuilder: (context, index) {
                      return amountRow(
                        title: "${Constant.packagingTaxList![index].title} ${'Tax on Packaging Fee'.tr}",
                        amount: controller.packagingCharge.value == 0.0
                            ? Constant.amountShow(amount: '0', currency: controller.storeCurrency)
                            : Constant.amountShow(
                                amount: controller.storeBills.length > 1
                                    // Each store's packaging taxed on its own.
                                    ? controller.storeBills.fold(0.0, (sum, b) => sum + (b.packagingCharge > 0 ? Constant.calculateTax(taxModel: Constant.packagingTaxList![index], amount: b.packagingCharge.toString()) : 0.0)).toString()
                                    : Constant.calculateTax(taxModel: Constant.packagingTaxList![index], amount: controller.packagingCharge.value.toString()).toString(),
                                currency: controller.storeCurrency,
                              ),
                        isDark: isDark,
                      );
                    },
                  ),
                  if (controller.platformFee.value > 0 && Constant.platformTaxList?.isNotEmpty == true) sectionDivider(isDark),
                  if (controller.platformFee.value > 0 && Constant.platformTaxList?.isNotEmpty == true)
                    ListView.builder(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: Constant.platformTaxList!.length,
                      itemBuilder: (context, index) {
                        return amountRow(
                          title: "${Constant.platformTaxList![index].title} ${'Tax on Platform Fee'.tr}",
                          amount: controller.platformFee.value == 0.0
                              ? Constant.amountShow(amount: '0', currency: controller.storeCurrency)
                              : Constant.amountShow(
                                  amount: Constant.calculateTax(taxModel: Constant.platformTaxList![index], amount: controller.platformFee.value.toString()).toString(),
                                  currency: controller.storeCurrency,
                                ),
                          isDark: isDark,
                        );
                      },
                    ),
                  if (controller.platformFee.value > 0 && Constant.platformTaxList?.isNotEmpty == true) sectionDivider(isDark),
                  amountRow(
                    title: "Total Tax Amount".tr,
                    amount: Constant.amountShow(amount: controller.totalTaxAmount.value.toString(), currency: controller.storeCurrency),
                    amountColor: c.brandStrong,
                    isDark: isDark,
                  ),
                  const DsGap(DsSpace.lg),
                  Align(
                    alignment: Alignment.centerRight,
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

  /// One "label … amount" line of the bill summary.
  /// [loading]: the amount is not known yet - shimmer in its place.
  Widget amountRow({
    required String title,
    required String amount,
    required bool isDark,
    Color? textColour,
    Color? amountColor,
    bool? underline,
    Widget? trailing,
    Widget? leadingExtra,
    VoidCallback? onTap,
    bool loading = false,
  }) {
    return _AmountRow(
      title: title,
      amount: amount,
      textColour: textColour,
      amountColor: amountColor,
      underline: underline ?? (onTap != null),
      trailing: loading ? const _AmountSkeleton() : trailing,
      leadingExtra: loading ? null : leadingExtra,
      onTap: onTap,
    );
  }

  /// Compact gateway logo tile shown next to "Pay Via".
  Widget cardDecoration(CartController controller, PaymentGateway value, isDark, String image) {
    return _GatewayTile(image: image, name: value.name);
  }

  Widget sectionDivider(bool isDark) {
    return const DsDivider(spacing: DsSpace.md);
  }

  Widget tipsDialog(CartController controller, isDark) {
    return _TipsDialog(controller: controller);
  }
}

/// The cart bill line — the shared [OrderMoneyRow], so the checkout bill and
/// the order receipt read exactly the same.
class _AmountRow extends StatelessWidget {
  final String title;
  final String amount;
  final Color? textColour;
  final Color? amountColor;
  final bool? underline;
  final Widget? trailing;
  final Widget? leadingExtra;
  final VoidCallback? onTap;
  const _AmountRow({required this.title, required this.amount, this.textColour, this.amountColor, this.underline, this.trailing, this.leadingExtra, this.onTap});

  @override
  Widget build(BuildContext context) {
    return OrderMoneyRow(
      label: title.tr,
      value: amount,
      valueColor: amountColor,
      underline: underline == true,
      labelExtra: leadingExtra,
      valueWidget: trailing,
      onTap: onTap,
      padding: EdgeInsets.zero,
    );
  }
}

/// A shimmering placeholder where an amount will be.
class _AmountSkeleton extends StatelessWidget {
  final double width;
  final double height;
  const _AmountSkeleton({this.width = 64, this.height = 14});

  @override
  Widget build(BuildContext context) => DsShimmer(child: DsSkeleton.line(width: width, height: height));
}

/// Doc 60: the Delivery Fee split by cart line — each product's charge for
/// one piece (its tier's minimum, the per-km rule beyond the tiers, or the
/// store's charge), times its quantity, and the total the cart charges.
class _DeliveryChargeBreakdown extends StatelessWidget {
  final List<({CartProductModel item, ProductDeliveryLine charge})> lines;
  final double total;
  final CurrencyModel? currency;
  const _DeliveryChargeBreakdown({required this.lines, required this.total, required this.currency});

  String _money(double v) => Constant.amountShow(amount: v.toString(), currency: currency);

  static String _km(double v) => v.toStringAsFixed(v.truncateToDouble() == v ? 0 : 2);

  String _rule(ProductDeliveryLine l) {
    final ProductDeliveryTier? tier = l.tier;
    switch (l.rule) {
      case ProductDeliveryRule.minimum:
        return "Minimum delivery charge (up to @km km)".trParams({'km': _km(tier!.withinKm)});
      case ProductDeliveryRule.perKm:
        return "@min + @extra km × @rate per km".trParams({'min': _money(tier!.minCharge), 'extra': _km(l.extraKm), 'rate': _money(tier.perKm)});
      case ProductDeliveryRule.store:
        return "Store delivery charge".tr;
      case ProductDeliveryRule.none:
        return "No delivery charge".tr;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (lines.isNotEmpty) Text("Distance: @km km".trParams({'km': _km(lines.first.charge.distanceKm)}), style: t.caption),
        for (final line in lines) ...[
          const DsDivider(spacing: DsSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(line.item.name ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.label),
                    if (line.item.variantInfo?.variantOptions?.isNotEmpty == true)
                      Text(
                        line.item.variantInfo!.variantOptions!.entries.map((e) => '${e.key}: ${e.value}').join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.caption,
                      ),
                    const DsGap(DsSpace.xxs),
                    Text(_rule(line.charge), style: t.bodySm),
                    Text('${line.charge.quantity} × ${_money(line.charge.unitCharge)}', style: t.bodySm.tabular),
                  ],
                ),
              ),
              const DsGap(DsSpace.md),
              Text(_money(line.charge.total), style: t.bodyStrong.tabular),
            ],
          ),
        ],
        const DsDivider(spacing: DsSpace.md),
        Row(
          children: [
            Expanded(child: Text("Total Delivery Fee".tr, style: t.titleSm)),
            Text(total <= 0 ? 'Free Delivery'.tr : _money(total), style: t.titleSm.tabular.withColor(total <= 0 ? c.successStrong : c.textPrimary)),
          ],
        ),
      ],
    );
  }
}

/// Stock available to a cart line: the SELECTED variant's when the line holds
/// one, otherwise the product's. `-1` is unlimited, as everywhere else.
/// Used to cap a typed quantity the same way the + button caps a tap.
int _lineStock(ProductModel? productModel, CartProductModel cartProductModel) {
  if (productModel == null) return -1;
  final String? sku = cartProductModel.variantInfo?.variantSku;
  if (productModel.itemAttribute != null && sku != null) {
    final matches = productModel.itemAttribute!.variants!.where((element) => element.variantSku == sku);
    if (matches.isNotEmpty) return int.tryParse(matches.first.variantQuantity.toString()) ?? -1;
  }
  return productModel.quantity ?? -1;
}

/// Small neutral pill used for variants and add-ons.
class _MetaPill extends StatelessWidget {
  final String label;
  const _MetaPill({required this.label});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
      decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: DsRadius.brSm),
      child: Text(label, style: t.bodySm),
    );
  }
}

/// Selectable row for the delivery timing options.
class _ChoiceRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  const _ChoiceRow({required this.title, required this.subtitle, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Semantics(
      selected: selected,
      button: true,
      child: DsCard.outlined(
        onTap: onTap,
        borderColor: selected ? c.brand : null,
        padding: const EdgeInsets.all(DsSpace.lg),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.titleSm),
                  const DsGap(DsSpace.xxs),
                  Text(subtitle, style: t.caption),
                ],
              ),
            ),
            const DsGap(DsSpace.sm),
            AnimatedContainer(
              duration: DsMotion.of(context, DsMotion.fast),
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: selected ? c.brand : c.borderStrong, width: 2),
              ),
              alignment: Alignment.center,
              child: AnimatedScale(
                duration: DsMotion.of(context, DsMotion.fast),
                scale: selected ? 1 : 0,
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: c.brand),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TipChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _TipChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Semantics(
      selected: selected,
      button: true,
      child: DsPressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: DsMotion.of(context, DsMotion.fast),
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: DsSpace.sm),
          decoration: BoxDecoration(
            color: selected ? c.brandSoft : Colors.transparent,
            borderRadius: DsRadius.brMd,
            border: Border.all(color: selected ? c.brand : c.border),
          ),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.label.tabular.withColor(selected ? c.brandStrong : c.textPrimary)),
        ),
      ),
    );
  }
}

class _GatewayTile extends StatelessWidget {
  final String image;
  final String name;
  const _GatewayTile({required this.image, required this.name});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: DsRadius.brSm,
        border: Border.all(color: c.border),
      ),
      child: Padding(
        padding: EdgeInsets.all(name == "payFast" ? 0 : DsSpace.sm),
        child: image == '' ? DsShimmer(child: DsSkeleton.box(width: 28, height: 28, radius: DsRadius.xs)) : Image.asset(image),
      ),
    );
  }
}

class _TipsDialog extends StatelessWidget {
  final CartController controller;
  const _TipsDialog({required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Dialog(
      shape: const RoundedRectangleBorder(borderRadius: DsRadius.brXl),
      insetPadding: const EdgeInsets.all(DsSpace.lg),
      clipBehavior: Clip.antiAliasWithSaveLayer,
      backgroundColor: c.surfaceRaised,
      child: Padding(
        padding: const EdgeInsets.all(DsSpace.xxl),
        child: SizedBox(
          width: 500,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              DsTextField(
                label: 'Tips Amount'.tr,
                controller: controller.tipsController.value,
                keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
                textInputAction: TextInputAction.done,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9]'))],
                prefix: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
                  child: Text((controller.storeCurrency ?? Constant.currencyModel!).symbol.tr, style: t.titleSm),
                ),
                hint: 'Enter Tips Amount'.tr,
                bottomSpacing: DsSpace.md,
              ),
              Row(
                children: [
                  Expanded(
                    child: DsButton.secondary(
                      label: "Cancel".tr,
                      expand: true,
                      onPressed: () async {
                        Get.back();
                      },
                    ),
                  ),
                  const DsGap(DsSpace.lg),
                  Expanded(
                    child: DsButton.primary(
                      label: "Add".tr,
                      expand: true,
                      onPressed: () async {
                        if (controller.tipsController.value.text.isEmpty) {
                          ShowToastDialog.showToast("Please enter tips Amount".tr);
                        } else {
                          controller.deliveryTips.value = double.parse(controller.tipsController.value.text);
                          controller.calculatePrice();
                          Get.back();
                        }
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pay Now: a filled primary once a payment method is chosen, muted before —
/// but always tappable, so the "select payment method" toast still fires.
class _PayNowButton extends StatelessWidget {
  final bool ready;
  final bool loading;
  final Future<void> Function() onPressed;
  const _PayNowButton({required this.ready, required this.loading, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return ready
        ? DsButton.primary(label: "Pay Now".tr, size: DsButtonSize.lg, loading: loading, onPressed: onPressed)
        : DsButton.secondary(label: "Pay Now".tr, size: DsButtonSize.lg, loading: loading, onPressed: onPressed);
  }
}
