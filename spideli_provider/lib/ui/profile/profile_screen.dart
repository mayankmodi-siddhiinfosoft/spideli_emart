import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:http/http.dart' as http;
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/dashboard_controller.dart';
import 'package:spideliprovider/controller/profile_controller.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/language_screen/language_screen.dart';
import 'package:spideliprovider/ui/profile/edit_profile_screen.dart';
import 'package:spideliprovider/ui/theme_change_screen/theme_change_screen.dart';
import 'package:spideliprovider/utils/account_reauth.dart';
import 'package:spideliprovider/utils/account_removal.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/utils/account_marks.dart';
import 'package:spideliprovider/utils/account_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Subscribes this screen to theme changes (colors come from the DS).
    Provider.of<DarkThemeProvider>(context);
    final c = context.dsColors;
    final t = context.dsText;
    return GetX<ProfileController>(
      init: ProfileController(),
      builder: (controller) {
        // Read the observables here so the GetX observer tracks them.
        final String firstName = controller.user.value.firstName.toString();
        final String email = controller.user.value.email.toString();
        final AccountMark mark = AccountMarks.own(controller.user.value);
        return Scaffold(
          backgroundColor: c.background,
          body: SingleChildScrollView(
            child: DsResponsive(
              maxWidth: DsLayout.contentMax,
              padded: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: DsFadeSlideIn.stagger([
                  const DsGap(DsSpace.xxl),
                  // Identity card: avatar over a brand gradient with
                  // the edit shortcut on the card itself.
                  DsCard.gradient(
                    padding: const EdgeInsets.all(DsSpace.xxl),
                    child: Column(
                      children: [
                        DsAvatar(
                          imageUrl: MyAppState.currentUser?.profilePictureURL.toString(),
                          name: firstName,
                          size: 104,
                          ring: true,
                          onTap: () {
                            Get.to(EditProfileScreen());
                          },
                        ),
                        const DsGap(DsSpace.lg),
                        // Client point 111 / F33: green or grey after the
                        // provider's own name (centred, so inline in the
                        // text); nothing until the profile is read.
                        Text.rich(
                          TextSpan(children: [
                            TextSpan(text: firstName),
                            AccountBadge.span(mark, size: 18, onDark: true),
                          ]),
                          textAlign: TextAlign.center,
                          style: DsTypography.title.copyWith(color: Colors.white),
                        ),
                        const DsGap(DsSpace.xxs),
                        Text(
                          email,
                          textAlign: TextAlign.center,
                          style: DsTypography.body.copyWith(color: Colors.white.withValues(alpha: 0.86)),
                        ),
                        const DsGap(DsSpace.xl),
                        DsButton(
                          label: 'Edit Profile'.tr,
                          icon: Icons.edit_outlined,
                          variant: DsButtonVariant.primary,
                          color: Colors.white,
                          onPressed: () {
                            Get.to(EditProfileScreen());
                          },
                        ),
                      ],
                    ),
                  ),
                  const DsGap(DsSpace.xl),
                  DsTileGroup(
                    title: 'Preferences'.tr,
                    children: [
                      DsListTile(
                        title: "App Theme".tr,
                        leadingIcon: Icons.dark_mode_outlined,
                        leadingTone: DsTone.info,
                        showChevron: true,
                        onTap: () {
                          Get.to(const ThemChangeScreen());
                        },
                      ),
                      DsListTile(
                        title: "App Language".tr,
                        leadingIcon: Icons.translate_rounded,
                        leadingTone: DsTone.brand,
                        showChevron: true,
                        onTap: () {
                          Get.to(const LanguageScreen());
                        },
                      ),
                    ],
                  ),
                  const DsGap(DsSpace.lg),
                  DsTileGroup(
                    title: 'Account'.tr,
                    children: [
                      DsListTile(
                        title: "Delete Account".tr,
                        subtitle: 'This permanently removes your provider account.'.tr,
                        leadingIcon: Icons.delete_outline_rounded,
                        leadingTone: DsTone.danger,
                        destructive: true,
                        showChevron: true,
                        onTap: _deleteAccount,
                      ),
                    ],
                  ),
                  const DsGap(DsSpace.xxxl),
                  Center(child: Text('spideli Provider'.tr, style: t.caption)),
                  const DsGap(DsSpace.xxl),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Spec F30: the website checks and deletes the account. Its workers are
  /// deleted first, one by one (it answers `has_workers` until then).
  Future<void> _deleteAccount() async {
    final String uid = auth.FirebaseAuth.instance.currentUser?.uid ?? '';
    await AccountRemovalFlow.own(
      reauth: AccountReauth.confirm,
      done: () async {
        // Nothing of this phone touches the profile once it is gone.
        FireStoreUtils.stopSeenChatForOrder();
        FireStoreUtils.stopSeenListener();
        unawaited(EasyLoading.show(status: 'Please wait...'.tr, dismissOnTap: false, maskType: EasyLoadingMaskType.clear).catchError((Object e) => log('account removal: $e')));
        await removePanelLogin(uid);
        MyAppState.currentUser = null;
        await DashBoardController.signOutToAuth(clearToken: false, done: AccountRemovalFlow.deletedText.tr);
      },
    );
  }

  /// The provider panel's own login of the deleted account [uid]: no token,
  /// and only after the website deleted it. A failure keeps nothing from the
  /// user: that login opens nothing any more.
  @visibleForTesting
  static Future<void> removePanelLogin(String uid) async {
    final String url = providerUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (uid.isEmpty || !url.startsWith('http')) return;
    try {
      final http.Response r = await http
          .post(Uri.parse('$url/api/delete-user'), headers: {'Accept': 'application/json', 'Content-Type': 'application/json'}, body: jsonEncode({'uuid': uid}))
          .timeout(const Duration(seconds: 20));
      log('account removal: panel ${r.statusCode}');
    } catch (e) {
      log('account removal: panel ${e.runtimeType}');
    }
  }
}
