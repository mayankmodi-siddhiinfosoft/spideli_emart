import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:geocoding/geocoding.dart';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';
import 'package:uuid/uuid.dart';
import 'package:vendor/app/chat_screens/chat_video_container.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/firebase_options.dart';
import 'package:vendor/models/attributes_model.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/advertisement_model.dart';
import 'package:vendor/models/brands_model.dart';
import 'package:vendor/models/conversation_model.dart';
import 'package:vendor/models/coupon_model.dart';
import 'package:vendor/models/dine_in_booking_model.dart';
import 'package:vendor/models/document_model.dart';
import 'package:vendor/models/driver_document_model.dart';
import 'package:vendor/models/email_template_model.dart';
import 'package:vendor/models/employee_role_model.dart';
import 'package:vendor/models/inbox_model.dart';
import 'package:vendor/models/mail_setting.dart';
import 'package:vendor/models/notification_model.dart';
import 'package:vendor/models/on_boarding_model.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/models/payment_model/cod_setting_model.dart';
import 'package:vendor/models/payment_model/flutter_wave_model.dart';
import 'package:vendor/models/payment_model/hosted_gateway_settings.dart';
import 'package:vendor/models/payment_model/mercado_pago_model.dart';
import 'package:vendor/models/payment_model/mid_trans.dart';
import 'package:vendor/models/payment_model/orange_money.dart';
import 'package:vendor/models/payment_model/pay_fast_model.dart';
import 'package:vendor/models/payment_model/pay_stack_model.dart';
import 'package:vendor/models/payment_model/paypal_model.dart';
import 'package:vendor/models/payment_model/paytm_model.dart';
import 'package:vendor/models/payment_model/razorpay_model.dart';
import 'package:vendor/models/payment_model/stripe_model.dart';
import 'package:vendor/models/payment_model/wallet_setting_model.dart';
import 'package:vendor/models/payment_model/xendit.dart';
import 'package:vendor/models/product_model.dart';
import 'package:vendor/models/rating_model.dart';
import 'package:vendor/models/referral_model.dart';
import 'package:vendor/models/review_attribute_model.dart';
import 'package:vendor/models/story_model.dart';
import 'package:vendor/models/subscription_history.dart';
import 'package:vendor/models/subscription_plan_model.dart';
import 'package:vendor/models/tax_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_category_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/models/wallet_transaction_model.dart';
import 'package:vendor/models/withdraw_method_model.dart';
import 'package:vendor/models/withdrawal_model.dart';
import 'package:vendor/models/zone_model.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateways.dart';
import 'package:vendor/service/audio_player_service.dart';
import 'package:vendor/service/order_ringtone_service.dart';
import 'package:vendor/themes/app_them_data.dart';
import 'package:vendor/utils/cancel_reasons.dart';
import 'package:vendor/utils/chat_unread.dart';
import 'package:vendor/utils/store_chat.dart';
import 'package:vendor/utils/tax_country.dart';
import 'package:vendor/utils/customer_notification.dart';
import 'package:vendor/utils/preferences.dart';
import 'package:vendor/utils/product_delivery_charges.dart';
import 'package:vendor/utils/product_image_cleanup.dart';
import 'package:vendor/utils/push_payload.dart';
import 'package:vendor/utils/account_deletion.dart';
import 'package:vendor/utils/customer_refund.dart';
import 'package:vendor/utils/region_service.dart';
import 'package:vendor/utils/product_service_commission.dart';
import 'package:vendor/utils/store_credit_once.dart';
import 'package:vendor/utils/store_order_write.dart';
import 'package:video_compress/video_compress.dart';

enum FirebaseEnv { defaultDb, staging }

/// Change this to switch between default / staging
const FirebaseEnv currentEnv = FirebaseEnv.defaultDb;

/// Writes a model's fields without touching fields it does not know.
///
/// Web panels write fields the app's models don't carry (a store's
/// `wallet_amount` and `regionId`, an order's `regionId`, ...). A plain
/// `set(model.toJson())` replaced the whole document and deleted them; a deep
/// `merge: true` kept them but also stopped nested maps from being replaced,
/// so removed variants or specifications lingered. `mergeFields` over the
/// model's own top-level keys replaces each known field whole and leaves every
/// other field alone.
/// Thrown by [FireStoreUtils.adjustVendorWallet] when a guarded debit would
/// take the store's balance below zero.
class InsufficientStoreFunds implements Exception {
  const InsufficientStoreFunds();
}

extension SetKnownFields on DocumentReference<Map<String, dynamic>> {
  Future<void> setKnownFields(Map<String, dynamic> data) {
    return set(data, SetOptions(mergeFields: data.keys.map((key) => FieldPath([key])).toList()));
  }
}

class FireStoreUtils {
  FireStoreUtils._privateConstructor();

  static final FireStoreUtils instance = FireStoreUtils._privateConstructor();

  static late FirebaseFirestore fireStore;

  static String getCurrentUid() {
    return FirebaseAuth.instance.currentUser!.uid;
  }

  void init(FirebaseApp app, {String? databaseId}) {
    fireStore = FirebaseFirestore.instanceFor(app: app, databaseId: databaseId);
  }

  static Future<bool> userExistOrNot(String uid) async {
    bool isExist = false;

    await fireStore
        .collection(CollectionName.users)
        .doc(uid)
        .get()
        .then((value) {
          if (value.exists) {
            isExist = true;
          } else {
            isExist = false;
          }
        })
        .catchError((error) {
          log("Failed to check user exist: $error");
          isExist = false;
        });
    return isExist;
  }

  static Future<UserModel?> getUserProfile(String uuid) async {
    UserModel? userModel;
    await fireStore.collection(CollectionName.users).doc(uuid).get().then((value) {
      if (value.exists) {
        userModel = UserModel.fromJson(value.data()!);
        Constant.userModel = userModel;
      }
    });
    if (userModel != null) {
      await _applyStorePlan(userModel!);
    }
    return userModel;
  }

  /// The platform subscription is per store (app-spec-multiple-stores, answer 3):
  /// `subscriptionPlanId`, `subscription_plan` and `subscriptionExpiryDate` live
  /// on `vendors/{id}`. Once a user has a selected store, the plan on the loaded
  /// user is that store's, so every existing plan check (splash, login, access,
  /// item/order limits, features) follows the store being worked on. Before the
  /// first store exists the account's own plan still applies (a vendor can buy
  /// a plan before creating a store).
  static Future<void> _applyStorePlan(UserModel user) async {
    final String vendorId = user.vendorID ?? '';
    if (vendorId.isEmpty) return;
    try {
      final storeRef = fireStore.collection(CollectionName.vendors).doc(vendorId);
      final storeDoc = await storeRef.get();
      if (!storeDoc.exists) return;
      final VendorModel store = VendorModel.fromJson(storeDoc.data()!);

      if ((store.subscriptionPlanId ?? '').isEmpty && (store.author ?? '').isNotEmpty) {
        // Backfill for vendors from before multi-store: an owner with a single
        // store bought the account plan for that store. Copy it on, once.
        final UserModel? owner = store.author == user.id ? user : await _getRawUser(store.author!);
        final bool ownerHasPlan = (owner?.subscriptionPlanId ?? '').isNotEmpty;
        if (ownerHasPlan) {
          final ownerStores = await fireStore.collection(CollectionName.vendors).where('author', isEqualTo: store.author).get();
          if (ownerStores.docs.length == 1) {
            store.subscriptionPlanId = owner!.subscriptionPlanId;
            store.subscriptionPlan = owner.subscriptionPlan;
            store.subscriptionExpiryDate = owner.subscriptionExpiryDate;
            await storeRef.update({
              'subscriptionPlanId': store.subscriptionPlanId,
              'subscription_plan': store.subscriptionPlan?.toJson(),
              'subscriptionExpiryDate': store.subscriptionExpiryDate,
              if (store.subscriptionTotalOrders == null) 'subscriptionTotalOrders': store.subscriptionPlan?.orderLimit,
            });
          }
        }
      }

      user.subscriptionPlanId = store.subscriptionPlanId;
      user.subscriptionPlan = store.subscriptionPlan;
      user.subscriptionExpiryDate = store.subscriptionExpiryDate;
    } catch (e, s) {
      log("_applyStorePlan: $e", stackTrace: s);
    }
  }

  static Future<UserModel?> _getRawUser(String uid) async {
    final doc = await fireStore.collection(CollectionName.users).doc(uid).get();
    return doc.exists ? UserModel.fromJson(doc.data()!) : null;
  }

  static Future<UserModel?> getUserById(String uuid) async {
    UserModel? userModel;
    log("uuid :: $uuid");
    await fireStore.collection(CollectionName.users).doc(uuid).get().then((value) {
      if (value.exists) {
        userModel = UserModel.fromJson(value.data()!);
      }
    });
    return userModel;
  }

  /// Adds [amount] (negative to debit) to one user's `wallet_amount` in a
  /// transaction. Used for customer refunds. updateUser() never writes the
  /// wallet, so a stale copy of a user can't roll a balance back. For a store's
  /// earnings use [adjustVendorWallet], which also moves the store balance.
  static Future<bool?> updateUserWallet({required String amount, required String userId}) async {
    final num delta = num.tryParse(amount) ?? 0;
    try {
      final num? newTotal = await fireStore.runTransaction<num?>((transaction) async {
        final ref = fireStore.collection(CollectionName.users).doc(userId);
        final snap = await transaction.get(ref);
        if (!snap.exists) return null;
        final num total = (num.tryParse(snap.data()?['wallet_amount']?.toString() ?? '') ?? 0) + delta;
        transaction.update(ref, {'wallet_amount': total});
        return total;
      });
      if (newTotal != null && Constant.userModel?.id == userId) {
        Constant.userModel!.walletAmount = newTotal;
      }
      return newTotal != null;
    } catch (e, s) {
      log("updateUserWallet failed: $e", stackTrace: s);
      return false;
    }
  }

  /// Credits (positive [amount]) or debits (negative) a store's earnings.
  ///
  /// A vendor account can own several stores, and each store keeps its own
  /// balance at `vendors/{vendorId}.wallet_amount` — the store panel caps
  /// withdrawals at it. The owner's account total at
  /// `users/{ownerId}.wallet_amount` still moves too, by the same amount, as
  /// both panels do. Both are read and written in one transaction so a stale
  /// in-memory balance can never overwrite a concurrent credit. A missing or
  /// string-typed balance (older panel writes stored `toFixed()` output) reads
  /// as its numeric value, or 0.
  ///
  /// Returns the owner's new account total, or null if the write failed.
  static Future<num?> adjustVendorWallet({required num amount, required String vendorId, required String ownerId, bool requireStoreFunds = false}) async {
    num parse(dynamic value) => num.tryParse(value?.toString() ?? '') ?? 0;
    try {
      final num? newOwnerTotal = await fireStore.runTransaction<num?>((transaction) async {
        final userRef = fireStore.collection(CollectionName.users).doc(ownerId);
        // A vendor buying a plan before creating a store has no store yet.
        final storeRef = vendorId.isEmpty ? null : fireStore.collection(CollectionName.vendors).doc(vendorId);
        final userSnap = await transaction.get(userRef);
        final storeSnap = storeRef == null ? null : await transaction.get(storeRef);
        num? ownerTotal;
        if (userSnap.exists) {
          ownerTotal = parse(userSnap.data()?['wallet_amount']) + amount;
          transaction.update(userRef, {'wallet_amount': ownerTotal});
        }
        if (storeRef != null && storeSnap != null && storeSnap.exists) {
          final num storeTotal = parse(storeSnap.data()?['wallet_amount']) + amount;
          // Checked inside the transaction, so two withdrawals racing each
          // other (double tap, owner and employee) can't both pass.
          if (requireStoreFunds && storeTotal < 0) {
            throw const InsufficientStoreFunds();
          }
          transaction.update(storeRef, {'wallet_amount': storeTotal});
        } else if (requireStoreFunds) {
          throw const InsufficientStoreFunds();
        }
        return ownerTotal;
      });
      if (newOwnerTotal != null && Constant.userModel?.id == ownerId) {
        Constant.userModel!.walletAmount = newOwnerTotal;
      }
      return newOwnerTotal;
    } on InsufficientStoreFunds {
      rethrow;
    } catch (e, s) {
      log("adjustVendorWallet failed: $e", stackTrace: s);
      return null;
    }
  }

  /// What a user save writes. Never the wallet (it only moves transactionally)
  /// and, once the user has a store, never the platform plan: that lives on the
  /// store, and the plan on the in-memory user is a copy of the store's.
  ///
  /// Report Doc 37: `isDocumentVerify` (and `isAutoVerify`) are the
  /// administrator's verdict. Only a new account ([isNew]: sign-up, a new
  /// delivery man or employee) gets its starting value from the app; an
  /// existing user is never written with them, so a copy loaded before an
  /// approval (or a revocation) cannot put the old verdict back.
  @visibleForTesting
  static Map<String, dynamic> userWriteData(UserModel userModel, {bool isNew = false}) {
    final data = userModel.toJson()..remove('wallet_amount');
    if ((userModel.vendorID ?? '').isNotEmpty) {
      data
        ..remove('subscriptionPlanId')
        ..remove('subscription_plan')
        ..remove('subscriptionExpiryDate');
    }
    if (!isNew) {
      data
        ..remove('isDocumentVerify')
        ..remove('isAutoVerify');
    }
    return data;
  }

  /// Saves the signed-in user. [isNew] only from sign-up, where the document
  /// is created ([userWriteData]).
  static Future<bool> updateUser(UserModel userModel, {bool isNew = false}) async {
    bool isUpdate = false;
    await fireStore
        .collection(CollectionName.users)
        .doc(userModel.id)
        // Never the FCM token: it is written field by field by
        // [saveDeviceFcmToken] / [clearDeviceFcmToken]. Writing it from this
        // in-memory copy put an old (or empty) token back over the one the
        // device had just saved, and that phone stopped receiving pushes.
        .setKnownFields(userWriteData(userModel, isNew: isNew)..remove('fcmToken'))
        .whenComplete(() async {
          Constant.userModel = userModel;
          if (userModel.employeePermissionId != null) {
            Constant.employeeRoleModel = await FireStoreUtils.getEmployeeRoleById(userModel.employeePermissionId!);
          }
          isUpdate = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isUpdate = false;
        });
    return isUpdate;
  }

  /// Writes the whole profile of a user other than the signed-in one (a new
  /// delivery man or employee). Unlike [updateUser] it leaves the session's
  /// own user alone. For an existing user use [updateUserFields].
  static Future<bool> updateDriverUser(UserModel userModel) async {
    bool isUpdate = false;
    await fireStore
        .collection(CollectionName.users)
        .doc(userModel.id)
        // Creates the account: its starting verification state is written.
        .setKnownFields(userWriteData(userModel, isNew: true))
        .whenComplete(() {
          isUpdate = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isUpdate = false;
        });
    return isUpdate;
  }

  /// Writes only [fields] on an existing user (one of the store's delivery
  /// men or employees). The store's copy of that user comes from a list
  /// loaded once, so writing the whole profile back undid what the Driver
  /// app or the panel had changed since: orders in progress, offers, online
  /// status, FCM token, location. `update` also fails on a deleted user
  /// instead of re-creating a stub of it.
  static Future<bool> updateUserFields(String? userId, Map<String, dynamic> fields) async {
    if ((userId ?? '').isEmpty || fields.isEmpty) return false;
    try {
      await fireStore.collection(CollectionName.users).doc(userId).update(fields);
      return true;
    } catch (e) {
      log("updateUserFields failed: $e");
      return false;
    }
  }

  // ── FCM token: field-level writes only ──

  /// The stored FCM token of [userId] (`''` when there is none).
  /// The `fcmToken` stored on `users/{userId}`: '' when the document exists
  /// without a token (e.g. cleared on sign-out), null when there is no such
  /// document.
  static Future<String?> getUserFcmToken(String userId) async {
    if (userId.isEmpty) return null;
    final doc = await fireStore.collection(CollectionName.users).doc(userId).get();
    if (!doc.exists) return null;
    final dynamic token = doc.data()?['fcmToken'];
    return token == null ? '' : token.toString();
  }

  /// Saves this device's [token] on the signed-in user [uid]: only the
  /// `fcmToken` field, only when it is a real token and differs from the
  /// stored one ([PushTokenPolicy.shouldSave]).
  ///
  /// For a store owner it is also saved on every store they own
  /// (`vendors/{id}.fcmToken`): the customer app sends dine-in bookings and
  /// chat, and the driver app "driver accepted", to the store's token, which
  /// used to be written only once, when the store was created - so after a
  /// reinstall, a new phone or a token rotation those pushes went nowhere.
  ///
  /// `update`, never a merge, so it cannot create a stub user for an account
  /// that has not finished signing up (that stub would pass `isLogin`).
  static Future<bool> saveDeviceFcmToken(String uid, String token) async {
    if (uid.isEmpty || !PushPayload.isUsableToken(token)) return false;
    final String t = token.trim();
    try {
      final userRef = fireStore.collection(CollectionName.users).doc(uid);
      final userDoc = await userRef.get();
      if (!userDoc.exists) return false;
      final Map<String, dynamic> user = userDoc.data() ?? {};
      if (PushTokenPolicy.shouldSave(newToken: t, storedToken: user['fcmToken']?.toString())) {
        await userRef.update({'fcmToken': t});
      }
      if (Constant.userModel?.id == uid) Constant.userModel?.fcmToken = t;
      if (user['role']?.toString() == Constant.userRoleVendor) {
        final stores = await fireStore.collection(CollectionName.vendors).where('author', isEqualTo: uid).get();
        for (final store in stores.docs) {
          if (PushTokenPolicy.shouldSave(newToken: t, storedToken: store.data()['fcmToken']?.toString())) {
            await store.reference.update({'fcmToken': t});
          }
        }
      }
      return true;
    } catch (e) {
      log("saveDeviceFcmToken failed: $e");
      return false;
    }
  }

  /// On sign-out: clears `fcmToken` on the user [uid] (and the stores they
  /// own) only where it is still this device's [token]
  /// ([PushTokenPolicy.shouldClearOnSignOut]). It used to write `''` over
  /// whatever was stored - including the token of the phone the account had
  /// since signed in on.
  static Future<void> clearDeviceFcmToken(String uid, String token) async {
    if (uid.isEmpty || !PushPayload.isUsableToken(token)) return;
    try {
      final userRef = fireStore.collection(CollectionName.users).doc(uid);
      final userDoc = await userRef.get();
      if (userDoc.exists && PushTokenPolicy.shouldClearOnSignOut(storedToken: userDoc.data()?['fcmToken']?.toString(), deviceToken: token)) {
        await userRef.update({'fcmToken': ''});
      }
      if (userDoc.data()?['role']?.toString() == Constant.userRoleVendor) {
        final stores = await fireStore.collection(CollectionName.vendors).where('author', isEqualTo: uid).get();
        for (final store in stores.docs) {
          if (PushTokenPolicy.shouldClearOnSignOut(storedToken: store.data()['fcmToken']?.toString(), deviceToken: token)) {
            await store.reference.update({'fcmToken': ''});
          }
        }
      }
    } catch (e) {
      log("clearDeviceFcmToken failed: $e");
    }
  }

  /// FCM reported [badToken] dead: clears `users/{userId}.fcmToken` in a
  /// transaction, only while it still equals [badToken]
  /// ([PushTokenPolicy.shouldClearStale]). Returns true when it was cleared.
  static Future<bool> clearUserFcmTokenIfEquals(String userId, String badToken) async {
    if (userId.isEmpty || !PushPayload.isUsableToken(badToken)) return false;
    try {
      final ref = fireStore.collection(CollectionName.users).doc(userId);
      return await fireStore.runTransaction<bool>((transaction) async {
        final snapshot = await transaction.get(ref);
        if (!snapshot.exists) return false;
        if (!PushTokenPolicy.shouldClearStale(storedToken: snapshot.data()?['fcmToken']?.toString(), badToken: badToken)) return false;
        transaction.update(ref, {'fcmToken': ''});
        return true;
      });
    } catch (e) {
      log("clearUserFcmTokenIfEquals failed: $e");
      return false;
    }
  }

  /// Puts [orderId] on a delivery man's list of orders in progress. Only that
  /// list is touched: writing the whole user back from the store's copy
  /// overwrote what the Driver app had changed since (online status, location,
  /// FCM token, other orders), which could leave an assigned driver unable to
  /// act on the order.
  static Future<bool> addDriverOrder(String? driverId, String? orderId) async {
    if ((driverId ?? '').isEmpty || (orderId ?? '').isEmpty) return false;
    try {
      await fireStore.collection(CollectionName.users).doc(driverId).set({
        'inProgressOrderID': FieldValue.arrayUnion([orderId]),
      }, SetOptions(merge: true));
      return true;
    } catch (e) {
      log("addDriverOrder failed: $e");
      return false;
    }
  }

  /// Writes only the store's on/off switch for one of its delivery men or
  /// employees. The list it comes from is loaded once, so writing the whole
  /// user back would undo anything changed since (an order assigned, the
  /// driver going online, a new FCM token).
  static Future<bool> setUserActive(String? userId, bool active) async {
    if ((userId ?? '').isEmpty) return false;
    try {
      await fireStore.collection(CollectionName.users).doc(userId).set({'active': active}, SetOptions(merge: true));
      return true;
    } catch (e) {
      log("setUserActive failed: $e");
      return false;
    }
  }

  /// Takes [orderId] off a delivery man's lists (in progress and offered),
  /// touching nothing else on the user — see [addDriverOrder].
  static Future<bool> releaseDriverOrder(String? driverId, String? orderId) async {
    if ((driverId ?? '').isEmpty || (orderId ?? '').isEmpty) return false;
    try {
      await fireStore.collection(CollectionName.users).doc(driverId).set({
        'inProgressOrderID': FieldValue.arrayRemove([orderId]),
        'orderRequestData': FieldValue.arrayRemove([orderId]),
      }, SetOptions(merge: true));
      return true;
    } catch (e) {
      log("releaseDriverOrder failed: $e");
      return false;
    }
  }

  static Future<bool> withdrawWalletAmount(WithdrawalModel userModel) async {
    bool isUpdate = false;
    await fireStore
        .collection(CollectionName.payouts)
        .doc(userModel.id)
        .setKnownFields(userModel.toJson())
        .whenComplete(() {
          isUpdate = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isUpdate = false;
        });
    return isUpdate;
  }

  static Future<bool> isMaintenanceMode() async {
    bool isMaintenance = false;
    await fireStore.collection(CollectionName.settings).doc('maintenance_settings').get().then((value) async {
      isMaintenance = value.data()?['isMaintenanceModeForVendor'] == true;
      log("isMaintenance :: $isMaintenance");
    });
    return isMaintenance;
  }

  static Future<List<OnBoardingModel>> getOnBoardingList() async {
    List<OnBoardingModel> onBoardingModel = [];
    await fireStore
        .collection(CollectionName.onBoarding)
        .where("type", isEqualTo: "store")
        .get()
        .then((value) {
          for (var element in value.docs) {
            OnBoardingModel documentModel = OnBoardingModel.fromJson(element.data());
            onBoardingModel.add(documentModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return onBoardingModel;
  }

  static Future<bool?> setWalletTransaction(WalletTransactionModel walletTransactionModel) async {
    bool isAdded = false;
    await fireStore
        .collection(CollectionName.wallet)
        .doc(walletTransactionModel.id)
        .set(walletTransactionModel.toJson())
        .then((value) {
          isAdded = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isAdded = false;
        });
    return isAdded;
  }

  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _notificationSettingsSub;

  /// `settings/notification_setting`, live. Registered on its own, before
  /// anything else in [getSettings]: it used to sit after the awaited
  /// globalSettings and settings/vendor reads, so a throw there (a missing
  /// `app_store_color` or `subscription_model`, or a first start offline)
  /// left `senderId` / `serviceJson` / `serverPushUrl` empty for the session
  /// and every push was skipped. Every field is read null-safely and always
  /// assigned, so clearing `serverPushUrl` switches back to the legacy path
  /// (the rollback in SERVER-PUSH-CONTRACT.md).
  static void listenNotificationSettings() {
    _notificationSettingsSub ??= fireStore.collection(CollectionName.settings).doc("notification_setting").snapshots().listen(
      (event) {
        if (!event.exists) return;
        final Map<String, dynamic> data = event.data() ?? const <String, dynamic>{};
        Constant.senderId = data["senderId"]?.toString() ?? '';
        Constant.jsonNotificationFileURL = data["serviceJson"]?.toString() ?? '';
        Constant.serverPushUrl = data["serverPushUrl"]?.toString() ?? '';
      },
      onError: (Object e) => log("notification_setting listener failed: $e"),
    );
  }

  /// The Terms or the Privacy Policy, read when they are opened if the settings
  /// did not bring them: registration opens them before anything else is sure to
  /// have loaded, and a legal link must not show a blank page.
  static Future<String> legalDocument({required bool privacy}) async {
    final String known = privacy ? Constant.privacyPolicy : Constant.termsAndConditions;
    if (known.trim().isNotEmpty) return known;
    final doc = await fireStore.collection(CollectionName.settings).doc(privacy ? "privacyPolicy" : "termsAndConditions").get();
    return doc.data()?[privacy ? "privacy_policy" : "terms_and_condition"]?.toString() ?? '';
  }

  static Future<void> getSettings() async {
    listenNotificationSettings();
    try {
      await fireStore.collection(CollectionName.settings).doc("globalSettings").get().then((value) async {
        Constant.orderRingtoneUrl = value.data()?['order_ringtone_url'] ?? '';
        Constant.defaultCountryCode = value.data()?['defaultCountryCode'] ?? '';
        Preferences.setString(Preferences.orderRingtone, Constant.orderRingtoneUrl);
        // The same sound for new-order notifications in the background /
        // closed (Android channel `new_order_rt_<key>`, iOS
        // `order_ringtone_<key>.caf`); kept in step with later changes and
        // re-checked on every return to the foreground.
        OrderRingtoneService.start();
        AppThemeData.primary300 = Color(int.parse(value.data()!['app_store_color'].replaceFirst("#", "0xff")));
        Constant.isEnableAdsFeature = value.data()?['isEnableAdsFeature'] ?? false;
        Constant.isSelfDeliveryFeature = value.data()?['isSelfDelivery'] ?? false;

        Constant.apiSecureKey = value.data()?['apiSecureKey'] ?? "";
        Constant.apiBaseUrl = value.data()?['apiBaseUrl'] ?? "";

        Constant.taxScope = value.data()?['taxScope'] ?? "";

        if (Constant.orderRingtoneUrl.isNotEmpty) {
          await AudioPlayerService.initAudio();
        }
      });

      fireStore.collection(CollectionName.settings).doc("DriverNearBy").get().then((event) {
        if (event.exists) {
          Constant.selectedMapType = event.data()!["selectedMapType"];
          Constant.singleOrderReceive = event.data()!['singleOrderReceive'];
          Constant.distanceType = event.data()!["distanceType"];
        }
      });

      fireStore.collection(CollectionName.settings).doc("scheduleOrderNotification").get().then((time) {
        if (time.exists) {
          // As strings, whatever the admin stored (a number used to throw
          // here and leave the lead time at 0). Read by
          // ScheduledOrderRule.leadTime, like the scheduledOrderNotifier
          // Cloud Function does.
          Constant.scheduleOrderTime = '${time.data()!["notifyTime"] ?? ''}';
          Constant.scheduleOrderTimeType = '${time.data()!["timeUnit"] ?? ''}';
        }
      });

      await fireStore.collection(CollectionName.settings).doc('vendor').get().then((value) {
        Constant.autoApproveVendor = value.data()!['auto_approve_vendor'];
        Constant.autoApproveStore = value.data()!['auto_approve_store'];
        Constant.isSubscriptionModelApplied = value.data()!['subscription_model'];
        Constant.isEmployeeManagement = value.data()!['isEmployeeManagement'];
      });

      fireStore.collection(CollectionName.settings).doc("googleMapKey").snapshots().listen((event) {
        if (event.exists) {
          Constant.mapAPIKey = event.data()!["key"];
        }
      });

      fireStore.collection(CollectionName.settings).doc('story').get().then((value) {
        Constant.storyEnable = value.data()!['isEnabled'];
      });

      fireStore.collection(CollectionName.settings).doc('placeHolderImage').get().then((value) {
        Constant.placeholderImage = value.data()!['image'];
      });

      fireStore.collection(CollectionName.settings).doc("Version").snapshots().listen((event) {
        if (event.exists) {
          Constant.googlePlayLink = event.data()!["googlePlayLink"] ?? '';
          Constant.appStoreLink = event.data()!["appStoreLink"] ?? '';
          Constant.appVersion = event.data()!["app_version"] ?? '';
          Constant.storeUrl = event.data()!["storeUrl"] ?? '';
        }
      });

      fireStore.collection(CollectionName.settings).doc("specialDiscountOffer").get().then((dineinresult) {
        if (dineinresult.exists) {
          Constant.specialDiscountOfferEnable = dineinresult.data()!["isEnable"];
        }
      });

      fireStore.collection(CollectionName.settings).doc("emailSetting").get().then((value) {
        if (value.exists) {
          Constant.mailSettings = MailSettings.fromJson(value.data()!);
        }
      });

      fireStore.collection(CollectionName.settings).doc("ContactUs").get().then((time) {
        if (time.exists) {
          Constant.adminEmail = time.data()!["Email"];
        }
      });

      await fireStore.collection(CollectionName.settings).doc("document_verification_settings").get().then((value) {
        Constant.isStoreVerification = value.data()!['isStoreVerification'];
      });

      fireStore.collection(CollectionName.settings).doc("privacyPolicy").get().then((event) {
        if (event.exists) {
          Constant.privacyPolicy = event.data()!["privacy_policy"];
        }
      });

      fireStore.collection(CollectionName.settings).doc("openai_settings").get().then((event) {
        if (event.exists) {
          Constant.openAIStatus = event.data()!["status"];
        }
      });

      fireStore.collection(CollectionName.settings).doc("termsAndConditions").get().then((event) {
        if (event.exists) {
          Constant.termsAndConditions = event.data()!["terms_and_condition"];
        }
      });

      fireStore.collection(CollectionName.settings).doc("digitalProduct").get().then((event) {
        if (event.exists) {
          Constant.digitalProductFileSize = event.data()!["fileSize"] ?? "10";
        }
      });
    } catch (e) {
      log(e.toString());
    }
  }

  static Future<bool?> checkReferralCodeValidOrNot(String referralCode) async {
    bool? isExit;
    try {
      await fireStore.collection(CollectionName.referral).where("referralCode", isEqualTo: referralCode).get().then((value) {
        if (value.size > 0) {
          isExit = true;
        } else {
          isExit = false;
        }
      });
    } catch (e, s) {
      print('FireStoreUtils.firebaseCreateNewUser $e $s');
      return false;
    }
    return isExit;
  }

  static Future<ReferralModel?> getReferralUserByCode(String referralCode) async {
    ReferralModel? referralModel;
    try {
      await fireStore.collection(CollectionName.referral).where("referralCode", isEqualTo: referralCode).get().then((value) {
        if (value.docs.isNotEmpty) {
          referralModel = ReferralModel.fromJson(value.docs.first.data());
        }
      });
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return referralModel;
  }

  /// The enabled taxes of [sectionId] in the country of ([lat], [lng]).
  ///
  /// Report 02#27 / 02#2: a point the geocoder has no placemark for (sea,
  /// rural area, geocoder offline or failing) used to throw on
  /// `placeMarks.first` - inside the store save (the store was not saved and
  /// the loader stayed up) and the dashboard start. Now that is "no taxes
  /// known", an empty list, as in the customer app.
  static Future<List<TaxModel>?> getTaxList(double lat, double lng, String sectionId) async {
    List<TaxModel> taxList = [];
    String? country;
    String? isoCode;
    try {
      final List<Placemark> placeMarks = await Geocoding().placemarkFromCoordinates(lat, lng);
      if (placeMarks.isNotEmpty) {
        country = placeMarks.first.country;
        isoCode = placeMarks.first.isoCountryCode;
      }
    } catch (e) {
      log("getTaxList: reverse geocoding ($lat, $lng) failed: $e");
    }
    // Doc 61: the geocoder names the country in the DEVICE language
    // ("Cameroun"), the admin saves the English name ("Cameroon"). Ask for
    // both (plus English aliases) and keep each tax once, by doc id.
    final List<String> countries = TaxCountry.queryNames(detectedName: country, isoCode: isoCode);
    if (countries.isEmpty) return taxList;

    final Map<String, TaxModel> byId = {};
    await fireStore
        .collection(CollectionName.tax)
        .where('sectionId', isEqualTo: sectionId)
        .where('country', whereIn: countries)
        .where('enable', isEqualTo: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            byId.putIfAbsent(element.id, () => TaxModel.fromJson(element.data()));
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    taxList.addAll(byId.values);
    return taxList;
  }

  static Future<OrderModel?> getOrderByOrderId(String orderId) async {
    OrderModel? orderModel;
    try {
      await fireStore.collection(CollectionName.vendorOrders).doc(orderId).get().then((value) {
        if (value.exists) {
          orderModel = OrderModel.fromJson(value.data()!);
        }
      });
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return orderModel;
  }

  static Future<String?> referralAdd(ReferralModel ratingModel) async {
    try {
      await fireStore.collection(CollectionName.referral).doc(ratingModel.id).set(ratingModel.toJson());
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return null;
  }

  static Future<List<ZoneModel>?> getZone(String sectionId) async {
    List<ZoneModel> airPortList = [];
    await fireStore
        .collection(CollectionName.zone)
        .where('publish', isEqualTo: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            ZoneModel ariPortModel = ZoneModel.fromJson(element.data());
            airPortList.add(ariPortModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return airPortList;
  }

  static Future<List<OrderModel>?> getAllOrder() async {
    List<OrderModel> orderList = [];
    try {
      await fireStore
          .collection(CollectionName.vendorOrders)
          .where('vendorID', isEqualTo: Constant.userModel!.vendorID)
          .orderBy('createdAt', descending: true)
          .get()
          .then((value) {
            for (var element in value.docs) {
              OrderModel orderModel = OrderModel.fromJson(element.data());
              orderList.add(orderModel);
            }
          })
          .catchError((error) {
            log(error.toString());
          });
    } catch (e) {
      log(e.toString());
    }
    return orderList;
  }

  /// Every order of store [vendorId] created in [start] (included) ..
  /// [endExclusive], newest first - the home screen's order query
  /// (`vendorID ==`, `orderBy createdAt desc`, so the same composite index)
  /// bounded by the period. Used by the order history PDF export. Null when
  /// the read failed (so "no orders" and "could not load" are told apart);
  /// an unreadable order is skipped, as on the home screen.
  static Future<List<OrderModel>?> getStoreOrdersBetween(String vendorId, DateTime start, DateTime endExclusive) async {
    try {
      final snapshot = await fireStore
          .collection(CollectionName.vendorOrders)
          .where('vendorID', isEqualTo: vendorId)
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
          .where('createdAt', isLessThan: Timestamp.fromDate(endExclusive))
          .orderBy('createdAt', descending: true)
          // From the server only: offline, a plain get() quietly answers from
          // the local cache (possibly empty or partial), which would export a
          // false "no orders" or an incomplete statement. Offline now fails
          // and the sheet says the orders could not be loaded.
          .get(const GetOptions(source: Source.server));
      final List<OrderModel> orders = [];
      for (final element in snapshot.docs) {
        try {
          orders.add(OrderModel.fromJson(element.data()));
        } catch (e) {
          log("Skipping unreadable order ${element.id}: $e");
        }
      }
      return orders;
    } catch (e, s) {
      log('FireStoreUtils.getStoreOrdersBetween $e $s');
      return null;
    }
  }

  static Future<bool> deleteCashbackRedeem(OrderModel orderModel) async {
    bool isUpdate = false;
    try {
      final querySnapshot = await fireStore.collection(CollectionName.cashbackRedeem).where('orderId', isEqualTo: orderModel.id).where('cashbackId', isEqualTo: orderModel.cashback?.id).get();
      if (querySnapshot.docs.isNotEmpty) {
        for (var doc in querySnapshot.docs) {
          await fireStore.collection(CollectionName.cashbackRedeem).doc(doc.id).delete();
        }
        isUpdate = true;
      } else {
        isUpdate = false;
      }
    } catch (e) {
      isUpdate = false;
      rethrow;
    }
    return isUpdate;
  }

  static Future<bool> updateOrder(OrderModel orderModel) async {
    bool isUpdate = false;

    await fireStore
        .collection(CollectionName.vendorOrders)
        .doc(orderModel.id)
        .setKnownFields(orderModel.toJson())
        .then((value) {
          isUpdate = true;
          // cancelledAt now carries the server's time; later saves keep it.
          orderModel.stampCancelledAtOnServer = false;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isUpdate = false;
        });
    return isUpdate;
  }

  /// Updates only [fields] of the order [orderId], in a transaction that
  /// re-reads it first and goes ahead only when [allowed] accepts the stored
  /// order ([StoreOrderWrite] rules). The store's Accept / Assign / Reject /
  /// Cancel / Complete go through here instead of [updateOrder]: the dispatch Cloud
  /// Function and drivers write the same order (status, driverID / driverId),
  /// and a whole-order write from a stale card put their changes back.
  /// Never throws.
  static Future<OrderWriteOutcome> updateOrderIf(String? orderId, {required bool Function(Map<String, dynamic>? stored) allowed, required Map<String, dynamic> fields}) async {
    if ((orderId ?? '').trim().isEmpty || fields.isEmpty) return OrderWriteOutcome.failure();
    try {
      final DocumentReference<Map<String, dynamic>> ref = fireStore.collection(CollectionName.vendorOrders).doc(orderId!.trim());
      return await fireStore.runTransaction<OrderWriteOutcome>((transaction) async {
        final DocumentSnapshot<Map<String, dynamic>> snapshot = await transaction.get(ref);
        final Map<String, dynamic>? stored = snapshot.exists ? snapshot.data() : null;
        if (stored == null || !allowed(stored)) return OrderWriteOutcome.refused(stored);
        transaction.update(ref, fields);
        return OrderWriteOutcome.written(stored);
      });
    } catch (e, s) {
      log("updateOrderIf $orderId failed: $e", stackTrace: s);
      return OrderWriteOutcome.failure();
    }
  }

  /// What an order has credited the store so far, net of earlier reversals,
  /// from its vendor rows in `wallet`: `payment_method` 'Wallet' is the order
  /// amount and 'tax' the tax, as both panels write them.
  static Future<({double orderAmount, double tax, double total})> netVendorCreditForOrder(String orderId) async {
    final snapshot = await fireStore.collection(CollectionName.wallet).where('order_id', isEqualTo: orderId).get();
    double orderAmount = 0;
    double tax = 0;
    for (final doc in snapshot.docs) {
      final data = doc.data();
      if (data['transactionUser'] != 'vendor') continue;
      final double amount = double.tryParse(data['amount']?.toString() ?? '') ?? 0;
      final double signed = data['isTopUp'] == true ? amount : -amount;
      if (data['payment_method'] == 'Wallet') {
        orderAmount += signed;
      } else if (data['payment_method'] == 'tax') {
        tax += signed;
      }
    }
    orderAmount = orderAmount < 0 ? 0 : orderAmount;
    tax = tax < 0 ? 0 : tax;
    return (orderAmount: orderAmount, tax: tax, total: orderAmount + tax);
  }

  /// Refunds the customer of a prepaid [orderModel] the store rejected or
  /// cancelled, by the panels' rule ([CustomerRefund]): what they paid from the
  /// wallet, else the order's bill; nothing for cash on delivery, and nothing
  /// when the order is already refunded (by a panel, an older build or a
  /// second tap). The `refund_{orderId}` row and the new `wallet_amount` are
  /// written in ONE transaction, which re-reads that row first. Returns the
  /// amount refunded, 0 when nothing was due.
  static Future<double> refundCustomerForOrder(OrderModel orderModel) async {
    final String orderId = orderModel.id?.toString() ?? '';
    final String customerId = (orderModel.author?.id ?? orderModel.authorID ?? '').toString();
    if (orderId.isEmpty || customerId.isEmpty || !CustomerRefund.appliesTo(orderModel.paymentMethod)) return 0;

    final snapshot = await fireStore.collection(CollectionName.wallet).where('order_id', isEqualTo: orderId).get();
    final List<(String, Map<String, dynamic>)> rows = [for (final doc in snapshot.docs) (doc.id, doc.data())];
    if (CustomerRefund.alreadyRefunded(rows, customerId: customerId, orderId: orderId)) return 0;
    final int decimals = RegionService.currencyForOrder(orderModel.regionId)?.decimalDigits ?? 2;
    final double amount = CustomerRefund.amountFor(order: orderModel, paidFromWallet: CustomerRefund.paidFromWallet(rows, customerId: customerId), decimals: decimals);
    if (amount <= 0) return 0;

    final DocumentReference<Map<String, dynamic>> refundRef = fireStore.collection(CollectionName.wallet).doc(CustomerRefund.rowId(orderId));
    final DocumentReference<Map<String, dynamic>> userRef = fireStore.collection(CollectionName.users).doc(customerId);
    return fireStore.runTransaction<double>((transaction) async {
      final DocumentSnapshot<Map<String, dynamic>> refundSnap = await transaction.get(refundRef);
      if (CustomerRefund.isRefundRow(refundSnap.id, refundSnap.data(), customerId: customerId, orderId: orderId)) return 0;
      final DocumentSnapshot<Map<String, dynamic>> userSnap = await transaction.get(userRef);
      if (!userSnap.exists) throw StateError('customer $customerId not found');
      transaction.update(userRef, {'wallet_amount': CustomerRefund.newBalance(userSnap.data()?['wallet_amount'], amount)});
      transaction.set(refundRef, CustomerRefund.row(orderId: orderId, customerId: customerId, amount: amount, date: Timestamp.now()));
      return amount;
    });
  }

  /// Takes back exactly what [orderModel] credited the store — read from its
  /// own `wallet` rows via [netVendorCreditForOrder], never recomputed — when
  /// the order is refunded, cancelled or rejected.
  ///
  /// An order that was never credited (rejected before it was accepted, or
  /// completed by a driver on a build that did not yet credit the store) has a
  /// net credit of 0 and is **not** debited. Reversing twice is also a no-op:
  /// the second call reads the credit net of the first reversal.
  static Future<void> reverseVendorCreditForOrder(OrderModel orderModel) async {
    final String orderId = orderModel.id?.toString() ?? '';
    if (orderId.isEmpty) return;
    final credited = await netVendorCreditForOrder(orderId);
    if (credited.total <= 0) return;
    final String vendorOwnerId = (orderModel.vendor?.author ?? getCurrentUid()).toString();

    WalletTransactionModel historyTaxModel = WalletTransactionModel(
      amount: credited.tax,
      id: const Uuid().v4(),
      orderId: orderId,
      userId: vendorOwnerId,
      date: Timestamp.now(),
      isTopup: false,
      paymentMethod: "tax",
      paymentStatus: "success",
      note: "Order tax refunded to customer",
      transactionUser: "vendor",
    );
    WalletTransactionModel historyModel = WalletTransactionModel(
      amount: credited.orderAmount,
      id: const Uuid().v4(),
      orderId: orderId,
      userId: vendorOwnerId,
      date: Timestamp.now(),
      isTopup: false,
      paymentMethod: "Wallet",
      paymentStatus: "success",
      note: "Order amount refunded to customer",
      transactionUser: "vendor",
    );
    await fireStore.collection(CollectionName.wallet).doc(historyTaxModel.id).set(historyTaxModel.toJson());
    await fireStore.collection(CollectionName.wallet).doc(historyModel.id).set(historyModel.toJson());

    // Debit the store that took the order and its owner (not the logged-in
    // user, who may be an employee).
    await adjustVendorWallet(amount: -credited.total, vendorId: (orderModel.vendorID ?? orderModel.vendor?.id).toString(), ownerId: vendorOwnerId);
  }

  /// Step 1 of [StoreCreditOnce]: any credit row of the order, including one
  /// an older build wrote under a random id.
  static Future<bool> _isOrderAlreadyCredited(String orderId) async {
    final snapshot = await fireStore.collection(CollectionName.wallet).where('order_id', isEqualTo: orderId).get();
    return StoreCreditOnce.anyCreditRow(snapshot.docs.map((doc) => doc.data()));
  }

  /// What [restaurantVendorWalletSet] credits a store for an order, and the
  /// admin commission embedded in the item prices. The single source of the
  /// credit formula: the Wallet screen's Commissions tab uses it too, so the
  /// two can never disagree. Pure - reads the order and the current section.
  static ({
    double subTotal,
    double couponAmount,
    double specialDiscountAmount,
    double packagingCharge,
    double totalTaxAmount,
    double basePrice,
    bool commissionApplied,
    double adminCommissionPercent,
    double commissionAmount,
    double productServiceBase,
  })
  vendorOrderCredit(OrderModel orderModel) {
    double subTotal = 0.0;
    double specialDiscountAmount = 0.0;
    double couponAmount = 0.0;
    double productTaxAmount = 0.0;
    double orderTaxAmount = 0.0;
    double packagingTaxAmount = 0.0;
    double totalTaxAmount = 0.0;
    double packagingCharge = 0.0;

    /// ---------------- SUBTOTAL ----------------
    for (var element in orderModel.products!) {
      final double price = element.unitPrice;

      final double qty = double.parse(element.quantity.toString());

      subTotal += (price * qty) + element.addonsTotal;
    }

    /// ---------------- DISCOUNTS ----------------
    couponAmount = double.parse(orderModel.discount.toString());

    if (orderModel.specialDiscount != null && orderModel.specialDiscount!['special_discount'] != null) {
      specialDiscountAmount = double.parse(orderModel.specialDiscount!['special_discount'].toString());
    }

    final double totalDiscount = couponAmount + specialDiscountAmount;

    /// ---------------- DISCOUNT RATIO ----------------
    double discountRatio = 0.0;
    if (subTotal > 0 && totalDiscount > 0) {
      discountRatio = totalDiscount / subTotal;
    }

    /// ---------------- PRODUCT TAX (AFTER DISCOUNT) ----------------
    if (orderModel.taxScope == "product") {
      for (var element in orderModel.products!) {
        final double price = element.unitPrice;

        final double qty = double.parse(element.quantity.toString());

        final double itemAmount = (price * qty) + element.addonsTotal;

        final double discountedItemAmount = itemAmount - (itemAmount * discountRatio);

        for (var taxElement in element.taxSetting!) {
          if (taxElement.type == "fix") {
            productTaxAmount += Constant.calculateTax(amount: discountedItemAmount.toString(), taxModel: taxElement) * qty;
          } else {
            productTaxAmount += Constant.calculateTax(amount: discountedItemAmount.toString(), taxModel: taxElement);
          }
        }
      }
    }

    /// ---------------- ORDER LEVEL TAX ----------------
    if (orderModel.taxScope == "order") {
      for (var taxElement in orderModel.taxSetting ?? []) {
        orderTaxAmount += Constant.calculateTax(amount: (subTotal - totalDiscount).toString(), taxModel: taxElement);
      }
    }

    packagingCharge = orderModel.packagingChargeEnable == true ? double.parse(orderModel.vendor!.packagingCharge.toString()) : 0.0;

    /// ---------------- PACKAGING TAX ----------------
    if (packagingCharge > 0) {
      for (var taxElement in orderModel.packagingTax ?? []) {
        packagingTaxAmount += Constant.calculateTax(amount: packagingCharge.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- TOTAL TAX ----------------
    totalTaxAmount = productTaxAmount + orderTaxAmount + packagingTaxAmount;

    double basePrice;
    final adminCommission = double.tryParse(orderModel.adminCommission ?? '0') ?? 0.0;

    if (Constant.selectedSection?.adminCommision?.isEnabled == true) {
      basePrice = (subTotal / (1 + (adminCommission / 100))) - couponAmount - specialDiscountAmount + double.parse(orderModel.vendor?.packagingCharge ?? '0.0');
    } else {
      basePrice = subTotal - couponAmount - specialDiscountAmount + double.parse(orderModel.vendor?.packagingCharge ?? '0.0');
    }

    final bool commissionApplied = Constant.selectedSection?.adminCommision?.isEnabled == true;
    return (
      subTotal: subTotal,
      couponAmount: couponAmount,
      specialDiscountAmount: specialDiscountAmount,
      packagingCharge: packagingCharge,
      totalTaxAmount: totalTaxAmount,
      basePrice: basePrice,
      commissionApplied: commissionApplied,
      adminCommissionPercent: commissionApplied ? adminCommission : 0.0,
      // The part of the item subtotal the base price leaves out: the commission.
      commissionAmount: commissionApplied ? subTotal - (subTotal / (1 + (adminCommission / 100))) : 0.0,
      productServiceBase: ProductServiceCommission.storeBase(subTotal: subTotal, discount: couponAmount + specialDiscountAmount, adminCommission: commissionApplied ? adminCommission : 0),
    );
  }

  /// Credits the store for [orderModel] - once per order, whichever of the
  /// Store app (accept, self-delivery assign, shipped, completed) and the
  /// Driver app (delivery completed) gets there first. The rule is
  /// [StoreCreditOnce], shared with the Driver app's `VendorWalletService`:
  /// the two `wallet` rows have deterministic ids and are written in ONE
  /// transaction with the owner's and the store's `wallet_amount` and the
  /// order's `vendorCredited`, after reading the credit row and the order. The
  /// store and its delivery man completing the same order at the same moment
  /// can no longer both pay it. Amounts, rows and wallets are the same as
  /// before: the order amount and its tax, to the owner `vendor.author` and to
  /// the store that took the order, less the Admin Product & Service Commission
  /// ([ProductServiceCommission]), whose row goes in the same transaction.
  ///
  /// Never throws - the caller already wrote the order, and a throw here
  /// aborted its notifications half-way. Returns true when it credited now.
  static Future<bool> restaurantVendorWalletSet(OrderModel orderModel) async {
    final String orderId = (orderModel.id ?? '').toString();
    // The store owner the credit belongs to. `orderModel.vendor!.author` threw
    // for an order whose embedded store snapshot is missing, and the throw
    // aborted the rest of the caller (the customer's notification, the driver's
    // notification) half-way through.
    final String ownerId = (orderModel.vendor?.author ?? '').toString();
    final String storeId = (orderModel.vendorID ?? orderModel.vendor?.id ?? '').toString();
    if (orderId.isEmpty) {
      log("restaurantVendorWalletSet: order without an id, nothing credited");
      return false;
    }
    if (ownerId.isEmpty) {
      log("restaurantVendorWalletSet: order $orderId carries no store owner, nothing credited");
      return false;
    }
    num parse(dynamic value) => num.tryParse(value?.toString() ?? '') ?? 0;
    try {
      // Credit each order once. Takeaway orders reached this twice - on Accept
      // and again on Delivered - paying the store double. A vendor credit row
      // in `wallet` (payment_method 'Wallet', isTopUp), whatever its id, marks
      // it as already done.
      if (await _isOrderAlreadyCredited(orderId)) {
        log("restaurantVendorWalletSet: order $orderId already credited, skipping");
        return false;
      }
      final credit = vendorOrderCredit(orderModel);
      final double basePrice = credit.basePrice;
      final double totalTaxAmount = credit.totalTaxAmount;

      final Map<String, dynamic> creditRow = WalletTransactionModel(
        amount: basePrice,
        id: StoreCreditOnce.creditRowId(orderId),
        orderId: orderId,
        userId: ownerId,
        date: Timestamp.now(),
        isTopup: true,
        note: "Order Amount credited",
        paymentMethod: "Wallet",
        paymentStatus: "success",
        transactionUser: "vendor",
      ).toJson();
      final Map<String, dynamic> taxRow = WalletTransactionModel(
        amount: totalTaxAmount,
        id: StoreCreditOnce.taxRowId(orderId),
        orderId: orderId,
        userId: ownerId,
        date: Timestamp.now(),
        isTopup: true,
        note: "Order Tax credited",
        paymentMethod: "tax",
        paymentStatus: "success",
        transactionUser: "vendor",
      ).toJson();
      log("restaurantVendorWalletSet :: $creditRow / $taxRow");

      final orderRef = fireStore.collection(CollectionName.vendorOrders).doc(orderId);
      final creditRef = fireStore.collection(CollectionName.wallet).doc(StoreCreditOnce.creditRowId(orderId));
      final taxRef = fireStore.collection(CollectionName.wallet).doc(StoreCreditOnce.taxRowId(orderId));
      final userRef = fireStore.collection(CollectionName.users).doc(ownerId);
      final storeRef = storeId.isEmpty ? null : fireStore.collection(CollectionName.vendors).doc(storeId);
      num? ownerTotal;
      final bool credited = await fireStore.runTransaction<bool>((transaction) async {
        ownerTotal = null;
        // All reads first, as Firestore requires.
        final orderSnap = await transaction.get(orderRef);
        final creditSnap = await transaction.get(creditRef);
        if (StoreCreditOnce.alreadyCredited(creditRowExists: creditSnap.exists, order: orderSnap.data())) return false;
        final userSnap = await transaction.get(userRef);
        final storeSnap = storeRef == null ? null : await transaction.get(storeRef);
        final Map<String, dynamic>? order = orderSnap.data();
        // What the order's rule comes to on what it credits; nothing when a
        // panel took it already, or the order records no rule.
        final double productServiceCommission = ProductServiceCommission.dueOn(order, base: credit.productServiceBase, items: ProductServiceCommission.storeItems(order));
        final num amount = basePrice + totalTaxAmount - productServiceCommission;

        transaction.set(creditRef, creditRow);
        transaction.set(taxRef, taxRow);
        if (productServiceCommission > 0) {
          transaction.set(
            fireStore.collection(CollectionName.wallet).doc(ProductServiceCommission.walletRowId(orderId)),
            ProductServiceCommission.walletRow(orderId: orderId, userId: ownerId, amount: productServiceCommission, transactionUser: 'vendor', date: Timestamp.now()),
          );
        }
        if (userSnap.exists) {
          ownerTotal = parse(userSnap.data()?['wallet_amount']) + amount;
          transaction.update(userRef, {'wallet_amount': ownerTotal});
        }
        if (storeRef != null && storeSnap != null && storeSnap.exists) {
          transaction.update(storeRef, {'wallet_amount': parse(storeSnap.data()?['wallet_amount']) + amount});
        }
        if (orderSnap.exists) {
          transaction.update(orderRef, {
            StoreCreditOnce.orderFlag: true,
            if (productServiceCommission > 0) ProductServiceCommission.amountField: productServiceCommission,
          });
        }
        return true;
      });
      if (!credited) {
        log("restaurantVendorWalletSet: order $orderId was credited meanwhile, skipping");
      } else if (ownerTotal != null && Constant.userModel?.id == ownerId) {
        // Keep the signed-in owner's copy in step, as adjustVendorWallet does.
        Constant.userModel!.walletAmount = ownerTotal;
      }
      return credited;
    } catch (e, s) {
      log("restaurantVendorWalletSet failed for $orderId: $e", stackTrace: s);
      return false;
    }
  }

  static Future<RatingModel?> getOrderReviewsByID(String orderId, String productID) async {
    RatingModel? ratingModel;

    await fireStore
        .collection(CollectionName.foodsReview)
        .where('orderid', isEqualTo: orderId)
        .where('productId', isEqualTo: productID)
        .get()
        .then((value) {
          print("======>");
          print(value.docs.length);
          if (value.docs.isNotEmpty) {
            ratingModel = RatingModel.fromJson(value.docs.first.data());
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return ratingModel;
  }

  static Future<List<ProductModel>?> getProduct() async {
    List<ProductModel> productList = [];
    await fireStore
        .collection(CollectionName.vendorProducts)
        .where('vendorID', isEqualTo: Constant.userModel!.vendorID)
        .orderBy('createdAt', descending: false)
        .get()
        .then((value) {
          for (var element in value.docs) {
            ProductModel productModel = ProductModel.fromJson(element.data());
            productList.add(productModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return productList;
  }

  static Future<List<AdvertisementModel>?> getAdvertisement() async {
    List<AdvertisementModel> advertisementList = [];
    await fireStore
        .collection(CollectionName.advertisements)
        .where('vendorId', isEqualTo: Constant.userModel!.vendorID)
        .orderBy('createdAt', descending: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            AdvertisementModel advertisementModel = AdvertisementModel.fromJson(element.data());
            advertisementList.add(advertisementModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return advertisementList;
  }

  static Future<AdvertisementModel> getAdvertisementById({required String advertisementId}) async {
    AdvertisementModel advertisementdata = AdvertisementModel();
    await fireStore
        .collection(CollectionName.advertisements)
        .doc(advertisementId)
        .get()
        .then((value) {
          AdvertisementModel advertisementModel = AdvertisementModel.fromJson(value.data() as Map<String, dynamic>);
          advertisementdata = advertisementModel;
        })
        .catchError((error) {
          log(error.toString());
        });
    return advertisementdata;
  }

  static Future<bool> updateProduct(ProductModel productModel) async {
    bool isUpdate = false;
    await fireStore
        .collection(CollectionName.vendorProducts)
        .doc(productModel.id)
        .setKnownFields(productModel.toJson())
        .whenComplete(() {
          isUpdate = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isUpdate = false;
        });
    return isUpdate;
  }

  /// Point 58: deletes the product (`vendor_products/{id}`) and then, in the
  /// background, the images the app uploaded for it ([deleteOwnProductImages]).
  /// False when the product could not be deleted - the old `whenComplete`
  /// reported success even then.
  static Future<bool> deleteProduct(ProductModel productModel) async {
    final String productId = (productModel.id ?? '').trim();
    if (productId.isEmpty) return false;
    try {
      await fireStore.collection(CollectionName.vendorProducts).doc(productId).delete();
    } catch (e) {
      log("deleteProduct $productId failed: $e");
      return false;
    }
    unawaited(deleteOwnProductImages(productModel));
    return true;
  }

  /// Deletes from Firebase Storage the photos of the (already deleted)
  /// [product] that this app uploaded for it ([ProductImageCleanup]): under
  /// the upload folder of the signed-in user or the store's owner, and used by
  /// nothing else - no other product of the owner's stores, no store photo,
  /// no profile picture, no other product or admin catalogue item with the
  /// same URL. If any of that cannot be read, nothing is deleted; a failed
  /// deletion is only logged. Never throws.
  static Future<void> deleteOwnProductImages(ProductModel product) async {
    try {
      final String productId = (product.id ?? '').trim();
      final String storeId = (product.vendorID ?? '').trim();
      final String currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
      Map<String, dynamic>? store;
      if (storeId.isNotEmpty) {
        store = (await fireStore.collection(CollectionName.vendors).doc(storeId).get()).data();
      }
      final String ownerId = (store?['author'] ?? Constant.userModel?.id ?? '').toString().trim();
      final List<String> candidates = ProductImageCleanup.ownUploads(photo: product.photo, photos: product.photos, uploaderIds: [currentUid, ownerId]);
      if (candidates.isEmpty) return;

      // Everything that may still show one of them.
      final List<Object?> stillUsed = [];
      final Set<String> storeIds = {if (storeId.isNotEmpty) storeId};
      if (store != null) stillUsed.add(store);
      if (ownerId.isNotEmpty) {
        final stores = await fireStore.collection(CollectionName.vendors).where('author', isEqualTo: ownerId).get();
        for (final doc in stores.docs) {
          storeIds.add(doc.id);
          stillUsed.add(doc.data());
        }
      }
      for (final String id in storeIds) {
        final products = await fireStore.collection(CollectionName.vendorProducts).where('vendorID', isEqualTo: id).get();
        for (final doc in products.docs) {
          if (doc.id != productId) stillUsed.add(doc.data());
        }
      }
      for (final String uid in {currentUid, ownerId}) {
        if (uid.isEmpty) continue;
        final user = await fireStore.collection(CollectionName.users).doc(uid).get();
        stillUsed.add(user.data()?['profilePictureURL']);
      }
      // The same URL anywhere else: an import into another store, the admin
      // catalogue.
      for (final String url in candidates) {
        for (final String collection in [CollectionName.vendorProducts, CollectionName.adminProducts]) {
          final byPhoto = await fireStore.collection(collection).where('photo', isEqualTo: url).limit(2).get();
          final byPhotos = await fireStore.collection(collection).where('photos', arrayContains: url).limit(2).get();
          if ([...byPhoto.docs, ...byPhotos.docs].any((doc) => collection != CollectionName.vendorProducts || doc.id != productId)) stillUsed.add(url);
        }
      }

      final List<String> deletable = ProductImageCleanup.deletable(candidates, ProductImageCleanup.storageUrlsIn(stillUsed));
      for (final String url in deletable) {
        try {
          await FirebaseStorage.instance.refFromURL(url).delete();
        } catch (e) {
          log("Deleting image of product $productId failed (kept): $e");
        }
      }
    } catch (e) {
      log("Images of product ${product.id} kept: could not check where they are used: $e");
    }
  }

  static Future<List<WalletTransactionModel>?> getWalletTransaction() async {
    List<WalletTransactionModel> walletTransactionList = [];
    await fireStore
        .collection(CollectionName.wallet)
        .where('user_id', isEqualTo: FireStoreUtils.getCurrentUid())
        .orderBy('date', descending: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            WalletTransactionModel walletTransactionModel = WalletTransactionModel.fromJson(element.data());
            walletTransactionList.add(walletTransactionModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return walletTransactionList;
  }

  static Future<List<SectionModel>> getSection() async {
    List<SectionModel> walletTransactionList = [];
    await fireStore
        .collection(CollectionName.sections)
        .where('isActive', isEqualTo: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            SectionModel sectionModel = SectionModel.fromJson(element.data());
            walletTransactionList.add(sectionModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return walletTransactionList;
  }

  static Future<List<WalletTransactionModel>?> getFilterWalletTransaction(Timestamp startTime, Timestamp endTime) async {
    List<WalletTransactionModel> walletTransactionList = [];
    await fireStore
        .collection(CollectionName.wallet)
        .where('user_id', isEqualTo: FireStoreUtils.getCurrentUid())
        .where('date', isGreaterThanOrEqualTo: startTime)
        .where('date', isLessThanOrEqualTo: endTime)
        .orderBy('date', descending: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            WalletTransactionModel walletTransactionModel = WalletTransactionModel.fromJson(element.data());
            walletTransactionList.add(walletTransactionModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return walletTransactionList;
  }

  static Future<List<WithdrawalModel>?> getWithdrawHistory() async {
    List<WithdrawalModel> walletTransactionList = [];
    await fireStore
        .collection(CollectionName.payouts)
        .where('vendorID', isEqualTo: Constant.userModel!.vendorID.toString())
        .orderBy('paidDate', descending: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            WithdrawalModel walletTransactionModel = WithdrawalModel.fromJson(element.data());
            walletTransactionList.add(walletTransactionModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return walletTransactionList;
  }

  static Future getPaymentSettingsData() async {
    await fireStore.collection(CollectionName.settings).doc("payFastSettings").get().then((value) async {
      if (value.exists) {
        PayFastModel payFastModel = PayFastModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.payFastSettings, jsonEncode(payFastModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("MercadoPago").get().then((value) async {
      if (value.exists) {
        MercadoPagoModel mercadoPagoModel = MercadoPagoModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.mercadoPago, jsonEncode(mercadoPagoModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("paypalSettings").get().then((value) async {
      if (value.exists) {
        PayPalModel payPalModel = PayPalModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.paypalSettings, jsonEncode(payPalModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("stripeSettings").get().then((value) async {
      if (value.exists) {
        StripeModel stripeModel = StripeModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.stripeSettings, jsonEncode(stripeModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("flutterWave").get().then((value) async {
      if (value.exists) {
        FlutterWaveModel flutterWaveModel = FlutterWaveModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.flutterWave, jsonEncode(flutterWaveModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("payStack").get().then((value) async {
      if (value.exists) {
        PayStackModel payStackModel = PayStackModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.payStack, jsonEncode(payStackModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("PaytmSettings").get().then((value) async {
      if (value.exists) {
        PaytmModel paytmModel = PaytmModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.paytmSettings, jsonEncode(paytmModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("walletSettings").get().then((value) async {
      if (value.exists) {
        WalletSettingModel walletSettingModel = WalletSettingModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.walletSettings, jsonEncode(walletSettingModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("razorpaySettings").get().then((value) async {
      if (value.exists) {
        RazorPayModel razorPayModel = RazorPayModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.razorpaySettings, jsonEncode(razorPayModel.toJson()));
      }
    });
    await fireStore.collection(CollectionName.settings).doc("CODSettings").get().then((value) async {
      if (value.exists) {
        CodSettingModel codSettingModel = CodSettingModel.fromJson(value.data()!);
        await Preferences.setString(Preferences.codSettings, jsonEncode(codSettingModel.toJson()));
      }
    });

    await fireStore.collection(CollectionName.settings).doc("midtrans_settings").get().then((value) async {
      if (value.exists) {
        MidTrans midTrans = MidTrans.fromJson(value.data()!);
        await Preferences.setString(Preferences.midTransSettings, jsonEncode(midTrans.toJson()));
      }
    });

    await fireStore.collection(CollectionName.settings).doc("orange_money_settings").get().then((value) async {
      if (value.exists) {
        OrangeMoney orangeMoney = OrangeMoney.fromJson(value.data()!);
        await Preferences.setString(Preferences.orangeMoneySettings, jsonEncode(orangeMoney.toJson()));
      }
    });

    await fireStore.collection(CollectionName.settings).doc("xendit_settings").get().then((value) async {
      if (value.exists) {
        Xendit xendit = Xendit.fromJson(value.data()!);
        await Preferences.setString(Preferences.xenditSettings, jsonEncode(xendit.toJson()));
      }
    });

    // The hosted gateways (HostedGateways): their settings with their keys,
    // like the other gateways (JSON-safe fields only; regionIds kept by
    // RegionService). A document removed by the admin removes the gateway
    // (nothing stale kept), and one that cannot be read is not offered (the
    // others still load).
    for (final HostedGateway g in HostedGateways.all) {
      Map<String, dynamic>? data;
      try {
        final value = await fireStore.collection(CollectionName.settings).doc(g.settingsDoc).get();
        data = value.exists ? value.data() : null;
      } catch (e) {
        log("getPaymentSettingsData ${g.settingsDoc}: $e");
      }
      RegionService.rememberGatewayRegions(g.prefsKey, data?['regionIds']);
      await Preferences.setString(g.prefsKey, data == null ? '' : jsonEncode(HostedGatewaySettings.fromJson(data, doc: g.settingsDoc).toJson()));
    }
  }

  static Future<VendorModel?> getVendorById(String vendorId) async {
    VendorModel? vendorModel;
    try {
      if (vendorId.isNotEmpty) {
        await fireStore.collection(CollectionName.vendors).doc(vendorId).get().then((value) {
          if (value.exists) {
            vendorModel = VendorModel.fromJson(value.data()!);
          }
        });
      }
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return vendorModel;
  }

  static Future<SectionModel?> getSectionById(String sectionId) async {
    SectionModel? sectionModel;
    try {
      await fireStore.collection(CollectionName.sections).doc(sectionId).get().then((value) {
        if (value.exists) {
          sectionModel = SectionModel.fromJson(value.data()!);
        }
      });
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return sectionModel;
  }

  /// Bug point 60: `sections/{sectionId}.is_delivery_charge_customization`,
  /// read fresh (server first) when the Add / Edit Product screen opens. Null
  /// when the id is blank, the document is missing or cannot be read, so a
  /// failed read is never mistaken for "off" (which clears the product's
  /// delivery charge on save).
  static Future<bool?> getSectionDeliveryChargeCustomization(String? sectionId) async {
    if (sectionId == null || sectionId.trim().isEmpty) return null;
    try {
      final snapshot = await fireStore.collection(CollectionName.sections).doc(sectionId.trim()).get();
      if (!snapshot.exists) return null;
      return ProductDeliveryCharges.isEnabledForSection(snapshot.data());
    } catch (e, s) {
      log('FireStoreUtils.getSectionDeliveryChargeCustomization $e $s');
      return null;
    }
  }

  static Future<List<VendorCategoryModel>> getVendorCategoryById(String sectionId) async {
    List<VendorCategoryModel> attributeList = [];
    await fireStore.collection(CollectionName.vendorCategories).where('section_id', isEqualTo: sectionId).where('publish', isEqualTo: true).get().then((value) {
      for (var element in value.docs) {
        VendorCategoryModel favouriteModel = VendorCategoryModel.fromJson(element.data());
        attributeList.add(favouriteModel);
      }
    });
    return attributeList;
  }

  static Future<ProductModel?> getProductById(String productId) async {
    ProductModel? vendorCategoryModel;
    try {
      await fireStore.collection(CollectionName.vendorProducts).doc(productId).get().then((value) {
        if (value.exists) {
          vendorCategoryModel = ProductModel.fromJson(value.data()!);
        }
      });
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return vendorCategoryModel;
  }

  static Future<VendorCategoryModel?> getVendorCategoryByCategoryId(String categoryId) async {
    VendorCategoryModel? vendorCategoryModel;
    try {
      await fireStore.collection(CollectionName.vendorCategories).doc(categoryId).get().then((value) {
        if (value.exists) {
          vendorCategoryModel = VendorCategoryModel.fromJson(value.data()!);
        }
      });
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return vendorCategoryModel;
  }

  static Future<ReviewAttributeModel?> getVendorReviewAttribute(String attributeId) async {
    ReviewAttributeModel? vendorCategoryModel;
    try {
      await fireStore.collection(CollectionName.reviewAttributes).doc(attributeId).get().then((value) {
        if (value.exists) {
          vendorCategoryModel = ReviewAttributeModel.fromJson(value.data()!);
        }
      });
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return vendorCategoryModel;
  }

  static Future<List<AttributesModel>?> getAttributes() async {
    List<AttributesModel> attributeList = [];
    await fireStore.collection(CollectionName.vendorAttributes).get().then((value) {
      for (var element in value.docs) {
        AttributesModel favouriteModel = AttributesModel.fromJson(element.data());
        attributeList.add(favouriteModel);
      }
    });
    return attributeList;
  }

  static Future<List<BrandsModel>> getBrands() async {
    List<BrandsModel> attributeList = [];
    await fireStore.collection(CollectionName.brands).get().then((value) {
      for (var element in value.docs) {
        BrandsModel favouriteModel = BrandsModel.fromJson(element.data());
        attributeList.add(favouriteModel);
      }
    });
    return attributeList;
  }

  static Future<DeliveryCharge?> getDeliveryCharge() async {
    DeliveryCharge? deliveryCharge;
    try {
      await fireStore.collection(CollectionName.settings).doc("DeliveryCharge").get().then((value) {
        if (value.exists) {
          deliveryCharge = DeliveryCharge.fromJson(value.data()!);
        }
      });
    } catch (e, s) {
      log('FireStoreUtils.firebaseCreateNewUser $e $s');
      return null;
    }
    return deliveryCharge;
  }

  static Future<List<DineInBookingModel>> getDineInBooking(bool isUpcoming) async {
    List<DineInBookingModel> list = [];

    if (isUpcoming) {
      await fireStore
          .collection(CollectionName.bookedTable)
          .where('vendorID', isEqualTo: Constant.userModel!.vendorID)
          .where('date', isGreaterThan: Timestamp.now())
          .orderBy('date', descending: true)
          .orderBy('createdAt', descending: true)
          .get()
          .then((value) {
            for (var element in value.docs) {
              DineInBookingModel taxModel = DineInBookingModel.fromJson(element.data());
              list.add(taxModel);
            }
          })
          .catchError((error) {
            log(error.toString());
          });
    } else {
      await fireStore
          .collection(CollectionName.bookedTable)
          .where('vendorID', isEqualTo: Constant.userModel!.vendorID)
          .where('date', isLessThan: Timestamp.now())
          .orderBy('date', descending: true)
          .orderBy('createdAt', descending: true)
          .get()
          .then((value) {
            for (var element in value.docs) {
              DineInBookingModel taxModel = DineInBookingModel.fromJson(element.data());
              list.add(taxModel);
            }
          })
          .catchError((error) {
            log(error.toString());
          });
    }

    return list;
  }

  static Future<List<CouponModel>> getAllVendorCoupons(String vendorId) async {
    List<CouponModel> coupon = [];

    await fireStore
        .collection(CollectionName.coupons)
        .where("vendorID", isEqualTo: vendorId)
        .where('expiresAt', isGreaterThanOrEqualTo: Timestamp.now())
        .where("isEnabled", isEqualTo: true)
        .where("isPublic", isEqualTo: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            CouponModel taxModel = CouponModel.fromJson(element.data());
            coupon.add(taxModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return coupon;
  }

  static Future<bool?> setOrder(OrderModel orderModel) async {
    bool isAdded = false;
    await fireStore
        .collection(CollectionName.vendorOrders)
        .doc(orderModel.id)
        .setKnownFields(orderModel.toJson())
        .then((value) {
          isAdded = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isAdded = false;
        });
    return isAdded;
  }

  static Future<bool?> setCoupon(CouponModel orderModel) async {
    bool isAdded = false;
    await fireStore
        .collection(CollectionName.coupons)
        .doc(orderModel.id)
        .setKnownFields(orderModel.toJson())
        .then((value) {
          isAdded = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isAdded = false;
        });
    return isAdded;
  }

  static Future<bool?> deleteCoupon(CouponModel orderModel) async {
    bool isAdded = false;
    await fireStore
        .collection(CollectionName.coupons)
        .doc(orderModel.id)
        .delete()
        .then((value) {
          isAdded = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isAdded = false;
        });
    return isAdded;
  }

  static Future<List<CouponModel>> getOffer(String vendorId) async {
    List<CouponModel> list = [];
    await fireStore.collection(CollectionName.coupons).where("vendorID", isEqualTo: vendorId).orderBy("createdAt", descending: true).get().then((value) {
      for (var element in value.docs) {
        CouponModel taxModel = CouponModel.fromJson(element.data());
        list.add(taxModel);
      }
    });
    return list;
  }

  static Future<List<DocumentModel>> getDocumentList() async {
    List<DocumentModel> documentList = [];
    await fireStore
        .collection(CollectionName.documents)
        .where('type', isEqualTo: "vendor")
        .where('enable', isEqualTo: true)
        .get()
        .then((value) {
          for (var element in value.docs) {
            DocumentModel documentModel = DocumentModel.fromJson(element.data());
            documentList.add(documentModel);
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return documentList;
  }

  static Future<DriverDocumentModel?> getDocumentOfDriver() async {
    DriverDocumentModel? driverDocumentModel;
    await fireStore.collection(CollectionName.documentsVerify).doc(getCurrentUid()).get().then((value) async {
      if (value.exists) {
        driverDocumentModel = DriverDocumentModel.fromJson(value.data()!);
      }
    });
    return driverDocumentModel;
  }

  static Future addRestaurantInbox(InboxModel inboxModel) async {
    return await fireStore.collection("chat_store").doc(inboxModel.orderId).set(inboxModel.toJson()).then((document) {
      return inboxModel;
    });
  }

  static Future addAdminInbox(InboxModel inboxModel) async {
    return await fireStore.collection(CollectionName.chatAdmin).doc(inboxModel.orderId).set(inboxModel.toJson()).then((document) {
      return inboxModel;
    });
  }

  static Future addRestaurantChat(ConversationModel conversationModel) async {
    return await fireStore.collection("chat_store").doc(conversationModel.orderId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson()).then((document) {
      return conversationModel;
    });
  }

  static Future addAdminChat(ConversationModel conversationModel) async {
    return await fireStore.collection(CollectionName.chatAdmin).doc(conversationModel.orderId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson()).then((document) {
      return conversationModel;
    });
  }

  static Future<bool> uploadDriverDocument(Documents documents) async {
    bool isAdded = false;
    DriverDocumentModel driverDocumentModel = DriverDocumentModel();
    List<Documents> documentsList = [];
    await fireStore.collection(CollectionName.documentsVerify).doc(getCurrentUid()).get().then((value) async {
      if (value.exists) {
        DriverDocumentModel newDriverDocumentModel = DriverDocumentModel.fromJson(value.data()!);
        documentsList = newDriverDocumentModel.documents!;
        var contain = newDriverDocumentModel.documents!.where((element) => element.documentId == documents.documentId);
        if (contain.isEmpty) {
          documentsList.add(documents);

          driverDocumentModel.id = getCurrentUid();
          driverDocumentModel.type = "vendor";
          driverDocumentModel.documents = documentsList;
        } else {
          var index = newDriverDocumentModel.documents!.indexWhere((element) => element.documentId == documents.documentId);

          driverDocumentModel.id = getCurrentUid();
          driverDocumentModel.type = "vendor";
          documentsList.removeAt(index);
          documentsList.insert(index, documents);
          driverDocumentModel.documents = documentsList;
          isAdded = false;
        }
      } else {
        documentsList.add(documents);
        driverDocumentModel.id = getCurrentUid();
        driverDocumentModel.type = "vendor";
        driverDocumentModel.documents = documentsList;
      }
    });

    await fireStore
        .collection(CollectionName.documentsVerify)
        .doc(getCurrentUid())
        .set(driverDocumentModel.toJson())
        .then((value) {
          isAdded = true;
        })
        .catchError((error) {
          isAdded = false;
          log(error.toString());
        });

    return isAdded;
  }

  static Future<DeliveryCharge?> getDelivery() async {
    DeliveryCharge? driverDocumentModel;
    await fireStore.collection(CollectionName.settings).doc("DeliveryCharge").get().then((value) async {
      if (value.exists) {
        driverDocumentModel = DeliveryCharge.fromJson(value.data()!);
      }
    });
    return driverDocumentModel;
  }

  /// Creates a store owned by the signed-in user.
  ///
  /// A vendor account may own several stores. [selectAsCurrent] is true for the
  /// first store (it becomes `users.vendorID`, the store the app works on); an
  /// additional store is created with it false, so the owner stays on the store
  /// they are working in until they switch from My Stores - as in the panel.
  static Future<VendorModel> firebaseCreateNewVendor(VendorModel vendor, {bool selectAsCurrent = true}) async {
    DocumentReference documentReference = fireStore.collection(CollectionName.vendors).doc();
    vendor.id = documentReference.id;
    // Set before writing: it used to be assigned after the write, so new stores
    // were saved without the owner's notification token.
    vendor.fcmToken = Constant.userModel!.fcmToken;
    await documentReference.set(vendor.toJson());
    if (selectAsCurrent) {
      Constant.userModel!.vendorID = documentReference.id;
      Constant.vendorAdminCommission = vendor.adminCommission;
      await FireStoreUtils.updateUser(Constant.userModel!);
      // The first store's region is also recorded on the owner, as the panel's
      // sign-up does. It is no longer authoritative - stores may span regions
      // and each store's own regionId is what counts - so an existing value is
      // never overwritten.
      if ((vendor.regionId ?? '').isNotEmpty) {
        final userRef = fireStore.collection(CollectionName.users).doc(Constant.userModel!.id);
        final userDoc = await userRef.get();
        if ((userDoc.data()?['regionId'] ?? '').toString().isEmpty) {
          await userRef.update({'regionId': vendor.regionId});
        }
      }
    }
    return vendor;
  }

  static Future<VendorModel?> updateVendor(VendorModel vendor) async {
    // Never the FCM token: the owner's device keeps `vendors/{id}.fcmToken`
    // current through [saveDeviceFcmToken]. This copy of the store was read
    // when a screen opened, so writing its token back undid a newer one and
    // the store stopped receiving dine-in, chat and "driver accepted" pushes.
    return await fireStore.collection(CollectionName.vendors).doc(vendor.id).setKnownFields(vendor.toJson()..remove('fcmToken')).then((document) {
      Constant.vendorAdminCommission = vendor.adminCommission;
      return vendor;
    });
  }

  /// Deletes the signed-in account: the store's coupons, reviews, products and
  /// store document, then `users/{uid}`, then its Firebase sign-in
  /// ([AccountDeletion] - the caller checks first that the sign-in is recent).
  /// The sign-in goes last: removing it signs the phone out, and the data can
  /// only be deleted while signed in. The `deleteUser` Cloud Function is the
  /// fallback; its answer used to be ignored and the account reported deleted
  /// with its sign-in - and its email - still in place.
  static Future<AccountDeletionOutcome> deleteUser() async {
    final String uid = FireStoreUtils.getCurrentUid();
    try {
      if (Constant.userModel?.vendorID != null && Constant.userModel?.vendorID?.isNotEmpty == true) {
        await fireStore.collection(CollectionName.coupons).where('vendorID', isEqualTo: Constant.userModel!.vendorID).get().then((value) async {
          for (var doc in value.docs) {
            await fireStore.collection(CollectionName.coupons).doc(doc.reference.id).delete();
          }
        });
        await fireStore.collection(CollectionName.foodsReview).where('VendorId', isEqualTo: Constant.userModel!.vendorID).get().then((value) async {
          for (var doc in value.docs) {
            await fireStore.collection(CollectionName.foodsReview).doc(doc.reference.id).delete();
          }
        });

        await fireStore.collection(CollectionName.vendorProducts).where('vendorID', isEqualTo: Constant.userModel?.vendorID).get().then((value) async {
          for (var doc in value.docs) {
            await fireStore.collection(CollectionName.favoriteItem).where('product_id', isEqualTo: doc.reference.id).get().then((value0) async {
              for (var element0 in value0.docs) {
                // Its own reference: `doc(reference.path)` doubled the
                // collection in the path, and the delete always failed.
                await element0.reference.delete();
              }
            });
            await fireStore.collection(CollectionName.vendorProducts).doc(doc.reference.id).delete();
          }
        });

        await fireStore.collection(CollectionName.vendors).doc(Constant.userModel?.vendorID).delete();
      }

      await fireStore.collection(CollectionName.users).doc(uid).delete();
    } catch (e, s) {
      log('FireStoreUtils.deleteUser $e $s');
      return AccountDeletionOutcome.failed;
    }
    final bool signInDeleted = await AccountDeletion.deleteSignIn(fallback: () => deleteAuthUser(uid));
    return signInDeleted ? AccountDeletionOutcome.deleted : AccountDeletionOutcome.signInKept;
  }

  static Future<bool> deleteAuthUser(String uid) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        print("❌ No user is logged in.");
        return false;
      }

      final idToken = await user.getIdToken();
      final projectId = DefaultFirebaseOptions.currentPlatform.projectId;
      final url = Uri.parse('https://us-central1-$projectId.cloudfunctions.net/deleteUser');

      final response = await http.post(
        url,
        headers: {'Authorization': 'Bearer $idToken', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'data': {'uid': uid}, // 👈 matches your Cloud Function structure
        }),
      );

      print("Response [${response.statusCode}]: ${response.body}");

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        return decoded['result']?['success'] == true || decoded['success'] == true;
      } else {
        print("⚠️ Cloud Function failed: ${response.body}");
        return false;
      }
    } catch (e) {
      print("❌ Error deleting driver: $e");
      return false;
    }
  }

  static Future<Url> uploadChatImageToFireStorage(File image, BuildContext context) async {
    ShowToastDialog.showLoader("Please wait");
    var uniqueID = const Uuid().v4();
    Reference upload = FirebaseStorage.instance.ref().child('images/$uniqueID.png');
    UploadTask uploadTask = upload.putFile(image);
    var storageRef = (await uploadTask.whenComplete(() {})).ref;
    var downloadUrl = await storageRef.getDownloadURL();
    var metaData = await storageRef.getMetadata();
    ShowToastDialog.closeLoader();
    return Url(mime: metaData.contentType ?? 'image', url: downloadUrl.toString());
  }

  static Future<ChatVideoContainer?> uploadChatVideoToFireStorage(BuildContext context, File video) async {
    try {
      ShowToastDialog.showLoader("Uploading video...");
      final String uniqueID = const Uuid().v4();
      final Reference videoRef = FirebaseStorage.instance.ref('videos/$uniqueID.mp4');
      final UploadTask uploadTask = videoRef.putFile(video, SettableMetadata(contentType: 'video/mp4'));
      await uploadTask;
      final String videoUrl = await videoRef.getDownloadURL();
      ShowToastDialog.showLoader("Generating thumbnail...");
      File thumbnail = await VideoCompress.getFileThumbnail(
        video.path,
        quality: 75, // 0 - 100
        position: -1, // Get the first frame
      );

      final String thumbnailID = const Uuid().v4();
      final Reference thumbnailRef = FirebaseStorage.instance.ref('thumbnails/$thumbnailID.jpg');
      final UploadTask thumbnailUploadTask = thumbnailRef.putData(thumbnail.readAsBytesSync(), SettableMetadata(contentType: 'image/jpeg'));
      await thumbnailUploadTask;
      final String thumbnailUrl = await thumbnailRef.getDownloadURL();
      var metaData = await thumbnailRef.getMetadata();
      ShowToastDialog.closeLoader();

      return ChatVideoContainer(
        videoUrl: Url(url: videoUrl.toString(), mime: metaData.contentType ?? 'video'),
        thumbnailUrl: thumbnailUrl,
      );
    } catch (e) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Error: ${e.toString()}");
      return null;
    }
  }

  static Future<String> uploadImageOfStory(File image, BuildContext context, String extansion) async {
    final data = await image.readAsBytes();
    final mime = lookupMimeType('', headerBytes: data);

    Reference upload = FirebaseStorage.instance.ref().child('Story/images/${image.path.split('/').last}');
    UploadTask uploadTask = upload.putFile(image, SettableMetadata(contentType: mime));
    var storageRef = (await uploadTask.whenComplete(() {})).ref;
    var downloadUrl = await storageRef.getDownloadURL();
    return downloadUrl.toString();
  }

  // static Future<File> _compressVideo(File file) async {
  //   MediaInfo? info = await VideoCompress.compressVideo(file.path, quality: VideoQuality.DefaultQuality, deleteOrigin: false, includeAudio: true, frameRate: 24);
  //   if (info != null) {
  //     File compressedVideo = File(info.path!);
  //     return compressedVideo;
  //   } else {
  //     return file;
  //   }
  // }

  // static Future<String?> uploadVideoStory(File video, BuildContext context) async {
  //   var uniqueID = const Uuid().v4();
  //   Reference upload = FirebaseStorage.instance.ref().child('Story/$uniqueID.mp4');
  //   File compressedVideo = await _compressVideo(video);
  //   SettableMetadata metadata = SettableMetadata(contentType: 'video');
  //   UploadTask uploadTask = upload.putFile(compressedVideo, metadata);
  //   var storageRef = (await uploadTask.whenComplete(() {})).ref;
  //   var downloadUrl = await storageRef.getDownloadURL();
  //   ShowToastDialog.closeLoader();
  //   return downloadUrl.toString();
  // }

  static Future<File> _compressVideo(File file) async {
    MediaInfo? info = await VideoCompress.compressVideo(file.path, quality: VideoQuality.MediumQuality, deleteOrigin: false, includeAudio: true, frameRate: 24);
    return info != null ? File(info.path!) : file;
  }

  static Future<String?> uploadVideoStory(File video, BuildContext context) async {
    try {
      var uniqueID = const Uuid().v4();
      Reference upload = FirebaseStorage.instance.ref().child('Story/$uniqueID.mp4');

      File compressedVideo = await _compressVideo(video);
      SettableMetadata metadata = SettableMetadata(contentType: 'video/mp4');

      UploadTask uploadTask = upload.putFile(compressedVideo, metadata);

      uploadTask.snapshotEvents.listen((TaskSnapshot snapshot) {
        double progress = snapshot.bytesTransferred / snapshot.totalBytes;
        debugPrint("Upload progress: ${(progress * 100).toStringAsFixed(2)}%");
      });

      await uploadTask;
      var downloadUrl = await upload.getDownloadURL();

      // optional: delete temp compressed file
      if (compressedVideo.path != video.path) {
        await compressedVideo.delete();
      }

      return downloadUrl.toString();
    } catch (e) {
      debugPrint("Video upload failed: $e");
      return null;
    }
  }

  static Future<String> uploadVideoThumbnailToFireStorage(File file) async {
    var uniqueID = const Uuid().v4();
    Reference upload = FirebaseStorage.instance.ref().child('thumbnails/$uniqueID.png');
    UploadTask uploadTask = upload.putFile(file);
    var downloadUrl = await (await uploadTask.whenComplete(() {})).ref.getDownloadURL();
    return downloadUrl.toString();
  }

  static Future<StoryModel?> getStory(String vendorId) async {
    DocumentSnapshot<Map<String, dynamic>> userDocument = await fireStore.collection(CollectionName.story).doc(vendorId).get();
    if (userDocument.data() != null && userDocument.exists) {
      return StoryModel.fromJson(userDocument.data()!);
    } else {
      return null;
    }
  }

  static Future<void> addOrUpdateStory(StoryModel storyModel) async {
    try {
      Future.microtask(() async {
        await fireStore.collection(CollectionName.story).doc(storyModel.vendorID).set(storyModel.toJson());
      });
    } catch (e) {
      debugPrint("Error adding/updating story: $e");
    }
  }

  // static Future addOrUpdateStory(StoryModel storyModel) async {
  //   await fireStore.collection(CollectionName.story).doc(storyModel.vendorID).set(storyModel.toJson());
  // }

  static Future removeStory(String vendorId) async {
    await fireStore.collection(CollectionName.story).doc(vendorId).delete();
  }

  /// The owner of the current store (an employee's store belongs to someone else).
  static Future<String?> _currentStoreOwnerId() async {
    if (Constant.userModel?.role != 'employee') return Constant.userModel?.id;
    final VendorModel? vendor = await getVendorById(Constant.userModel!.vendorID!);
    return vendor?.author;
  }

  /// The payout method of the store currently selected.
  ///
  /// Withdrawals are per store, so each store has its own method
  /// (`withdraw_method.vendorID`). A store that has not set one yet falls back
  /// to the account's method from before multi-store - returned as an unsaved
  /// copy for this store, so editing it creates the store's own method and the
  /// shared one is never changed under the owner's other stores.
  static Future<WithdrawMethodModel?> getWithdrawMethod() async {
    final String vendorId = Constant.userModel?.vendorID ?? '';
    if (vendorId.isNotEmpty) {
      final storeMethods = await fireStore.collection(CollectionName.withdrawMethod).where('vendorID', isEqualTo: vendorId).get();
      if (storeMethods.docs.isNotEmpty) {
        return WithdrawMethodModel.fromJson(storeMethods.docs.first.data());
      }
    }

    final String? ownerId = await _currentStoreOwnerId();
    if (ownerId == null || ownerId.isEmpty) return null;
    final accountMethods = await fireStore.collection(CollectionName.withdrawMethod).where("userId", isEqualTo: ownerId).get();
    final legacy = accountMethods.docs.where((doc) => (doc.data()['vendorID'] ?? '').toString().isEmpty).firstOrNull;
    if (legacy == null) return null;
    final WithdrawMethodModel copy = WithdrawMethodModel.fromJson(legacy.data());
    copy.id = null;
    copy.vendorID = vendorId.isEmpty ? null : vendorId;
    return copy;
  }

  static Future<WithdrawMethodModel?> setWithdrawMethod(WithdrawMethodModel withdrawMethodModel) async {
    if (withdrawMethodModel.id == null || withdrawMethodModel.id!.isEmpty) {
      withdrawMethodModel.id = const Uuid().v4();
    }
    withdrawMethodModel.userId = await _currentStoreOwnerId();
    final String vendorId = Constant.userModel?.vendorID ?? '';
    if (vendorId.isNotEmpty) {
      withdrawMethodModel.vendorID = vendorId;
    }
    await fireStore.collection(CollectionName.withdrawMethod).doc(withdrawMethodModel.id).set(withdrawMethodModel.toJson()).then((value) async {});
    return withdrawMethodModel;
  }

  static Future<EmailTemplateModel?> getEmailTemplates(String type) async {
    EmailTemplateModel? emailTemplateModel;
    await fireStore.collection(CollectionName.emailTemplates).where('type', isEqualTo: type).get().then((value) {
      if (value.docs.isNotEmpty) {
        emailTemplateModel = EmailTemplateModel.fromJson(value.docs.first.data());
      }
    });
    return emailTemplateModel;
  }

  static Future<void> sendPayoutMail({required String amount, required String payoutrequestid}) async {
    EmailTemplateModel? emailTemplateModel = await FireStoreUtils.getEmailTemplates(Constant.payoutRequest);

    String body = emailTemplateModel!.subject.toString();
    body = body.replaceAll("{userid}", Constant.userModel!.id.toString());

    String newString = emailTemplateModel.message.toString();
    newString = newString.replaceAll("{username}", Constant.userModel!.fullName());
    newString = newString.replaceAll("{userid}", Constant.userModel!.id.toString());
    newString = newString.replaceAll("{amount}", Constant.amountShow(amount: amount));
    newString = newString.replaceAll("{payoutrequestid}", payoutrequestid.toString());
    newString = newString.replaceAll("{usercontactinfo}", "${Constant.userModel!.email}\n${Constant.userModel!.phoneNumber}");
    await Constant.sendMail(subject: body, isAdmin: emailTemplateModel.isSendToAdmin, body: newString, recipients: [Constant.userModel!.email]);
  }

  static Future<NotificationModel?> getNotificationContent(String type) async {
    NotificationModel? notificationModel;
    await fireStore.collection(CollectionName.dynamicNotification).where('type', isEqualTo: type).get().then((value) {
      print("------>");
      if (value.docs.isNotEmpty) {
        print(value.docs.first.data());

        notificationModel = NotificationModel.fromJson(value.docs.first.data());
      } else {
        notificationModel = NotificationModel(id: "", message: "Notification setup is pending", subject: "setup notification", type: "");
      }
    });
    return notificationModel;
  }

  /// A booking's current status straight from Firestore, or null when it
  /// cannot be read (the caller then goes ahead as before).
  static Future<String?> getDineInBookingStatus(String bookingId) async {
    try {
      final doc = await fireStore.collection(CollectionName.bookedTable).doc(bookingId).get();
      return doc.data()?['status']?.toString();
    } catch (e) {
      log("getDineInBookingStatus failed: $e");
      return null;
    }
  }

  static Future<bool?> setBookedOrder(DineInBookingModel orderModel) async {
    bool isAdded = false;
    await fireStore
        .collection(CollectionName.bookedTable)
        .doc(orderModel.id)
        .setKnownFields(orderModel.toJson())
        .then((value) {
          isAdded = true;
          orderModel.stampCancelledAtOnServer = false;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isAdded = false;
        });
    return isAdded;
  }

  static Future<bool?> setProduct(ProductModel orderModel) async {
    bool isAdded = false;
    await fireStore
        .collection(CollectionName.vendorProducts)
        .doc(orderModel.id)
        .setKnownFields(orderModel.toJson())
        .then((value) {
          isAdded = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isAdded = false;
        });
    return isAdded;
  }

  static Future<String> uploadUserImageToFireStorage(File image, String userID) async {
    Reference upload = FirebaseStorage.instance.ref().child('images/$userID.png');
    UploadTask uploadTask = upload.putFile(image);
    var downloadUrl = await (await uploadTask.whenComplete(() {})).ref.getDownloadURL();
    return downloadUrl.toString();
  }

  static Future<List<SubscriptionPlanModel>> getAllSubscriptionPlans(String sectionId) async {
    List<SubscriptionPlanModel> subscriptionPlanModels = [];
    await fireStore.collection(CollectionName.subscriptionPlans).where("isCommissionPlan", isEqualTo: false).where("sectionId", isEqualTo: sectionId).where('isEnable', isEqualTo: true).get().then((
      value,
    ) async {
      if (value.docs.isNotEmpty) {
        for (var element in value.docs) {
          SubscriptionPlanModel subscriptionPlanModel = SubscriptionPlanModel.fromJson(element.data());
          subscriptionPlanModels.add(subscriptionPlanModel);
        }
      }
    });
    return subscriptionPlanModels;
  }

  static Future<List<SubscriptionPlanModel>> getSubscriptionCommissionPlanById(String sectionId) async {
    List<SubscriptionPlanModel> subscriptionPlanModels = [];
    await fireStore.collection(CollectionName.subscriptionPlans).where("isCommissionPlan", isEqualTo: true).where("sectionId", isEqualTo: sectionId).where('isEnable', isEqualTo: true).get().then((
      value,
    ) async {
      if (value.docs.isNotEmpty) {
        for (var element in value.docs) {
          print(element.data());
          SubscriptionPlanModel subscriptionPlanModel = SubscriptionPlanModel.fromJson(element.data());
          subscriptionPlanModels.add(subscriptionPlanModel);
        }
      }
    });
    return subscriptionPlanModels;
  }

  static Future<bool?> setSubscriptionTransaction(SubscriptionHistoryModel subscriptionPlan) async {
    bool isAdded = false;
    await fireStore
        .collection(CollectionName.subscriptionHistory)
        .doc(subscriptionPlan.id)
        .set(subscriptionPlan.toJson())
        .then((value) {
          isAdded = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isAdded = false;
        });
    return isAdded;
  }

  static Future<List<SubscriptionHistoryModel>> getSubscriptionHistory() async {
    List<SubscriptionHistoryModel> subscriptionHistoryList = [];
    await fireStore.collection(CollectionName.subscriptionHistory).where('user_id', isEqualTo: getCurrentUid()).orderBy('createdAt', descending: true).get().then((value) async {
      if (value.docs.isNotEmpty) {
        for (var element in value.docs) {
          SubscriptionHistoryModel subscriptionHistoryModel = SubscriptionHistoryModel.fromJson(element.data());
          // The platform plan is per store: show this store's purchases, plus
          // ones made before purchases were tied to a store.
          final String currentStore = Constant.userModel?.vendorID ?? '';
          final String rowStore = subscriptionHistoryModel.vendorID ?? '';
          if (rowStore.isEmpty || currentStore.isEmpty || rowStore == currentStore) {
            subscriptionHistoryList.add(subscriptionHistoryModel);
          }
        }
      }
    });
    return subscriptionHistoryList;
  }

  static Future<AdvertisementModel> firebaseCreateAdvertisement(AdvertisementModel model) async {
    await fireStore.collection(CollectionName.advertisements).doc(model.id).set(model.toJson());
    return model;
  }

  static Future<AdvertisementModel> removeAdvertisement(AdvertisementModel model) async {
    await fireStore.collection(CollectionName.advertisements).doc(model.id).delete();
    return model;
  }

  static Future<AdvertisementModel> pauseAndResumeAdvertisement(AdvertisementModel model) async {
    await fireStore.collection(CollectionName.advertisements).doc(model.id).update(model.toJson());
    return model;
  }

  static Future<List<RatingModel>> getOrderReviewsByVenderId({required String venderId}) async {
    List<RatingModel> ratingModelList = [];
    await fireStore
        .collection(CollectionName.foodsReview)
        .where('VendorId', isEqualTo: venderId)
        .get()
        .then((value) {
          print("======>");
          print(value.docs.length);
          if (value.docs.isNotEmpty) {
            for (int i = 0; i < value.docs.length; i++) {
              ratingModelList.add(RatingModel.fromJson(value.docs[i].data()));
            }
          }
        })
        .catchError((error) {
          log(error.toString());
        });
    return ratingModelList;
  }

  /// Every delivery man that belongs to this store, newest first.
  ///
  /// Deliberately an equality-only query with no `orderBy`: the old
  /// `vendorID + role + active + isActive + orderBy(createdAt)` query needed a
  /// composite index and skipped any driver document without a `createdAt`
  /// field. When the index was missing the whole query threw, the error was
  /// swallowed, and the assign dialog opened on an empty list - the "No driver
  /// found" the client reported (#9). Sorting and the availability flags are
  /// applied in memory instead, where nothing can silently fail.
  static Future<List<UserModel>> getStoreDrivers() async {
    List<UserModel> driverList = [];
    try {
      final snapshot = await fireStore
          .collection(CollectionName.users)
          .where('vendorID', isEqualTo: Constant.userModel?.vendorID)
          .where('role', isEqualTo: Constant.userRoleDriver)
          .get();
      for (final doc in snapshot.docs) {
        driverList.add(UserModel.fromJson(doc.data()));
      }
      driverList.sort((a, b) {
        final Timestamp? aAt = a.createdAt;
        final Timestamp? bAt = b.createdAt;
        if (aAt == null && bAt == null) return 0;
        if (aAt == null) return 1;
        if (bAt == null) return -1;
        return bAt.compareTo(aAt);
      });
    } catch (e) {
      log("Error fetching drivers: ${e.toString()}");
    }
    return driverList;
  }

  /// The store's drivers that may take an order right now: the account is
  /// enabled (`active`: the store's switch in the delivery-man list, or the
  /// admin's approval) and the driver is online (`isActive`: the driver's own
  /// online switch in the Driver app, the same flag the dispatch functions
  /// read).
  static Future<List<UserModel>> getAvalibleDrivers() async {
    final List<UserModel> drivers = await getStoreDrivers();
    return drivers.where((driver) => driver.isActive == true && driver.active == true).toList();
  }

  /// Built-in store cancellation reasons, used when
  /// `settings/cancellationReasons` carries no vendor list.
  static const List<String> defaultVendorCancellationReasons = [
    "Item out of stock",
    "Store is closed right now",
    "Too busy to prepare this order",
    "Customer asked to cancel",
    "Address or contact details are wrong",
    "Other",
  ];

  /// Built-in reasons for rejecting a new order.
  static const List<String> defaultVendorRejectionReasons = [
    "Item out of stock",
    "Store closing soon",
    "Too busy",
    "Cannot deliver to this address",
    "Other",
  ];

  /// Built-in reasons for rejecting a dine-in table booking.
  static const List<String> defaultDineInRejectionReasons = [
    "No table available at that time",
    "Store closed at that time",
    "Too busy",
    "Party too large",
    "Other",
  ];

  /// The reason list from `settings/cancellationReasons` — `.vendor`, then
  /// `.store`, then the panels' top-level `reasons` / `list`, each as strings
  /// or `{code, label}` maps — else [defaults] (the cancellation list unless
  /// a caller passes a rejection one). The list always ends with "Other"
  /// (code `other`), which needs free text. See [parseCancelReasons].
  static Future<List<CancelReasonOption>> getVendorCancellationReasons({List<String> defaults = defaultVendorCancellationReasons}) async {
    Map<String, dynamic>? data;
    try {
      final doc = await fireStore.collection(CollectionName.settings).doc('cancellationReasons').get();
      data = doc.data();
    } catch (e) {
      log("getVendorCancellationReasons failed: $e");
    }
    return parseCancelReasons(data, defaults: defaults);
  }

  static Future<List<UserModel>> getAllDrivers() async {
    List<UserModel> driverList = [];
    try {
      await fireStore
          .collection(CollectionName.users)
          .where('vendorID', isEqualTo: Constant.userModel?.vendorID)
          .where('role', isEqualTo: Constant.userRoleDriver)
          .orderBy('createdAt', descending: true)
          .get()
          .then((value) {
            if (value.docs.isNotEmpty) {
              for (int i = 0; i < value.docs.length; i++) {
                driverList.add(UserModel.fromJson(value.docs[i].data()));
              }
            }
          });
    } catch (e) {
      log("Error fetching drivers: ${e.toString()}");
    }
    return driverList;
  }

  static Future<List<ProductModel>?> getAdminProduct(String sectionId) async {
    List<ProductModel> productList = [];
    await fireStore.collection(CollectionName.adminProducts).where('publish', isEqualTo: true).where('sectionId', isEqualTo: sectionId).orderBy('createdAt', descending: true).get().then((value) {
      for (var element in value.docs) {
        ProductModel productModel = ProductModel.fromJson(element.data());
        productList.add(productModel);
      }
    });
    return productList;
  }

  static Future<bool?> setEmployeeRole(EmployeeRoleModel employeeRoleModel) async {
    bool isAdded = false;
    await fireStore
        .collection(CollectionName.vendorEmployeeRoles)
        .doc(employeeRoleModel.id)
        .set(employeeRoleModel.toJson())
        .then((value) {
          isAdded = true;
        })
        .catchError((error) {
          log("Failed to update user: $error");
          isAdded = false;
        });
    return isAdded;
  }

  static Future<List<EmployeeRoleModel>> getAllEmployeeRoles({bool isActive = false}) async {
    try {
      var query = fireStore.collection(CollectionName.vendorEmployeeRoles).where('vendorId', isEqualTo: Constant.userModel?.vendorID);
      if (isActive) {
        query = query.where('isEnable', isEqualTo: true);
      }
      final querySnapshot = await query.get();
      return querySnapshot.docs.map((doc) {
        return EmployeeRoleModel.fromJson(doc.data());
      }).toList();
    } catch (error) {
      log("Failed to get employee roles: $error");
      return [];
    }
  }

  static Future<EmployeeRoleModel?> getEmployeeRoleById(String id) async {
    try {
      final docSnapshot = await fireStore.collection(CollectionName.vendorEmployeeRoles).doc(id).get();
      log("docSnapshot.data() :: ${docSnapshot.data()}");
      if (docSnapshot.exists && docSnapshot.data() != null) {
        return EmployeeRoleModel.fromJson(docSnapshot.data()!);
      }
      return null; // Not found
    } catch (error) {
      log("Failed to get employee role by ID: $error");
      return null;
    }
  }

  static Future<bool> deleteEmployeeRole(String id) async {
    bool isDeleted = false;
    await fireStore
        .collection(CollectionName.vendorEmployeeRoles)
        .doc(id)
        .delete()
        .then((value) {
          isDeleted = true;
        })
        .catchError((error) {
          log("Failed to delete employee role: $error");
          isDeleted = false;
        });
    return isDeleted;
  }

  static Future<List<UserModel>> getAllEmployee() async {
    List<UserModel> employeeList = [];
    try {
      await fireStore
          .collection(CollectionName.users)
          .where('vendorID', isEqualTo: Constant.userModel?.vendorID)
          .where('role', isEqualTo: Constant.userRoleEmployee)
          .orderBy('createdAt', descending: true)
          .get()
          .then((value) {
            log("value.docs.isNotEmpty :: ${value.docs.length}");
            if (value.docs.isNotEmpty) {
              for (int i = 0; i < value.docs.length; i++) {
                employeeList.add(UserModel.fromJson(value.docs[i].data()));
              }
            }
          });
    } catch (e) {
      log("Error fetching drivers: ${e.toString()}");
    }
    return employeeList;
  }

  static StreamSubscription<QuerySnapshot>? orderChatSeenSubscription;

  /// Marks the store side's unread messages of one conversation seen, live,
  /// while the conversation is open (stopped by [stopSeenChatForOrder] when
  /// the chat screen closes).
  ///
  /// The messages are `chat/{orderId}/thread` where [receiverId] (the store
  /// side of the conversation) is the receiver, or - for an admin
  /// conversation - where [senderId] (`admin`) is the sender, and `seen` is
  /// false: exactly what the inbox badge counts ([unreadChatCount]). Equality
  /// filters only: the old `senderId != me && seen == false` query needs a
  /// composite index. The old listener was also never cancelled, so every
  /// conversation opened once kept marking new messages seen in the
  /// background and its inbox badge could never show them.
  static void setSeenChatForOrder({required String orderId, String? receiverId, String? senderId}) {
    stopSeenChatForOrder();
    final String threadId = orderId.trim();
    final String receiver = (receiverId ?? '').trim();
    final String sender = (senderId ?? '').trim();
    if (threadId.isEmpty || (receiver.isEmpty && sender.isEmpty)) return;
    orderChatSeenSubscription = _unreadChatQuery(threadId: threadId, receiverId: receiver, senderId: sender).snapshots().listen(
      (querySnapshot) async {
        if (querySnapshot.docs.isEmpty) return;
        try {
          final WriteBatch batch = fireStore.batch();
          for (final doc in querySnapshot.docs) {
            batch.update(doc.reference, {'seen': true});
          }
          await batch.commit();
        } catch (e) {
          log("marking chat $threadId seen failed: $e");
        }
      },
      onError: (error) {
        log("chat $threadId seen listener: $error");
      },
    );
  }

  /// Stops [setSeenChatForOrder]'s listener (the chat screen closed).
  static void stopSeenChatForOrder() {
    orderChatSeenSubscription?.cancel();
    orderChatSeenSubscription = null;
  }

  /// Unread messages of one conversation for the store side, live, capped at
  /// [ChatUnread.queryLimit] (see `lib/utils/chat_unread.dart`). Pass
  /// [receiverId] (the store side's user id) for a customer / driver
  /// conversation, [senderId] (`admin`) for an admin one.
  static Stream<int> unreadChatCount({required String threadId, String? receiverId, String? senderId}) {
    final String id = threadId.trim();
    final String receiver = (receiverId ?? '').trim();
    final String sender = (senderId ?? '').trim();
    if (id.isEmpty || (receiver.isEmpty && sender.isEmpty)) return Stream<int>.value(0);
    return _unreadChatQuery(threadId: id, receiverId: receiver, senderId: sender).limit(ChatUnread.queryLimit).snapshots().map((snapshot) => snapshot.docs.length);
  }

  /// The store's order conversations with customers, newest first: one inbox
  /// document per order thread, `chat/{orderId}`. [storeChatId] is the
  /// store's chat identity (the owner's uid, also for an employee - see
  /// lib/utils/store_chat.dart): the customer app writes it into
  /// `sender_receiver_id`. Same filters (and index) as before.
  static Query<Map<String, dynamic>> storeOrderInboxQuery(String storeChatId) {
    return fireStore
        .collection(CollectionName.chat)
        .where("sender_receiver_id", arrayContains: storeChatId.trim())
        .where('chatType', isEqualTo: StoreChat.vendorChatType)
        .where('type', isEqualTo: StoreChat.orderChatType)
        .orderBy('createdAt', descending: true);
  }

  static Query<Map<String, dynamic>> _unreadChatQuery({required String threadId, required String receiverId, required String senderId}) {
    Query<Map<String, dynamic>> query = fireStore.collection(CollectionName.chat).doc(threadId).collection("thread");
    if (receiverId.isNotEmpty) query = query.where('receiverId', isEqualTo: receiverId);
    if (senderId.isNotEmpty) query = query.where('senderId', isEqualTo: senderId);
    return query.where('seen', isEqualTo: false);
  }

  // ── Customer Notification Center (.claude/CUSTOMER-NOTIFICATIONS.md §1) ──

  /// A new id for `users/{customerId}/notifications/{id}` (generated locally,
  /// no read).
  static String newCustomerNotificationId(String customerId) =>
      fireStore.collection(CollectionName.users).doc(customerId.trim()).collection(CustomerNotification.collection).doc().id;

  /// Writes the customer's Notification Center entry [id]; false when the
  /// write was refused. Best effort: a failure is logged and never thrown (the
  /// push and the store's action never depend on it).
  static Future<bool> addCustomerNotification({required String customerId, required String id, required Map<String, dynamic> document}) async {
    try {
      await fireStore.collection(CollectionName.users).doc(customerId.trim()).collection(CustomerNotification.collection).doc(id).set(document);
      return true;
    } catch (e) {
      log("customer notification $id for user $customerId not saved: $e");
      return false;
    }
  }

  static Future<InboxModel> addInbox(InboxModel inboxModel) async {
    final collection = fireStore.collection(CollectionName.chat);
    final docId = (inboxModel.senderReceiverId?.contains('admin') == false)
        ? inboxModel.orderId
        : (inboxModel.orderId != null)
        ? inboxModel.orderId
        : inboxModel.senderId;
    await collection.doc(docId).set(inboxModel.toJson());
    return inboxModel;
  }

  static Future<ConversationModel> addChat(ConversationModel conversationModel) async {
    final chatCollection = fireStore.collection(CollectionName.chat);
    final docId = (conversationModel.receiverId?.contains('admin') == false)
        ? conversationModel.orderId
        : (conversationModel.orderId != null)
        ? conversationModel.orderId
        : conversationModel.senderId;
    await chatCollection.doc(docId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson());
    return conversationModel;
  }

  static StreamSubscription<QuerySnapshot>? adminChatSeenSubscription;

  /// Marks admin's messages of the store's Help & Support thread
  /// `chat/{threadId}` seen while it is open. [threadId] is the store's chat
  /// identity (the owner's uid, also for an employee); the signed-in user
  /// when it is not given.
  static void setSeen({String? threadId}) {
    final String id = (threadId ?? '').trim().isNotEmpty ? threadId!.trim() : FireStoreUtils.getCurrentUid();
    stopSeenListener();

    adminChatSeenSubscription = fireStore
        .collection(CollectionName.chat)
        .doc(id)
        .collection("thread")
        .where('senderId', isEqualTo: Constant.adminType)
        .where('seen', isEqualTo: false)
        .snapshots()
        .listen(
          (querySnapshot) async {
            for (final doc in querySnapshot.docs) {
              try {
                await doc.reference.update({'seen': true});
              } catch (e) {
                log(e.toString());
              }
            }
          },
          onError: (error) {
            log(error.toString());
          },
        );
  }

  static void stopSeenListener() {
    adminChatSeenSubscription?.cancel();
    adminChatSeenSubscription = null;
  }
}
