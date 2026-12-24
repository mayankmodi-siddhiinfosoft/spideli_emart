import 'dart:async';

import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/notification_service.dart';
import 'package:spideliprovider/services/preferences.dart';
import 'package:spideliprovider/ui/add_service/all_services_screen.dart';
import 'package:spideliprovider/ui/auth/auth_screen.dart';
import 'package:spideliprovider/ui/bank_details/bank_details_Screen.dart';
import 'package:spideliprovider/ui/booking_list/booking_list_screen.dart';
import 'package:spideliprovider/ui/chat_screen/inbox_screen.dart';
import 'package:spideliprovider/ui/coupon/coupon_list.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/ui/documents/provider_documents_screen.dart';
import 'package:spideliprovider/ui/help_support_screen/help_support_screen.dart';
import 'package:spideliprovider/ui/privacyPolicy/privacy_policy.dart';
import 'package:spideliprovider/ui/profile/profile_screen.dart';
import 'package:spideliprovider/ui/provider_subscriptions/provider_subscriptions_screen.dart';
import 'package:spideliprovider/ui/subscription_plan_screen/subscription_history_screen.dart';
import 'package:spideliprovider/ui/subscription_plan_screen/subscription_plan_screen.dart';
import 'package:spideliprovider/ui/termsAndCondition/terms_and_codition.dart';
import 'package:spideliprovider/ui/wallet/wallet_screen.dart';
import 'package:spideliprovider/ui/worker/worker_list.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/utils/account_marks.dart';

import '../constant/show_toast_dialog.dart';
import '../themes/custom_dialog_box.dart';
import 'package:spideliprovider/utils/background_delivery.dart';

class DashBoardController extends GetxController {
  RxBool isLoading = true.obs;

  // Items are identified by [DrawerItem.id], not by position, so adding one
  // (Documents, spec 10) can't shift the screens of the others.
  final drawerItems = [
    DrawerItem('Booking List', "assets/icons/ic_order.svg", id: 'bookings'),
    DrawerItem('All Service', "assets/icons/ic_log.svg", id: 'services'),
    DrawerItem('Worker', "assets/icons/ic_worker.svg", id: 'workers'),
    DrawerItem('Documents', "assets/icons/ic_check.svg", id: 'documents'),
    DrawerItem('Coupon', "assets/icons/ic_worker.svg", id: 'coupons'),
    // Plans the provider sells to their own clients (client point 114).
    DrawerItem('Client Subscriptions', "assets/icons/ic_subscription.svg", id: 'clientSubscriptions'),
    DrawerItem('My Wallet', "assets/icons/ic_wallet.svg", id: 'wallet'),
    if (selectedSectionModel?.adminCommision?.enable == true || isSubscriptionModelApplied == true) DrawerItem('Subscription', "assets/icons/ic_subscription.svg", id: 'subscription'),
    DrawerItem('Subscription History', "assets/icons/ic_history.svg", id: 'subscriptionHistory'),
    DrawerItem('Withdraw Method', "assets/icons/ic_wallet.svg", id: 'withdrawMethod'),
    DrawerItem('Profile', "assets/icons/ic_profile.svg", id: 'profile'),
    DrawerItem('My Inbox', "assets/icons/ic_chat.svg", id: 'inbox'),
    DrawerItem('Help & Support', "assets/icons/ic_help_support.svg", id: 'help'),
    DrawerItem('Terms and Condition', "assets/icons/terms_and_conditions.svg", id: 'terms'),
    DrawerItem('Privacy policy', "assets/icons/privacy_policy.svg", id: 'privacy'),
    DrawerItem('Log out', "assets/icons/ic_logout.svg", id: 'logout'),
  ];

  getDrawerItemWidget(int pos) {
    final String id = (pos >= 0 && pos < drawerItems.length) ? drawerItems[pos].id : '';
    switch (id) {
      case 'bookings':
        return const BookingListScreen();
      case 'services':
        return const AllServiceScreen();
      case 'workers':
        return const AllWorkersScreen();
      case 'documents':
        return const ProviderDocumentsScreen();
      case 'coupons':
        return const CouponList();
      case 'clientSubscriptions':
        return const ProviderSubscriptionsScreen();
      case 'wallet':
        return const WalletScreen();
      case 'subscription':
        return const SubscriptionPlanScreen(isDrawer: true);
      case 'subscriptionHistory':
        return const SubscriptionHistoryScreen();
      case 'withdrawMethod':
        return const BankDetailsScreen();
      case 'profile':
        return const ProfileScreen();
      case 'inbox':
        return const InboxScreen();
      case 'help':
        return HelpSupportScreen();
      case 'terms':
        return const TermsAndCondition();
      case 'privacy':
        return const PrivacyPolicy();
      default:
        return Text("Error".tr);
    }
  }

  RxInt selectedDrawerIndex = 0.obs;

  onSelectItem(int index) async {
    if (index >= 0 && index < drawerItems.length && drawerItems[index].id == 'logout') {
      _showLogoutDialog();
    } else {
      selectedDrawerIndex.value = index;
      Get.back();
    }
  }

  /// Signs out on this phone, opens the sign-in screen and shows [done]. Once
  /// the account is deleted ([clearToken] false) there is no document left to
  /// clear this phone's push token from.
  static Future<void> signOutToAuth({bool clearToken = true, String? done}) async {
    ShowToastDialog.showLoader("Logging out...".tr);

    try {
      // Before signOut (the write needs the session). Field-level, and
      // only while the stored token is still this device's: a full
      // write of the in-memory record also cleared the token of another
      // device this account signed in on later, silencing it.
      await NotificationService.clearTokenOnSignOut(clearToken ? MyAppState.currentUser?.id ?? auth.FirebaseAuth.instance.currentUser?.uid ?? '' : '');

      await auth.FirebaseAuth.instance.signOut();
      Preferences.clearSharPreference();
      RegionService.clearProvider();
      AccountMarks.reset();

      ShowToastDialog.closeLoader();
      if (done != null) ShowToastDialog.showToast(done);

      Get.offAll(() => AuthScreen());
    } catch (e) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast('Error while logging out: @error'.trParams({'error': '$e'}));
    }
  }

  void _showLogoutDialog() {
    Get.back(); // close drawer first

    Get.dialog(
      CustomDialogBox(
        title: "Log out".tr,
        descriptions: "Are you sure you want to log out? You will need to enter your credentials to log back in.".tr,
        positiveString: "Log out".tr,
        negativeString: "Cancel".tr,
        positiveClick: () => signOutToAuth(done: "Logged out successfully!".tr),
        negativeClick: () {
          Get.back(); // close dialog
        },
        img: Image.asset(
          'assets/images/ic_logout.gif',
          height: 50,
          width: 50,
        ),
      ),
      barrierDismissible: false, // prevents closing by tapping outside
    );
  }

  Rx<User> user = User().obs;
  RxString userId = ''.obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();
    getData();
    super.onInit();
  }

  @override
  void onReady() {
    super.onReady();
    // Xiaomi & co.: explain Autostart once, or a closed app gets no push.
    BackgroundDelivery.maybePrompt();
    // Store this device's token (field-level; sign-ins are also covered by
    // the auth listener in NotificationService), then open a notification
    // that was tapped before the dashboard was up.
    unawaited(NotificationService.syncTokenToUserDoc());
    NotificationService.onHomeReady();
  }

  getArgument() async {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      if (argumentData['user'] != null) {
        user.value = argumentData['user'];
      }
      if (argumentData['userId'] != null) {
        userId.value = argumentData['userId'];
      }
    }
    update();
  }

  getData() async {
    await FireStoreUtils.getCurrentUser(MyAppState.currentUser == null ? userId.value : MyAppState.currentUser!.id).then((value) {
      MyAppState.currentUser = value;
      if (value != null) user.value = value;
    });
    if (MyAppState.currentUser == null) {
      // Deleted (spec F30: from the panel, another phone), as the server says:
      // a read from the cache offline is no answer. Unknown: asked again.
      final String uid = auth.FirebaseAuth.instance.currentUser?.uid ?? userId.value;
      final bool? gone = await FireStoreUtils.goneOnServer(USERS, uid);
      if (gone == true) return signOutToAuth(clearToken: false);
      if (!isClosed) Timer(const Duration(seconds: 5), () => getData());
      return;
    }
    // Provider's management zone -> live currency for services, wallet, plans.
    await RegionService.apply(MyAppState.currentUser);
    FireStoreUtils.getPlaceHolderImage();
    unawaited(FireStoreUtils.reverseCancelledCredits(user.value.id));
    isLoading.value = false;
  }

  // No press yet. It was the time the dashboard opened, so a Back in its
  // first two seconds closed the app without the warning.
  Rx<DateTime> currentBackPressTime = DateTime.fromMillisecondsSinceEpoch(0).obs;

  Future<bool> onWillPop() {
    DateTime now = DateTime.now();
    if (now.difference(currentBackPressTime.value) > const Duration(seconds: 2)) {
      currentBackPressTime.value = now;
      Get.showSnackbar(
        GetSnackBar(
          message: "Double press to exit".tr,
          snackPosition: SnackPosition.TOP,
          // As long as a second press exits. Without a duration the bar
          // stayed over the menu button for good (emulator test, 8 Dec 2026).
          duration: const Duration(seconds: 2),
        ),
      );
      return Future.value(false);
    }
    return Future.value(true);
  }

  /// Back on the dashboard: an open menu closes; otherwise the first press
  /// warns ([onWillPop]) and a second one within two seconds leaves the app.
  Future<void> onBack(bool didPop, ScaffoldState scaffold) async {
    if (didPop) return;
    if (scaffold.isDrawerOpen) {
      scaffold.closeDrawer();
      return;
    }
    if (await onWillPop()) await SystemNavigator.pop();
  }
}

class DrawerItem {
  String title;
  String icon;
  String id;

  DrawerItem(this.title, this.icon, {this.id = ''});
}
