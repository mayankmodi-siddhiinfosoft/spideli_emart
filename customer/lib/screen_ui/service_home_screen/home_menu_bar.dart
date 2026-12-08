import 'package:customer/constant/constant.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/finance/coach_screens.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/screen_ui/help_support_screen/help_support_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/profile_screen/profile_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import 'package:customer/screen_ui/notification_center/notification_center_screen.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/live_unread_badge.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The home screen's menu bar (client points 86, 94): AI Assistant, Wallet,
/// Help, Profile and Notifications, fixed to the bottom of the
/// screen (the Scaffold's `bottomNavigationBar`) like the services' own bars.
/// Neutral like the rest of the home, which also shows after leaving a
/// service, while the brand colour is still that service's.
class HomeMenuBar extends StatelessWidget {
  const HomeMenuBar({super.key});

  @override
  Widget build(BuildContext context) {
    final bool signedIn = Constant.userModel != null;
    final c = context.dsColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.divider)),
        boxShadow: [BoxShadow(color: c.shadow.withValues(alpha: c.isDark ? 0.3 : 0.05), blurRadius: 16, offset: const Offset(0, -4))],
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: DsLayout.contentMax),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: DsSpace.sm, horizontal: DsSpace.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HomeMenuItem(
                    icon: Icons.auto_awesome_outlined,
                    label: "AI Assistant".tr,
                    // Finance's assistant: the 12-hour check first (spec F50).
                    onTap: () async {
                      if (await FinanceEntrance.check()) Get.to(() => const AiAssistantScreen());
                    },
                  ),
                  HomeMenuItem(icon: Icons.account_balance_wallet_outlined, label: "Wallet".tr, onTap: () => Get.to(() => const WalletScreen(showBack: true))),
                  HomeMenuItem(icon: Icons.support_agent_rounded, label: "Help".tr, onTap: () => Get.to(() => HelpSupportScreen(isNavigateViaNotification: false))),
                  HomeMenuItem(
                    icon: Icons.person_outline_rounded,
                    label: "Profile".tr,
                    // The profile tab of the services, here with a way back.
                    onTap: () => Get.to(() => Scaffold(appBar: DsAppBar(title: "Profile".tr), body: const ProfileScreen())),
                  ),
                  HomeMenuItem(
                    icon: Icons.notifications_none_rounded,
                    label: "Notifications".tr,
                    badge: signedIn ? LiveUnreadBadge.notifications() : null,
                    // A signed-in customer's own; signed out, there are none to show.
                    onTap: () => signedIn ? Get.to(() => const NotificationCenterScreen()) : Get.offAll(const LoginScreen()),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One entry of [HomeMenuBar]: a round icon and its label (two lines at
/// most), sharing the bar's width with the others.
class HomeMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Widget? badge;

  const HomeMenuItem({super.key, required this.icon, required this.label, required this.onTap, this.badge});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: DsPressable(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.xxs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    DsIconWell(icon: icon, tone: DsTone.neutral, size: 44, circle: true),
                    if (badge != null) PositionedDirectional(top: -4, end: -6, child: badge!),
                  ],
                ),
                const DsGap(DsSpace.xs),
                // A one-word label ("Notifications") shrinks to its line
                // rather than breaking mid-word; longer ones wrap onto two.
                label.trim().contains(' ')
                    ? Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.labelSm)
                    : FittedBox(fit: BoxFit.scaleDown, child: Text(label, textAlign: TextAlign.center, maxLines: 1, style: t.labelSm)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
