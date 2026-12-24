import 'package:driver/app/widgets/dashboard_back.dart';
import 'package:driver/app/change_language/change_language_screen.dart';
import 'package:driver/app/change_password_screen/change_password_screen.dart';
import 'package:driver/app/edit_profile_screen/edit_profile_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_agencies_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_home_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_leases_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_projects_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_properties_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_region_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_repairs_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_requests_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_statements_screen.dart';
import 'package:driver/app/terms_and_condition/terms_and_condition_screen.dart';
import 'package:driver/app/verification_screen/verification_screen.dart';
import 'package:driver/app/widgets/delete_account_flow.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/controllers/real_estate_owner_controller.dart';
import 'package:driver/themes/custom_dialog_box.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/themes/theme_controller.dart';
import 'package:driver/utils/account_status.dart';
import 'package:driver/utils/driver_verified_badge.dart';
import 'package:driver/widget/app_link_actions.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 5): the owner
/// mode, for an owner account whose only service is Real Estate. A drawer
/// shell like the company owner's: home, properties, requests received,
/// documents, region and address; the management pages (RE4 agencies, RE5
/// leases and rents, RE5b repairs and reports, RE6 projects, RE9 monthly
/// statements); then the app's preferences and legal pages.
/// Delivery-company owners keep their own dashboard (an owner with both
/// reaches these pages from it).
///
/// Archetype K - drawer shell.
class RealEstateOwnerDashboardScreen extends StatelessWidget {
  const RealEstateOwnerDashboardScreen({super.key});

  static String _title(int index) => switch (index) {
        ReOwnerPage.properties => "My properties".tr,
        ReOwnerPage.requests => "Requests received".tr,
        ReOwnerPage.documents => "Document Verification".tr,
        ReOwnerPage.regionAndAddress => "Region and address".tr,
        ReOwnerPage.agencies => "Agency management".tr,
        ReOwnerPage.leases => "Leases and rents".tr,
        ReOwnerPage.repairs => "Repairs and reports".tr,
        ReOwnerPage.projects => "My projects".tr,
        ReOwnerPage.statements => "Monthly statements".tr,
        ReOwnerPage.language => "Change Language".tr,
        ReOwnerPage.terms => "Terms and Conditions".tr,
        ReOwnerPage.privacy => "Privacy Policy".tr,
        ReOwnerPage.changePassword => "Change Password".tr,
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final themeController = Get.find<ThemeController>();
    return Obx(() {
      themeController.isDark.value;
      final c = context.dsColors;
      final t = context.dsText;
      return GetX(
        init: RealEstateOwnerController(),
        builder: (controller) {
          final int page = controller.drawerIndex.value;
          return Scaffold(
            backgroundColor: c.background,
            drawerEnableOpenDragGesture: false,
            appBar: DsAppBar(
              showBack: false,
              titleWidget: page == ReOwnerPage.home
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Welcome Back 👋'.tr, style: t.caption),
                        AccountName(
                          mark: DriverVerifiedBadge.mark(controller.userModel.value),
                          child: Text(Constant.userModel?.fullName() ?? '', style: t.titleSm, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    )
                  : Text(_title(page), style: t.titleSm, maxLines: 1, overflow: TextOverflow.ellipsis),
              actions: [
                DsIconButton(
                  icon: Icons.person_outline_rounded,
                  semanticLabel: 'Profile'.tr,
                  variant: DsIconButtonVariant.tonal,
                  onPressed: () => Get.to(const EditProfileScreen()),
                ),
                const DsGap(DsSpace.sm),
              ],
              leading: Builder(builder: (context) {
                return Padding(
                  padding: const EdgeInsets.all(DsSpace.sm),
                  child: DsIconButton(
                    key: const Key('re_owner_menu'),
                    icon: Icons.menu_rounded,
                    semanticLabel: 'Menu'.tr,
                    variant: DsIconButtonVariant.tonal,
                    onPressed: () => Scaffold.of(context).openDrawer(),
                  ),
                );
              }),
            ),
            drawer: const _ReOwnerDrawer(),
            // Back on another page returns to the home first. On the home page
            // Back used to be left to Android, which closed the app, also with
            // the menu open (API 37, predictive Back).
            body: DashboardBack(
              atHome: page == ReOwnerPage.home,
              toHome: () => controller.drawerIndex.value = ReOwnerPage.home,
              child: switch (page) {
                ReOwnerPage.properties => const ReOwnerPropertiesScreen(),
                ReOwnerPage.requests => const ReOwnerRequestsScreen(),
                ReOwnerPage.documents => const VerificationScreen(),
                ReOwnerPage.regionAndAddress => const ReOwnerRegionScreen(),
                ReOwnerPage.agencies => const ReOwnerAgenciesScreen(),
                ReOwnerPage.leases => const ReOwnerLeasesScreen(),
                ReOwnerPage.repairs => const ReOwnerRepairsScreen(),
                ReOwnerPage.projects => const ReOwnerProjectsScreen(),
                ReOwnerPage.statements => const ReOwnerStatementsScreen(),
                ReOwnerPage.language => const ChangeLanguageScreen(),
                ReOwnerPage.terms => const TermsAndConditionScreen(type: "temsandcondition"),
                ReOwnerPage.privacy => const TermsAndConditionScreen(type: "privacy"),
                ReOwnerPage.changePassword => ChangePasswordScreen(),
                _ => ReOwnerHomeScreen(onOpen: (int index) => controller.drawerIndex.value = index),
              },
            ),
          );
        },
      );
    });
  }
}

class _ReOwnerDrawer extends StatelessWidget {
  const _ReOwnerDrawer();

  @override
  Widget build(BuildContext context) {
    final themeController = Get.find<ThemeController>();
    return Obx(() {
      themeController.isDark.value;
      final c = context.dsColors;
      final t = context.dsText;
      return GetX(
        init: RealEstateOwnerController(),
        builder: (controller) {
          DsListTile page(int index, IconData icon, String title, {DsTone tone = DsTone.brand, Key? key}) => DsListTile(
                key: key,
                leadingIcon: icon,
                leadingTone: tone,
                title: title,
                showChevron: true,
                onTap: () {
                  Get.back();
                  controller.drawerIndex.value = index;
                },
              );
          return Drawer(
            backgroundColor: c.background,
            child: Padding(
              padding: EdgeInsets.only(top: MediaQuery.of(context).viewPadding.top + DsSpace.xl, left: DsSpace.lg, right: DsSpace.lg),
              child: ListView(
                padding: EdgeInsets.zero,
                children: <Widget>[
                  DsCard(
                    padding: const EdgeInsets.all(DsSpace.md),
                    child: Row(
                      children: [
                        DsAvatar(imageUrl: Constant.userModel?.profilePictureURL ?? '', name: Constant.userModel?.fullName(), size: 55, ring: true),
                        const DsGap(DsSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text.rich(
                                TextSpan(children: [
                                  TextSpan(text: Constant.userModel?.fullName() ?? ''),
                                  AccountBadge.span(DriverVerifiedBadge.mark(controller.userModel.value), size: 18),
                                ]),
                                style: t.title,
                              ),
                              Text(Constant.userModel?.email ?? '', style: t.bodySm, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const DsGap(DsSpace.sm),
                  Align(alignment: AlignmentDirectional.centerStart, child: DsBadge(label: 'Property owner'.tr, tone: DsTone.brand, icon: Icons.home_work_outlined, small: true)),
                  const DsGap(DsSpace.lg),
                  DsTileGroup(
                    title: 'Real Estate'.tr,
                    children: [
                      page(ReOwnerPage.home, Icons.home_outlined, 'Home'.tr),
                      page(ReOwnerPage.properties, Icons.home_work_outlined, 'My properties'.tr, key: const Key('re_owner_drawer_properties')),
                      page(ReOwnerPage.requests, Icons.assignment_outlined, 'Requests received'.tr, key: const Key('re_owner_drawer_requests')),
                      page(ReOwnerPage.documents, Icons.verified_user_outlined, 'Document Verification'.tr, tone: DsTone.warning),
                      page(ReOwnerPage.regionAndAddress, Icons.place_outlined, 'Region and address'.tr, key: const Key('re_owner_drawer_region')),
                    ],
                  ),
                  DsTileGroup(
                    title: 'Management'.tr,
                    children: [
                      page(ReOwnerPage.agencies, Icons.apartment_rounded, 'Agency management'.tr, key: const Key('re_owner_drawer_agencies')),
                      page(ReOwnerPage.leases, Icons.key_outlined, 'Leases and rents'.tr, key: const Key('re_owner_drawer_leases')),
                      page(ReOwnerPage.repairs, Icons.handyman_outlined, 'Repairs and reports'.tr, key: const Key('re_owner_drawer_repairs')),
                      page(ReOwnerPage.projects, Icons.construction_rounded, 'My projects'.tr, key: const Key('re_owner_drawer_projects')),
                      page(ReOwnerPage.statements, Icons.receipt_long_outlined, 'Monthly statements'.tr, key: const Key('re_owner_drawer_statements')),
                    ],
                  ),
                  DsTileGroup(
                    title: 'App Preferences'.tr,
                    children: [
                      page(ReOwnerPage.language, Icons.translate_rounded, 'Change Language'.tr),
                      DsListTile(
                        leadingIcon: Icons.dark_mode_outlined,
                        title: 'Dark Mode'.tr,
                        trailing: Switch(value: controller.isDarkModeSwitch.value, onChanged: controller.toggleDarkMode),
                      ),
                    ],
                  ),
                  DsTileGroup(
                    title: 'Social'.tr,
                    children: [
                      DsListTile(
                        leadingIcon: Icons.ios_share_rounded,
                        title: 'Share app'.tr,
                        showChevron: true,
                        onTap: () {
                          Get.back();
                          AppLinkActions.share();
                        },
                      ),
                      DsListTile(
                        leadingIcon: Icons.star_outline_rounded,
                        title: 'Rate the app'.tr,
                        showChevron: true,
                        onTap: () {
                          Get.back();
                          AppLinkActions.rate();
                        },
                      ),
                    ],
                  ),
                  DsTileGroup(
                    title: 'Legal'.tr,
                    children: [
                      page(ReOwnerPage.terms, Icons.description_outlined, 'Terms and Conditions'.tr),
                      page(ReOwnerPage.privacy, Icons.privacy_tip_outlined, 'Privacy Policy'.tr, tone: DsTone.danger),
                      if (Constant.userModel?.provider != 'apple' && Constant.userModel?.provider != 'google')
                        page(ReOwnerPage.changePassword, Icons.mail_outline_rounded, 'Change Password'.tr),
                    ],
                  ),
                  DsTileGroup(
                    children: [
                      DsListTile(
                        leadingIcon: Icons.logout_rounded,
                        title: 'Log out'.tr,
                        destructive: true,
                        showChevron: true,
                        onTap: () {
                          Get.back();
                          showDialog(
                            context: context,
                            builder: (BuildContext context) => CustomDialogBox(
                              title: "Log out".tr,
                              descriptions: "Are you sure you want to log out? You will need to enter your credentials to log back in.".tr,
                              positiveString: "Log out".tr,
                              negativeString: "Cancel".tr,
                              positiveClick: () async => DriverSessions.signOutToLogin(),
                              negativeClick: () => Get.back(),
                              img: Image.asset('assets/images/ic_logout.gif', height: 50, width: 50),
                            ),
                          );
                        },
                      ),
                      if (controller.userModel.value.canDeleteOwnAccount)
                        DsListTile(leadingIcon: Icons.delete_outline_rounded, title: 'Delete Account'.tr, destructive: true, onTap: DeleteAccountFlow.start),
                    ],
                  ),
                  const DsGap(DsSpace.md),
                  Center(child: Text("V : ${Constant.appVersion}", textAlign: TextAlign.center, style: t.caption)),
                  const DsGap(DsSpace.md),
                ],
              ),
            ),
          );
        },
      );
    });
  }
}
