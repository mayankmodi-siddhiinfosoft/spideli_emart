import 'package:customer/models/currency_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/utils/referral_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/refer_friend_controller.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';

import '../../../themes/show_toast_dialog.dart';

/// Archetype **G — referral**: a full-bleed promo canvas with the reward as
/// the hero metric, the code on a glass card with copy, and share below.
class ReferFriendScreen extends StatelessWidget {
  /// The service the page was opened from, whose reward it shows. Null from
  /// Spideli Finance, which opens no service, and from the home menu bar's
  /// Profile before a service is opened: the page then shows the rewards of
  /// every service (ReferralReward, client point 72).
  final SectionModel? section;

  const ReferFriendScreen({super.key, this.section});

  /// [amount] in the customer's currency (RegionService.customerCurrency,
  /// else the global one); the number alone while no currency is known,
  /// instead of throwing.
  static String amountText(num amount) {
    final CurrencyModel? currency = RegionService.customerCurrency;
    if (currency == null) return amount == amount.roundToDouble() ? amount.toStringAsFixed(0) : amount.toStringAsFixed(2);
    return Constant.amountShow(amount: amount.toString(), currency: currency);
  }

  @override
  Widget build(BuildContext context) {
    return GetX<ReferFriendController>(
      init: ReferFriendController(section: section),
      // Its own controller each time, with the service it was opened from.
      global: false,
      builder: (controller) {
        final loading = controller.isLoading.value;
        final String referralCode = controller.code;
        final bool hasCode = referralCode.isNotEmpty;
        final ReferralReward reward = controller.reward.value;
        final String amount = amountText(reward.amount);
        return Scaffold(
          body: DsAsync(
            isLoading: loading,
            skeleton: const Center(child: DsBrandLoader()),
            builder: (_) => Container(
              width: double.infinity,
              height: double.infinity,
              decoration: const BoxDecoration(image: DecorationImage(image: AssetImage("assets/images/refer_friend.png"), fit: BoxFit.fill)),
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
                      child: DsBackButton(
                        color: Colors.white,
                        onPressed: () {
                          Get.back();
                        },
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, DsSpace.xxxl),
                        child: DsResponsive(
                          maxWidth: 520,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: DsFadeSlideIn.stagger([
                              Center(child: SvgPicture.asset("assets/images/referal_top.svg")),
                              const DsGap(DsSpace.md),
                              Text(
                                "Refer your friend and earn".tr,
                                textAlign: TextAlign.center,
                                style: DsTypography.title.copyWith(color: Colors.white.withValues(alpha: 0.92)),
                              ),
                              const DsGap(DsSpace.xs),
                              Text(
                                reward.upTo ? "${'Up to'.tr} $amount ${'Each🎉'.tr}" : "$amount ${'Each🎉'.tr}",
                                textAlign: TextAlign.center,
                                style: DsTypography.metricLg.copyWith(color: Colors.white),
                              ),
                              const DsGap(DsSpace.xxxl),
                              Text(
                                "Invite Friends & Businesses".tr,
                                textAlign: TextAlign.center,
                                style: DsTypography.titleSm.copyWith(color: Colors.white),
                              ),
                              const DsGap(DsSpace.sm),
                              Text(
                                reward.upTo
                                    ? "Invite your friends to sign up with Spideli using your code, and you’ll earn up to @amount after their first successful order! 💸🍔".trParams({'amount': amount})
                                    : "Invite your friends to sign up with Spideli using your code, and you’ll earn @amount after their first successful order! 💸🍔".trParams({'amount': amount}),
                                textAlign: TextAlign.center,
                                style: DsTypography.body.copyWith(color: Colors.white.withValues(alpha: 0.88), fontSize: 15),
                              ),
                              const DsGap(DsSpace.huge),

                              /// Referral code
                              Center(
                                child: Container(
                                  constraints: const BoxConstraints(minHeight: 56),
                                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.xxl, vertical: DsSpace.sm),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.14),
                                    borderRadius: DsRadius.brPill,
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // "-" when the code could not be read or made: nothing to copy or share.
                                      Text(hasCode ? referralCode : '-', style: DsTypography.title.copyWith(color: Colors.white, letterSpacing: 2).tabular),
                                      const DsGap(DsSpace.md),
                                      DsIconButton(
                                        icon: Icons.copy_rounded,
                                        // What the button does; "Copied" is the toast after it.
                                        semanticLabel: "Copy".tr,
                                        color: Colors.white,
                                        size: 36,
                                        onPressed: hasCode
                                            ? () {
                                                Clipboard.setData(ClipboardData(text: referralCode));
                                                ShowToastDialog.showToast("Copied".tr);
                                              }
                                            : null,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const _WhiteDivider(),
                              Center(
                                child: DsButton.primary(
                                  label: "Share Code".tr,
                                  icon: Icons.ios_share_rounded,
                                  size: DsButtonSize.lg,
                                  onPressed: hasCode
                                      ? () async {
                                          await Share.share(
                                            reward.upTo
                                                ? "Hey there, thanks for choosing Spideli. Hope you love our product. If you do, share it with your friends using code @code and get up to @amount when the order is completed.".trParams({'code': referralCode, 'amount': amount})
                                                : "Hey there, thanks for choosing Spideli. Hope you love our product. If you do, share it with your friends using code @code and get @amount when the order is completed.".trParams({'code': referralCode, 'amount': amount}),
                                          );
                                        }
                                      : null,
                                ),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// "or" divider drawn in white, for use over the promo artwork.
class _WhiteDivider extends StatelessWidget {
  const _WhiteDivider();

  @override
  Widget build(BuildContext context) {
    final line = Expanded(child: Container(height: 1, color: Colors.white.withValues(alpha: 0.4)));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.huge, vertical: DsSpace.xxl),
      child: Row(
        children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.xl),
            child: Text("or".tr, textAlign: TextAlign.center, style: DsTypography.labelSm.copyWith(color: Colors.white.withValues(alpha: 0.85))),
          ),
          line,
        ],
      ),
    );
  }
}
