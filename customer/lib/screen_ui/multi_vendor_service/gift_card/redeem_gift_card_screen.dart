import 'package:customer/controllers/redeem_gift_card_controller.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';

/// Focused redeem form: a gradient voucher hero on top, then the code and
/// pin fields, with the action pinned to the bottom.
class RedeemGiftCardScreen extends StatelessWidget {
  const RedeemGiftCardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return GetX(
      init: RedeemGiftCardController(),
      builder: (controller) {
        final t = context.dsText;
        return DsScaffold(
          maxContentWidth: DsLayout.contentMax,
          appBar: const DsAppBar(),
          bottomBar: DsStickyBar(
            child: DsButton.primary(
              label: "Redeem".tr,
              icon: Icons.redeem_rounded,
              size: DsButtonSize.lg,
              expand: true,
              loading: controller.isRedeeming.value,
              onPressed: controller.redeem,
            ),
          ),
          body: InkWell(
            onTap: () {
              FocusScope.of(context).unfocus();
            },
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, 0, DsSpace.lg, DsSpace.xxxl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: DsFadeSlideIn.stagger([
                  DsCard.gradient(
                    child: Row(
                      children: [
                        const Icon(Icons.redeem_rounded, color: Colors.white, size: 34),
                        const DsGap(DsSpace.lg),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text("Redeem Gift Card".tr, style: t.headline.withColor(Colors.white)),
                              const DsGap(DsSpace.xs),
                              Text(
                                "Enter your gift card code to enjoy discounts and special offers on your orders.".tr,
                                style: t.bodySm.withColor(Colors.white.withValues(alpha: 0.88)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const DsGap(DsSpace.xxl),
                  DsFormSection(
                    plain: true,
                    children: [
                      DsTextField(
                        label: 'Gift Code'.tr,
                        controller: controller.giftCodeController.value,
                        hint: 'Enter gift code'.tr,
                        keyboardType: TextInputType.number,
                        prefix: Padding(padding: const EdgeInsets.all(DsSpace.md), child: SvgPicture.asset("assets/icons/ic_gift_code.svg", width: 20, height: 20)),
                      ),
                      DsTextField(
                        label: 'Gift Pin'.tr,
                        controller: controller.giftPinController.value,
                        hint: 'Enter gift pin'.tr,
                        keyboardType: TextInputType.number,
                        bottomSpacing: 0,
                        prefix: Padding(padding: const EdgeInsets.all(DsSpace.md), child: SvgPicture.asset("assets/icons/ic_gift_pin.svg", width: 20, height: 20)),
                      ),
                    ],
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}
