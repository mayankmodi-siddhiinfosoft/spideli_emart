import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart' hide User;
import 'package:firebase_core/firebase_core.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:video_compress/video_compress.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/chat_video_container.dart';
import 'package:spideliprovider/model/conversation_model.dart';
import 'package:spideliprovider/model/coupon_model.dart';
import 'package:spideliprovider/model/email_template_model.dart';
import 'package:spideliprovider/model/inbox_model.dart';
import 'package:spideliprovider/model/notification_model.dart';
import 'package:spideliprovider/model/on_boarding_model.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/payment_model/flutter_wave_model.dart';
import 'package:spideliprovider/model/payment_model/hosted_gateway_settings.dart';
import 'package:spideliprovider/model/payment_model/mercado_pago_model.dart';
import 'package:spideliprovider/model/payment_model/mid_trans.dart';
import 'package:spideliprovider/model/payment_model/orange_money.dart';
import 'package:spideliprovider/model/payment_model/pay_fast_model.dart';
import 'package:spideliprovider/model/payment_model/pay_stack_model.dart';
import 'package:spideliprovider/model/payment_model/paypal_model.dart';
import 'package:spideliprovider/model/payment_model/paytm_model.dart';
import 'package:spideliprovider/model/payment_model/razorpay_model.dart';
import 'package:spideliprovider/model/payment_model/wallet_setting_model.dart';
import 'package:spideliprovider/model/payment_model/xendit.dart';
import 'package:spideliprovider/model/provider_service_model.dart';
import 'package:spideliprovider/model/rating_model.dart';
import 'package:spideliprovider/model/referral_model.dart';
import 'package:spideliprovider/model/sectionModel.dart';
import 'package:spideliprovider/model/stripeSettingData.dart';
import 'package:spideliprovider/model/subscription_history.dart';
import 'package:spideliprovider/model/subscription_plan_model.dart';
import 'package:spideliprovider/model/topupTranHistory.dart';
import 'package:spideliprovider/model/withdrawHistoryModel.dart';
import 'package:spideliprovider/model/withdraw_method_model.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/services/customer_notification.dart';
import 'package:spideliprovider/services/notification_service.dart';
import 'package:spideliprovider/services/push_message.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/utils/account_deletion.dart';
import 'package:spideliprovider/utils/product_service_commission.dart';
import 'package:spideliprovider/utils/provider_credit_reversal.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/booking_response.dart';
import 'package:spideliprovider/utils/login_validation.dart';
import 'package:spideliprovider/utils/worker_removal.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:spideliprovider/model/category_model.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:flutter/material.dart';
import 'package:the_apple_sign_in/the_apple_sign_in.dart' as apple;
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_storage/firebase_storage.dart';

/// Update of an existing document that writes only [data]'s keys (contract
/// lesson 2): a full `set(model.toJson())` would delete every field the model
/// doesn't know, such as the panel's `regionId`. Creates the doc if missing.
extension SetKnownFields on DocumentReference<Map<String, dynamic>> {
  Future<void> setKnownFields(Map<String, dynamic> data) {
    return set(data, SetOptions(mergeFields: data.keys.map((k) => FieldPath([k])).toList()));
  }
}

enum FirebaseEnv { defaultDb, staging }

/// Change this to switch between default / staging
const FirebaseEnv currentEnv = FirebaseEnv.defaultDb;

class FireStoreUtils {
  FireStoreUtils._privateConstructor();

  static final FireStoreUtils instance = FireStoreUtils._privateConstructor();

  static late FirebaseFirestore firestore;

  /// Initialize Firestore with a FirebaseApp and optional databaseId
  void init(FirebaseApp app, {String? databaseId}) {
    firestore = FirebaseFirestore.instanceFor(app: app, databaseId: databaseId);
  }

  static Reference storage = FirebaseStorage.instance.ref();
  static FirebaseMessaging firebaseMessaging = FirebaseMessaging.instance;

  static firebaseSignUpWithEmailAndPassword(String emailAddress, String password, File? image, String firstName, String lastName, String mobile, bool? auto_approve_restaurant) async {
    try {
      auth.UserCredential result = await auth.FirebaseAuth.instance.createUserWithEmailAndPassword(email: emailAddress, password: password);
      String profilePicUrl = '';
      if (image != null) {
        ShowToastDialog.showLoader('Uploading image, Please wait...'.tr);
        profilePicUrl = await uploadUserImageToFireStorage(image, result.user?.uid ?? '');
      }
      User user = User(
          email: emailAddress,
          photos: [],
          lastOnlineTimestamp: Timestamp.now(),
          active: auto_approve_restaurant == true ? true : false,
          phoneNumber: mobile,
          firstName: firstName,
          id: result.user?.uid ?? '',
          lastName: lastName,
          role: USER_ROLE_PROVIDER,
          // Never throws: getToken() used to throw on iOS before the APNs
          // token arrived, which failed the sign-up after the account existed.
          fcmToken: await NotificationService.getToken(),
          createdAt: Timestamp.now(),
          profilePictureURL: profilePicUrl);
      String? errorMessage = await firebaseCreateNewUser(user);
      if (errorMessage == null) {
        return user;
      } else {
        return "Couldn't sign up for firebase, Please try again.".tr;
      }
    } on auth.FirebaseAuthException catch (error) {
      log('$error${error.stackTrace}');
      String message = "Couldn't sign up".tr;
      switch (error.code) {
        case 'email-already-in-use':
          message = 'Email already in use, Please pick another email!'.tr;
          break;
        case 'invalid-email':
          message = 'Enter valid e-mail'.tr;
          break;
        case 'operation-not-allowed':
          message = 'Email/password accounts are not enabled'.tr;
          break;
        case 'weak-password':
          message = 'Password must be more than 5 characters'.tr;
          break;
        case 'too-many-requests':
          message = 'Too many requests, Please try again later.'.tr;
          break;
      }
      return message;
    } catch (e) {
      return "Couldn't sign up".tr;
    }
  }

  static Future<String> uploadUserImageToFireStorage(File image, String userID) async {
    Reference upload = storage.child('$STORAGE_ROOT/images/$userID.png');
    UploadTask uploadTask = upload.putFile(image);
    var downloadUrl = await (await uploadTask.whenComplete(() {})).ref.getDownloadURL();
    return downloadUrl.toString();
  }

  static Future<String?> firebaseCreateNewUser(User user) async => await firestore.collection(USERS).doc(user.id).set(user.toJson()).then((value) => null, onError: (e) => e);

  static Future<dynamic> loginWithEmailAndPassword(String email, String password) async {
    try {
      auth.UserCredential result = await auth.FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: password);
      DocumentSnapshot<Map<String, dynamic>> documentSnapshot = await firestore
          .collection(USERS)
          .doc(result.user?.uid ?? '')
          .
          // where('role',isEqualTo: 'vendor').
          get();
      User? user;

      if (documentSnapshot.exists) {
        user = User.fromJson(documentSnapshot.data() ?? {});
        if (user.role == 'provider') {
          // getToken() threw on iOS before the APNs token arrived and the login
          // failed; and '' must not replace the stored, working token.
          user.fcmToken = await NotificationService.freshTokenOr(user.fcmToken);

          return user;
        }
      }
    } on FirebaseException catch (exception, s) {
      // FirebaseAuthException (sign-in) and the profile read (offline:
      // 'unavailable'). One message for a wrong email, a wrong password or
      // both ('invalid-credential' used to give "Unexpected firebase
      // error"), and never Firebase's own text.
      log('$exception$s');
      return LoginValidation.authErrorMessage(exception.code, exception.message).tr;
    } catch (e, s) {
      log('$e$s');
      return LoginValidation.genericError.tr;
    }
  }

  /// Writes only the fields the [User] model knows (contract lesson 2), so
  /// panel-written fields (`regionId`, `isDocumentVerify`, ...) survive.
  ///
  /// `fcmToken` is this device's current token when it is known (the model is
  /// often a copy loaded before the token was refreshed), else the model's
  /// token; '' is never written over the stored one.
  static Future<User?> updateCurrentUser(User user) async {
    final Map<String, dynamic> data = user.toJson();
    final String? token = tokenForUserWrite(
      deviceToken: user.id == auth.FirebaseAuth.instance.currentUser?.uid ? NotificationService.deviceToken : null,
      modelToken: user.fcmToken,
    );
    if (token == null) {
      data.remove('fcmToken');
    } else {
      data['fcmToken'] = token;
      user.fcmToken = token;
    }
    return await firestore.collection(USERS).doc(user.id).setKnownFields(data).then((document) {
      return user;
    });
  }

  /// Clears `users/{uid}.fcmToken` (field-level) only while it still equals
  /// [token], this device's token: another device of the same account that
  /// signed in later owns the field.
  static Future<void> clearFcmTokenIfMatches(String uid, String token) async {
    if (uid.isEmpty || !isUsableFcmToken(token)) return;
    try {
      final DocumentReference<Map<String, dynamic>> ref = firestore.collection(USERS).doc(uid);
      await firestore.runTransaction((Transaction transaction) async {
        final DocumentSnapshot<Map<String, dynamic>> snapshot = await transaction.get(ref);
        if (!snapshot.exists) return;
        if (shouldClearTokenOnSignOut(storedToken: snapshot.data()?['fcmToken']?.toString(), deviceToken: token)) {
          transaction.update(ref, {'fcmToken': ''});
        }
      });
    } catch (e) {
      log("FCM token not cleared: $e");
    }
  }

  /// Merges [data] into `users/{uid}` (creates the doc when missing).
  static Future<void> writeUserFields(String uid, Map<String, dynamic> data) async {
    if (uid.isEmpty || data.isEmpty) return;
    await firestore.collection(USERS).doc(uid).setKnownFields(data);
  }

  /// The signed-in provider's region, for records created by this app
  /// (spec 18.12): the stored `users.regionId`, else the resolved one.
  static String? currentProviderRegionId() {
    return ownProviderRegionId() ?? RegionService.providerRegionId;
  }

  /// The region an EDITED service or worker takes (APP-SPEC-114 §8): the
  /// signed-in provider's own `users.regionId`, null when it is empty. Not
  /// the region resolved from their zone ([currentProviderRegionId]): that
  /// would overwrite a region the admin set on the record.
  static String? ownProviderRegionId() {
    final String? own = MyAppState.currentUser?.regionId;
    return own != null && own.isNotEmpty ? own : null;
  }

  /// Appends one entry to `provider_orders/{orderId}.assignmentLog` (spec 10).
  /// Append-only: arrayUnion, never a rewrite of the list.
  static Future<void> logWorkerAssignment({required String orderId, required String workerId, required String workerName, String? previousWorkerId}) async {
    if (orderId.isEmpty) return;
    final entry = AssignmentLogEntry(
      workerId: workerId,
      workerName: workerName,
      assignedBy: getCurrentUid(),
      at: Timestamp.now(),
      previousWorkerId: (previousWorkerId == null || previousWorkerId.isEmpty) ? null : previousWorkerId,
    );
    try {
      await firestore.collection(PROVIDER_ORDER).doc(orderId).update({
        'assignmentLog': FieldValue.arrayUnion([entry.toJson()])
      });
    } catch (e) {
      log("Assignment log not written: $e");
    }
  }

  static Future<bool> isMaintenanceMode() async {
    bool isMaintenance = false;
    try {
      final value = await firestore.collection(Setting).doc('maintenance_settings').get();
      isMaintenance = value.data()?['isMaintenanceModeForProvider'] == true;
    } catch (e) {
      // Unreachable Firestore: treated as "not in maintenance" so start-up
      // carries on instead of throwing out of the splash redirect.
      log("isMaintenanceMode failed: $e");
    }
    return isMaintenance;
  }

  static Future<User?> getCurrentUser(String uid) async {
    DocumentSnapshot<Map<String, dynamic>> userDocument = await firestore.collection(USERS).doc(uid).get();
    if (userDocument.data() != null && userDocument.exists) {
      return User.fromJson(userDocument.data()!);
    } else {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> signInWithApple() async {
    try {
      final rawNonce = generateNonce();
      final nonce = sha256ofString(rawNonce);

      // Request credential for the currently signed in Apple account.
      AuthorizationCredentialAppleID appleCredential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: nonce,
        // webAuthenticationOptions: WebAuthenticationOptions(clientId: clientID, redirectUri: Uri.parse(redirectURL)),
      );

      // Create an `OAuthCredential` from the credential returned by Apple.
      final oauthCredential = OAuthProvider("apple.com").credential(
        idToken: appleCredential.identityToken,
        rawNonce: rawNonce,
        accessToken: appleCredential.authorizationCode,
      );

      // Sign in the user with Firebase. If the nonce we generated earlier does
      // not match the nonce in `appleCredential.identityToken`, sign in will fail.
      UserCredential userCredential = await FirebaseAuth.instance.signInWithCredential(oauthCredential);
      return {"appleCredential": appleCredential, "userCredential": userCredential};
    } catch (e) {
      debugPrint(e.toString());
    }
    return null;
  }

  static String sha256ofString(String input) {
    final bytes = utf8.encode(input);
    final digest = sha256.convert(bytes);
    return digest.toString();
  }

  static handleAppleLogin(
    auth.AuthCredential credential,
    apple.AppleIdCredential appleIdCredential,
  ) async {
    auth.UserCredential authResult = await auth.FirebaseAuth.instance.signInWithCredential(credential);
    User? user = await getCurrentUser(authResult.user?.uid ?? '');
    if (user != null) {
      user.role = USER_ROLE_PROVIDER;
      user.fcmToken = await NotificationService.freshTokenOr(user.fcmToken);
      dynamic result = await updateCurrentUser(user);
      return result;
    } else {
      user = User(
        email: appleIdCredential.email ?? '',
        firstName: appleIdCredential.fullName?.givenName ?? '',
        profilePictureURL: '',
        id: authResult.user?.uid ?? '',
        lastOnlineTimestamp: Timestamp.now(),
        lastName: appleIdCredential.fullName?.familyName ?? '',
        role: USER_ROLE_PROVIDER,
        active: true,
        fcmToken: await NotificationService.getToken(),
        phoneNumber: '',
      );
      String? errorMessage = await firebaseCreateNewUser(user);
      if (errorMessage == null) {
        return user;
      } else {
        return errorMessage;
      }
    }
  }

  static Future<dynamic> firebaseSubmitPhoneNumberCode(String verificationID, String code, String phoneNumber,
      {String firstName = 'Anonymous', String lastName = 'User', String emailAddress = 'Email', File? image, bool? auto_approve_provider}) async {
    auth.AuthCredential authCredential = auth.PhoneAuthProvider.credential(verificationId: verificationID, smsCode: code);
    auth.UserCredential userCredential = await auth.FirebaseAuth.instance.signInWithCredential(authCredential);
    User? user = await getCurrentUser(userCredential.user?.uid ?? '');
    if (user != null && user.role == USER_ROLE_PROVIDER) {
      return user;
    } else if (user == null) {
      /// create a new user from phone login
      String profileImageUrl = '';
      if (image != null) {
        profileImageUrl = await uploadUserImageToFireStorage(image, userCredential.user?.uid ?? '');
      }
      User user = User(
          firstName: firstName,
          lastName: lastName,
          fcmToken: await NotificationService.getToken(),
          phoneNumber: phoneNumber,
          profilePictureURL: profileImageUrl,
          id: userCredential.user?.uid ?? '',
          active: auto_approve_provider == true ? true : false,
          lastOnlineTimestamp: Timestamp.now(),
          photos: [],
          role: USER_ROLE_PROVIDER,
          email: emailAddress,
          createdAt: Timestamp.now());
      String? errorMessage = await firebaseCreateNewUser(user);
      if (errorMessage == null) {
        return user;
      } else {
        return "Couldn't create new user with phone number.".tr;
      }
    }
  }

  ///submit a phone number to firebase to receive a code verification, will
  ///be used later to login
  static firebaseSubmitPhoneNumber(
    String phoneNumber,
    auth.PhoneCodeAutoRetrievalTimeout? phoneCodeAutoRetrievalTimeout,
    auth.PhoneCodeSent? phoneCodeSent,
    auth.PhoneVerificationFailed? phoneVerificationFailed,
    auth.PhoneVerificationCompleted? phoneVerificationCompleted,
  ) {
    auth.FirebaseAuth.instance.verifyPhoneNumber(
      timeout: const Duration(minutes: 2),
      phoneNumber: phoneNumber,
      verificationCompleted: phoneVerificationCompleted!,
      verificationFailed: phoneVerificationFailed!,
      codeSent: phoneCodeSent!,
      codeAutoRetrievalTimeout: phoneCodeAutoRetrievalTimeout!,
    );
  }

  static Future<CurrencyModel?> getCurrency() async {
    CurrencyModel? currency;
    await firestore.collection(Currency).where("isActive", isEqualTo: true).get().then((value) {
      if (value.docs.isNotEmpty) {
        currency = CurrencyModel.fromJson(value.docs.first.data());
      }
    });
    return currency;
  }

  static Future<ProviderServiceModel> firebaseAddOrUpdateProvider(ProviderServiceModel productModel) async {
    if ((productModel.id!).isNotEmpty) {
      // Update: known fields only, so the panel's other fields are kept. An
      // edited service takes the provider's own users.regionId (APP-SPEC-114
      // §8); none stored: the service keeps its own, maybe set by the admin.
      final String? regionId = ownProviderRegionId();
      await firestore.collection(PROVIDERS_SERVICES).doc(productModel.id).setKnownFields({...productModel.toJson(), if (regionId != null) 'regionId': regionId});
    } else {
      DocumentReference docRef = firestore.collection(PROVIDERS_SERVICES).doc();
      productModel.id = docRef.id;
      // Creation: stamp the provider's region (spec 18.12).
      final String? regionId = currentProviderRegionId();
      docRef.set({...productModel.toJson(), if (regionId != null) 'regionId': regionId});
    }
    return productModel;
  }

  static Future<ProviderServiceModel?> updateProvider(ProviderServiceModel vendor) async {
    return await firestore.collection(PROVIDERS_SERVICES).doc(vendor.id).setKnownFields(vendor.toJson()).then((document) {
      return vendor;
    });
  }

  static Future<List<CategoryModel>> getCategory(String sectionId) async {
    List<CategoryModel> category = [];
    QuerySnapshot<Map<String, dynamic>> productsQuery =
        await firestore.collection(CATEGORIES).where("sectionId", isEqualTo: sectionId).where("level", isEqualTo: 0).where("publish", isEqualTo: true).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        category.add(CategoryModel.fromJson(document.data()));
      } catch (e) {
        log('**-FireStoreUtils.getCategory Parse error $e');
      }
    });

    return category;
  }

  static Future<CategoryModel?> getCategoryById(String categoryId) async {
    CategoryModel? categoryModel;
    await firestore.collection(CATEGORIES).doc(categoryId).get().then((value) {
      if (value.exists) {
        categoryModel = CategoryModel.fromJson(value.data()!);
      }
    });
    return categoryModel;
  }

  static Future<List<CategoryModel>> getSubCategory(String categoryId) async {
    List<CategoryModel> category = [];

    QuerySnapshot<Map<String, dynamic>> categoryQuery =
        await firestore.collection(CATEGORIES).where("level", isEqualTo: 1).where('parentCategoryId', isEqualTo: categoryId).where("publish", isEqualTo: true).get();
    await Future.forEach(categoryQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        category.add(CategoryModel.fromJson(document.data()));
      } catch (e, stacksTrace) {
        log('FireStoreUtils.getProviderSubCategoryById Parse error ${document.id} $e '
            '$stacksTrace');
      }
    });
    return category;
  }

  static Future<List<ProviderServiceModel>> getProviderServices() async {
    List<ProviderServiceModel> products = [];

    QuerySnapshot<Map<String, dynamic>> productsQuery =
        await firestore.collection(PROVIDERS_SERVICES).where('author', isEqualTo: MyAppState.currentUser!.id).orderBy('createdAt', descending: false).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        products.add(ProviderServiceModel.fromJson(document.data()));
      } catch (e) {
        log('FireStoreUtils.getVendorProducts Parse error $e');
      }
    });
    return products;
  }

  static Future<String> uploadServiceImage(File image, String progress) async {
    var uniqueID = const Uuid().v4();
    Reference upload = storage.child('$STORAGE_ROOT/provider/serviceImages/$uniqueID.png');
    UploadTask uploadTask = upload.putFile(image);
    uploadTask.snapshotEvents.listen((event) {
      ShowToastDialog.showLoader('Image Uploading..');
    });
    // ignore: body_might_complete_normally_catch_error
    uploadTask.whenComplete(() {}).catchError((onError) {
      log((onError as PlatformException).message.toString());
    });
    var storageRef = (await uploadTask.whenComplete(() {})).ref;
    var downloadUrl = await storageRef.getDownloadURL();
    return downloadUrl.toString();
  }

  static Future<ProviderServiceModel?>? getProvider(id) async {
    ProviderServiceModel? providerModel;
    QuerySnapshot<Map<String, dynamic>> productsQuery = await firestore.collection(PROVIDERS_SERVICES).where('author', isEqualTo: MyAppState.currentUser!.id).where('id', isEqualTo: id).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        providerModel = ProviderServiceModel.fromJson(document.data());
      } catch (e) {
        log('FireStoreUtils.getProviderrProducts Parse error $e');
      }
    });
    return providerModel;
  }

  static deleteProduct(String providerId) async {
    await firestore.collection(PROVIDERS_SERVICES).doc(providerId).delete();
  }

  /// Deletes the provider's account: its services (and the customers'
  /// favourites of them), the favourites of the provider, its coupons and its
  /// chats, then its `users` document, and its Firebase sign-in last
  /// ([AccountDeletion]) - the data can only be deleted while signed in. Its
  /// workers are deleted before this, sign-ins and all ([deleteWorkersOf]).
  /// The `deleteUser` Cloud Function is the fallback for the sign-in. Its
  /// failure used to be ignored, leaving the email taken, and a provider
  /// someone had favourited could not be deleted at all: the favourites were
  /// deleted under a doubled path.
  static Future<AccountDeletionOutcome> deleteUser() async {
    final String uid = auth.FirebaseAuth.instance.currentUser!.uid;
    try {
      // Awaited, every one: once the sign-in is gone, a delete still under
      // way would be refused.
      final services = await firestore.collection(PROVIDERS_SERVICES).where("author", isEqualTo: uid).get();
      for (var service in services.docs) {
        await _deleteAll(firestore.collection(FAVORITE_SERVICES).where('service_id', isEqualTo: service.id));
        await service.reference.delete();
      }
      await _deleteAll(firestore.collection(FAVORITE_PROVIDER).where('provider_id', isEqualTo: uid));
      await _deleteAll(firestore.collection(COUPONS).where("providerId", isEqualTo: uid));
      for (final String field in ["customerId", "restaurantId"]) {
        final chats = await firestore.collection(ChatProvider).where(field, isEqualTo: uid).get();
        for (var chat in chats.docs) {
          await _deleteAll(chat.reference.collection('thread'));
          await chat.reference.delete();
        }
      }

      await firestore.collection(USERS).doc(uid).delete();
    } catch (e, s) {
      log('FireStoreUtils.deleteUser $e $s');
      return AccountDeletionOutcome.failed;
    }
    final bool signInDeleted = await AccountDeletion.deleteSignIn(fallback: () => _deleteSignInOnServer(uid));
    return signInDeleted ? AccountDeletionOutcome.deleted : AccountDeletionOutcome.signInKept;
  }

  /// Deletes every document [query] finds.
  static Future<void> _deleteAll(Query<Map<String, dynamic>> query) async {
    final QuerySnapshot<Map<String, dynamic>> snapshot = await query.get();
    await Future.wait(snapshot.docs.map((doc) => doc.reference.delete()));
  }

  /// The `deleteUser` Cloud Function (the one [deleteWorker] removes a
  /// worker's sign-in with) removing the sign-in of [uid].
  static Future<bool> _deleteSignInOnServer(String uid) async {
    final HttpsCallableResult<dynamic> result = await FirebaseFunctions.instance.httpsCallable('deleteUser').call(<String, dynamic>{'uid': uid});
    final dynamic data = result.data;
    return data is Map && data['success'] == true;
  }

  static String getCurrentUid() {
    return auth.FirebaseAuth.instance.currentUser!.uid;
  }

  /// Adds one extra charge to booking [orderId], after the ones it already
  /// has. Read and written in one transaction, so a charge a worker or the
  /// provider adds at the same moment is never overwritten.
  static Future<void> addExtraCharge(String orderId, ExtraCharge charge) async {
    final DocumentReference<Map<String, dynamic>> ref = firestore.collection(PROVIDER_ORDER).doc(orderId);
    await firestore.runTransaction<void>((transaction) async {
      final DocumentSnapshot<Map<String, dynamic>> snapshot = await transaction.get(ref);
      final Map<String, dynamic>? data = snapshot.data();
      if (data == null) throw StateError('booking $orderId not found');
      transaction.update(ref, ExtraCharge.addTo(data, charge));
    });
  }

  /// Writes the booking back, without its extra charges
  /// ([OnProviderOrderModel.toJsonWithoutCharges]).
  static Future updateOrder(OnProviderOrderModel onProviderOrderModel) async {
    await firestore.collection(PROVIDER_ORDER).doc(onProviderOrderModel.id).set(onProviderOrderModel.toJsonWithoutCharges(), SetOptions(merge: true));
  }

  /// Writes only the given top-level fields of a booking (a status change
  /// together with its cancel-reason contract fields, in one write).
  static Future<void> updateOrderFields(String orderId, Map<String, dynamic> data) async {
    await firestore.collection(PROVIDER_ORDER).doc(orderId).set(data, SetOptions(mergeFields: data.keys.map((key) => FieldPath([key])).toList()));
  }

  /// Provider Accept / Decline: writes [fields] (top-level keys) in a
  /// transaction, and only while the booking is still "Order Placed"
  /// ([providerCanRespondToBooking]). Returns null when written; otherwise
  /// nothing is written and the status found is returned ('' when the
  /// booking is gone), so the caller pays / refunds nothing. A failed
  /// transaction (offline) throws.
  static Future<String?> updatePlacedBooking(String orderId, Map<String, dynamic> fields) async {
    final DocumentReference<Map<String, dynamic>> ref = firestore.collection(PROVIDER_ORDER).doc(orderId);
    return firestore.runTransaction<String?>((Transaction transaction) async {
      final DocumentSnapshot<Map<String, dynamic>> snapshot = await transaction.get(ref);
      final String status = snapshot.data()?['status']?.toString() ?? '';
      if (!snapshot.exists || !providerCanRespondToBooking(status)) return status;
      transaction.update(ref, fields);
      return null;
    });
  }

  static Future<NotificationModel?> getNotificationContent(String type) async {
    NotificationModel? notificationModel;
    await firestore.collection(dynamicNotification).where('type', isEqualTo: type).get().then((value) {
      print("------>");
      if (value.docs.isNotEmpty) {
        print(value.docs.first.data());

        notificationModel = NotificationModel.fromJson(value.docs.first.data());
      } else {
        notificationModel = NotificationModel(id: "", message: "Notification setup is pending".tr, subject: "setup notification".tr, type: "");
      }
    });
    return notificationModel;
  }

  static Future<List<RatingModel>> getReviewByProviderServiceId(String serviceId) async {
    List<RatingModel> providerReview = [];

    QuerySnapshot<Map<String, dynamic>> reviewQuery = await firestore.collection(Order_Rating).where('orderid', isEqualTo: serviceId).where('VendorId', isEqualTo: MyAppState.currentUser!.id).get();
    await Future.forEach(reviewQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      print(document);
      try {
        providerReview.add(RatingModel.fromJson(document.data()));
      } catch (e) {
        print('FireStoreUtils.getReviewByProviderServiceId Parse error ${document.id} $e');
      }
    });
    return providerReview;
  }

  static Future addProviderInbox(InboxModel inboxModel) async {
    return await firestore.collection(ChatProvider).doc(inboxModel.orderId).set(inboxModel.toJson()).then((document) {
      return inboxModel;
    });
  }

  static Future addProviderChat(ConversationModel conversationModel) async {
    return await firestore.collection(ChatProvider).doc(conversationModel.orderId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson()).then((document) {
      return conversationModel;
    });
  }

  static Future addWorkerInbox(InboxModel inboxModel) async {
    return await firestore.collection(ChatWorker).doc(inboxModel.orderId).set(inboxModel.toJson()).then((document) {
      return inboxModel;
    });
  }

  static Future addDriverChat(ConversationModel conversationModel) async {
    return await firestore.collection("chat_driver").doc(conversationModel.orderId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson()).then((document) {
      return conversationModel;
    });
  }

  static Future addWorkerChat(ConversationModel conversationModel) async {
    return await firestore.collection(ChatWorker).doc(conversationModel.orderId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson()).then((document) {
      return conversationModel;
    });
  }

  static Future addRestaurantChat(ConversationModel conversationModel) async {
    return await firestore.collection("chat_store").doc(conversationModel.orderId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson()).then((document) {
      return conversationModel;
    });
  }

  static Future<Url> uploadChatImageToFireStorage(File image) async {
    ShowToastDialog.showLoader('Uploading image...');
    var uniqueID = const Uuid().v4();
    Reference upload = FirebaseStorage.instance.ref().child('/chat/images/$uniqueID.png');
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
      final UploadTask uploadTask = videoRef.putFile(
        video,
        SettableMetadata(contentType: 'video/mp4'),
      );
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
      final UploadTask thumbnailUploadTask = thumbnailRef.putData(
        thumbnail.readAsBytesSync(),
        SettableMetadata(contentType: 'image/jpeg'),
      );
      await thumbnailUploadTask;
      final String thumbnailUrl = await thumbnailRef.getDownloadURL();
      var metaData = await thumbnailRef.getMetadata();
      ShowToastDialog.closeLoader();

      return ChatVideoContainer(videoUrl: Url(url: videoUrl.toString(), mime: metaData.contentType ?? 'video'), thumbnailUrl: thumbnailUrl);
    } catch (e) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Error: ${e.toString()}");
      return null;
    }
  }

  Future<String> uploadVideoThumbnailToFireStorage(File file) async {
    var uniqueID = const Uuid().v4();
    Reference upload = FirebaseStorage.instance.ref().child('/thumbnails/$uniqueID.png');
    UploadTask uploadTask = upload.putFile(file);
    var downloadUrl = await (await uploadTask.whenComplete(() {})).ref.getDownloadURL();
    return downloadUrl.toString();
  }

  static Future withdrawWalletAmount({required WithdrawHistoryModel withdrawHistory}) async {
    print("this is te payment id");
    print(withdrawHistory.id);
    print(MyAppState.currentUser!.id);

    await firestore.collection(PAYOUTS).doc(withdrawHistory.id).set(withdrawHistory.toJson()).then((value) {
      firestore.collection(PAYOUTS).doc(withdrawHistory.id).get().then((value) {
        DocumentSnapshot<Map<String, dynamic>> documentData = value;
        print(documentData.data());
      });
    });
    return "updated Amount".tr;
  }

  static Future updateWalletAmount({required String userId, required amount}) async {
    dynamic walletAmountdata = 0;

    await firestore.collection(USERS).doc(userId).get().then((value) async {
      DocumentSnapshot<Map<String, dynamic>> userDocument = value;
      if (userDocument.data() != null && userDocument.exists) {
        try {
          num walletAmount = num.parse("${userDocument.data()?['wallet_amount'] ?? 0}") + amount;
          await firestore.collection(USERS).doc(userId).update({"wallet_amount": walletAmount}).then((value) {
            if (userId == MyAppState.currentUser?.id) {
              MyAppState.currentUser?.walletAmount = walletAmount;
              walletAmountdata = walletAmount;
            }
          });
        } catch (error) {
          print(error);
          if (error.toString() == "Bad state: field does not exist within the DocumentSnapshotPlatform") {
            print("does not exist");
          } else {
            print("went wrong!!");
            walletAmountdata = "ERROR";
          }
        }
        print("data val");
        print(walletAmountdata);
        return walletAmountdata; //User.fromJson(userDocument.data()!);
      } else {
        return 0.111;
      }
    });
  }

  static Future createPaymentId({collectionName = "wallet"}) async {
    DocumentReference documentReference = firestore.collection(collectionName).doc();
    final paymentId = documentReference.id;
    return paymentId;
  }

  /// Credits the provider for a booking: what it earns, less the current admin
  /// commission and the Admin Product & Service Commission, each with its
  /// `wallet` row. Once per booking, whichever app or screen gets here first
  /// (shared with the Worker app).
  static Future providerWalletSet(OnProviderOrderModel orderModel, bool isSent) async {
    if (isSent != true) return;
    double taxAmount = 0.0;
    final double totalamount = orderModel.jobPrice - (double.tryParse(orderModel.discount.toString()) ?? 0);
    final double adminRate = double.tryParse(orderModel.adminCommission ?? '') ?? 0;
    final double adminComm = (orderModel.adminCommissionType == 'Percent' || orderModel.adminCommissionType == 'percentage') ? (totalamount * adminRate) / 100 : adminRate;

    if (orderModel.taxModel != null) {
      for (var element in orderModel.taxModel!) {
        taxAmount = taxAmount + getTaxValue(amount: totalamount.toString(), taxModel: element);
      }
    }
    // Every extra charge of the booking (an older one: its one charge).
    final double finalAmount = totalamount + taxAmount + orderModel.extraChargesTotal;
    await _payProvider(
      orderModel,
      credit: orderModel.payment_method.toLowerCase() != "cod" ? finalAmount : 0,
      adminCommission: adminComm,
      commissionBase: totalamount,
      extrasInCredit: orderModel.payment_method.toLowerCase() != "cod" ? orderModel.extraChargesTotal : 0,
    );
  }

  /// What completing a booking credits: an hourly booking now, a fixed-price one
  /// its extra charges (the rest at Accept), and a task job's paid tasks. Nothing
  /// else credits the provider for tasks.
  static Future<void> creditCompletedBooking(OnProviderOrderModel order) async {
    if (order.provider.priceUnit == "Fixed") {
      await _creditExtraCharges(order);
    } else {
      await providerWalletSet(order, true);
    }
    if (order.hasTasks) await _creditTasks(order);
  }

  /// A completed job's paid tasks: their price, with no current admin commission,
  /// as for extra charges, and the Admin Product & Service Commission on it.
  /// `tasksCredited` keeps it to once. Whatever the service was paid with: what
  /// came through the app for tasks is the provider's, cash they already hold.
  static Future<void> _creditTasks(OnProviderOrderModel order) async {
    final String providerId = order.provider.author.toString();
    final DocumentReference<Map<String, dynamic>> bookingRef = firestore.collection(PROVIDER_ORDER).doc(order.id);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(providerId);
    try {
      // Read outside the transaction: a completed booking's tasks no longer change.
      final QuerySnapshot<Map<String, dynamic>> tasks = await bookingRef.collection(TaskJob.tasks).get();
      final TaskSettlement settlement = TaskSettlement.of(tasks.docs.map((doc) => BookingTask.fromJson(doc.data(), id: doc.id)).toList());
      num? newBalance;
      await firestore.runTransaction<void>((transaction) async {
        newBalance = null;
        final Map<String, dynamic>? booking = (await transaction.get(bookingRef)).data();
        if (booking == null || booking[TaskJob.tasksCredited] == true) return;
        final DocumentSnapshot<Map<String, dynamic>> userSnap = await transaction.get(userRef);
        final double productService = ProductServiceCommission.dueOnTasks(booking, tasksPrice: settlement.commissionBase);
        if (settlement.credit > 0) {
          final TopupTranHistoryModel history = TopupTranHistoryModel(
            amount: settlement.credit,
            id: const Uuid().v4(),
            orderId: order.id,
            userId: providerId,
            date: Timestamp.now(),
            isTopup: true,
            paymentMethod: "Wallet",
            paymentStatus: "success",
            serviceType: 'ondemand-service',
            note: TaskJob.creditedNote,
            transactionUser: "provider",
          );
          transaction.set(firestore.collection(WALLET).doc(history.id), history.toJson());
        }
        if (productService > 0) {
          transaction.set(
            firestore.collection(WALLET).doc(ProductServiceCommission.walletRowId(order.id, suffix: TaskJob.tasks)),
            ProductServiceCommission.walletRow(orderId: order.id, userId: providerId, amount: productService, transactionUser: 'provider', date: Timestamp.now(), serviceType: 'ondemand-service', suffix: TaskJob.tasks),
          );
        }
        if (userSnap.exists) {
          final num balance = num.tryParse('${userSnap.data()?['wallet_amount'] ?? 0}') ?? 0;
          newBalance = balance + settlement.credit - productService;
          transaction.update(userRef, {'wallet_amount': newBalance});
        }
        transaction.update(bookingRef, {
          TaskJob.tasksCredited: true,
          if (productService > 0) ProductServiceCommission.amountField: ProductServiceCommission.amountOf(booking) + productService,
        });
      });
      if (newBalance != null && providerId == MyAppState.currentUser?.id) MyAppState.currentUser?.walletAmount = newBalance!;
    } catch (e) {
      log("Tasks credit failed for ${order.id}: $e");
    }
  }

  /// The extra charges of a fixed-price booking, credited at Accept before the
  /// job added any: the paid ones not credited yet, at completion, without
  /// commission (`.claude/EXTRA-CHARGES-SPEC.md` section 5). Cash stays with the
  /// provider. `extraChargesCredited` keeps it to once per charge.
  static Future<void> _creditExtraCharges(OnProviderOrderModel order) async {
    if (order.payment_method.toLowerCase() == "cod") return;
    final String providerId = order.provider.author.toString();
    final DocumentReference<Map<String, dynamic>> bookingRef = firestore.collection(PROVIDER_ORDER).doc(order.id);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(providerId);
    try {
      num? newBalance;
      await firestore.runTransaction<void>((transaction) async {
        newBalance = null;
        final Map<String, dynamic>? booking = (await transaction.get(bookingRef)).data();
        if (booking == null) return;
        final double paid = OnProviderOrderModel.fromJson(booking).extraChargeItems.where((e) => e.paid).fold(0.0, (total, e) => total + e.amount);
        final double due = paid - (double.tryParse('${booking['extraChargesCredited'] ?? 0}') ?? 0);
        if (due <= 0) return;
        final DocumentSnapshot<Map<String, dynamic>> userSnap = await transaction.get(userRef);
        final TopupTranHistoryModel history = TopupTranHistoryModel(
          amount: due,
          id: const Uuid().v4(),
          orderId: order.id,
          userId: providerId,
          date: Timestamp.now(),
          isTopup: true,
          paymentMethod: "Wallet",
          paymentStatus: "success",
          serviceType: 'ondemand-service',
          note: 'Booking Extra charges',
          transactionUser: "provider",
        );
        transaction.set(firestore.collection(WALLET).doc(history.id), history.toJson());
        if (userSnap.exists) {
          final num balance = num.tryParse('${userSnap.data()?['wallet_amount'] ?? 0}') ?? 0;
          newBalance = balance + due;
          transaction.update(userRef, {'wallet_amount': newBalance});
        }
        transaction.update(bookingRef, {'extraChargesCredited': paid});
      });
      if (newBalance != null && providerId == MyAppState.currentUser?.id) MyAppState.currentUser?.walletAmount = newBalance!;
    } catch (e) {
      log("Extra charges credit failed for ${order.id}: $e");
    }
  }

  /// Takes back what the customer's cancellation after Accept left with this
  /// provider: the customer was refunded, but their app may not move someone
  /// else's balance. Runs when the provider opens the app or their wallet, once
  /// per booking ([ProviderCreditReversal]). Never throws.
  static Future<void> reverseCancelledCredits(String providerId) async {
    try {
      final QuerySnapshot<Map<String, dynamic>> bookings = await firestore
          .collection(PROVIDER_ORDER)
          .where('provider.author', isEqualTo: providerId)
          .where('status', isEqualTo: ORDER_STATUS_CANCELLED)
          .where('providerCredited', isEqualTo: true)
          .get();
      for (final doc in bookings.docs.where((doc) => ProviderCreditReversal.isDue(doc.data()))) {
        final QuerySnapshot<Map<String, dynamic>> rows = await firestore.collection(WALLET).where('order_id', isEqualTo: doc.id).where('user_id', isEqualTo: providerId).get();
        await _reverseProviderCredit(doc.id, providerId, ProviderCreditReversal.netOf(rows.docs.map((row) => row.data()), providerId));
      }
    } catch (e) {
      log("reverseCancelledCredits failed: $e");
    }
  }

  static Future<void> _reverseProviderCredit(String orderId, String providerId, ProviderCreditNet net) async {
    final DocumentReference<Map<String, dynamic>> bookingRef = firestore.collection(PROVIDER_ORDER).doc(orderId);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(providerId);
    num? newBalance;
    await firestore.runTransaction<void>((transaction) async {
      newBalance = null;
      final Map<String, dynamic>? booking = (await transaction.get(bookingRef)).data();
      if (booking == null || !ProviderCreditReversal.isDue(booking)) return;
      final DocumentSnapshot<Map<String, dynamic>> userSnap = await transaction.get(userRef);
      final Timestamp now = Timestamp.now();

      void row(double amount, {required String id, required bool topUp, required String note}) {
        final TopupTranHistoryModel history = TopupTranHistoryModel(
          amount: amount,
          id: id,
          orderId: orderId,
          userId: providerId,
          date: now,
          isTopup: topUp,
          paymentMethod: "Wallet",
          paymentStatus: "success",
          serviceType: 'ondemand-service',
          note: note,
          transactionUser: "provider",
        );
        transaction.set(firestore.collection(WALLET).doc(id), history.toJson());
      }

      if (net.credit > 0) row(net.credit, id: ProviderCreditReversal.creditRowId(orderId), topUp: false, note: 'Booking Amount Refund');
      if (net.adminCommission > 0) row(net.adminCommission, id: ProviderCreditReversal.adminRowId(orderId), topUp: true, note: 'Admin commission refund');
      if (net.productService > 0) {
        transaction.set(
          firestore.collection(WALLET).doc(ProductServiceCommission.walletRowId(orderId, suffix: ProviderCreditReversal.rowSuffix)),
          ProductServiceCommission.walletRow(orderId: orderId, userId: providerId, amount: -net.productService, transactionUser: 'provider', date: now, serviceType: 'ondemand-service', suffix: ProviderCreditReversal.rowSuffix),
        );
      }
      if (userSnap.exists) {
        final num balance = num.tryParse('${userSnap.data()?['wallet_amount'] ?? 0}') ?? 0;
        newBalance = balance + net.balanceChange;
        transaction.update(userRef, {'wallet_amount': newBalance});
      }
      transaction.update(bookingRef, {ProviderCreditReversal.marker: true});
    });
    if (newBalance != null && providerId == MyAppState.currentUser?.id) MyAppState.currentUser?.walletAmount = newBalance!;
  }

  /// One transaction: the `wallet` rows, the provider's balance and
  /// `providerCredited` on the booking, so a retry, the worker's app or a second
  /// device can't pay twice, and the commissions are never taken without the
  /// credit. The Admin Product & Service Commission is what the booking's rule
  /// comes to on [commissionBase]; nothing when a panel took it already, or the
  /// booking records no rule.
  static Future<void> _payProvider(
    OnProviderOrderModel order, {
    required double credit,
    required double adminCommission,
    required double commissionBase,
    double extrasInCredit = 0,
  }) async {
    final String providerId = order.provider.author.toString();
    final DocumentReference<Map<String, dynamic>> bookingRef = firestore.collection(PROVIDER_ORDER).doc(order.id);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(providerId);
    try {
      num? newBalance;
      await firestore.runTransaction<void>((transaction) async {
        newBalance = null;
        // All reads first, as Firestore requires.
        final Map<String, dynamic>? booking = (await transaction.get(bookingRef)).data();
        if (booking == null || booking['providerCredited'] == true) return;
        final DocumentSnapshot<Map<String, dynamic>> userSnap = await transaction.get(userRef);
        final double productService = ProductServiceCommission.dueOn(booking, base: commissionBase, items: ProductServiceCommission.bookingItems(booking));

        void row(double amount, {required bool topUp, required String note}) {
          final TopupTranHistoryModel history = TopupTranHistoryModel(
            amount: amount,
            id: const Uuid().v4(),
            orderId: order.id,
            userId: providerId,
            date: Timestamp.now(),
            isTopup: topUp,
            paymentMethod: "Wallet",
            paymentStatus: "success",
            serviceType: 'ondemand-service',
            note: note,
            transactionUser: "provider",
          );
          transaction.set(firestore.collection(WALLET).doc(history.id), history.toJson());
        }

        if (credit > 0) row(credit, topUp: true, note: 'Booking Amount');
        if (adminCommission > 0) row(adminCommission, topUp: false, note: 'Admin commission Deducted');
        if (productService > 0) {
          transaction.set(
            firestore.collection(WALLET).doc(ProductServiceCommission.walletRowId(order.id)),
            ProductServiceCommission.walletRow(orderId: order.id, userId: providerId, amount: productService, transactionUser: 'provider', date: Timestamp.now(), serviceType: 'ondemand-service'),
          );
        }
        // A balance stored as text (older panel writes) reads as its number.
        if (userSnap.exists) {
          final num balance = num.tryParse('${userSnap.data()?['wallet_amount'] ?? 0}') ?? 0;
          newBalance = balance + credit - adminCommission - productService;
          transaction.update(userRef, {'wallet_amount': newBalance});
        }
        transaction.update(bookingRef, {
          'providerCredited': true,
          if (extrasInCredit > 0) 'extraChargesCredited': extrasInCredit,
          if (productService > 0) ProductServiceCommission.amountField: productService,
        });
      });
      if (newBalance != null && providerId == MyAppState.currentUser?.id) MyAppState.currentUser?.walletAmount = newBalance!;
    } catch (e) {
      log("Provider credit failed for ${order.id}: $e");
    }
  }

  static Future<List<WithdrawHistoryModel>> getWithdrawTransaction(String userId) async {
    List<WithdrawHistoryModel> history = [];

    QuerySnapshot<Map<String, dynamic>> categoryQuery = await firestore.collection(PAYOUTS).where('vendorID', isEqualTo: userId).orderBy('paidDate', descending: true).get();
    await Future.forEach(categoryQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        history.add(WithdrawHistoryModel.fromJson(document.data()));
      } catch (e, stacksTrace) {
        log('FireStoreUtils.getWithdrawTransaction Parse error ${document.id} $e '
            '$stacksTrace');
      }
    });
    return history;
  }

  static Future<List<TopupTranHistoryModel>> getTopUpTransaction(String userId) async {
    List<TopupTranHistoryModel> history = [];

    QuerySnapshot<Map<String, dynamic>> categoryQuery = await firestore.collection(WALLET).where('user_id', isEqualTo: userId).orderBy('date', descending: true).get();
    await Future.forEach(categoryQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        history.add(TopupTranHistoryModel.fromJson(document.data(), docId: document.id));
      } catch (e, stacksTrace) {
        log('FireStoreUtils.getTopUpTransaction Parse error ${document.id} $e '
            '$stacksTrace');
      }
    });
    return history;
  }

  static Future topUpWalletAmount({required String userId, required amount, orderId = ""}) async {
    print("this is te payment id");
    print(MyAppState.currentUser!.id);

    TopupTranHistoryModel adminCommission = TopupTranHistoryModel(
        amount: amount,
        id: Uuid().v4(),
        orderId: orderId,
        userId: userId,
        date: Timestamp.now(),
        isTopup: true,
        paymentMethod: "Wallet",
        paymentStatus: "success",
        transactionUser: "customer",
        note: 'Booking amount Refund',
        serviceType: 'ondemand-service');

    await firestore.collection("wallet").doc(adminCommission.id).set(adminCommission.toJson()).then((value) {
      firestore.collection("wallet").doc(adminCommission.id).get().then((value) {
        DocumentSnapshot<Map<String, dynamic>> documentData = value;
        print("nato");
        print(documentData.data());
      });
    });
    return "updated Amount".tr;
  }

  /// Creates `providers_workers/{id}`, stamped with the provider's region
  /// (spec 18.12) when known. A new worker is never verified (report Doc 37):
  /// `isDocumentVerify: false` until every required document is approved by
  /// the provider (Worker verification) or the admin panel.
  static Future<String?> firebaseCreateNewWorker(User user) async {
    final String? regionId = user.regionId ?? currentProviderRegionId();
    return await firestore
        .collection(WORKERS)
        .doc(user.id)
        .set({...newWorkerRecord(user.toJson()), if (regionId != null && regionId.isNotEmpty) 'regionId': regionId}).then((value) => null, onError: (e) => e);
  }

  /// The record of a NEW worker: [data] with `isDocumentVerify` false.
  static Map<String, dynamic> newWorkerRecord(Map<String, dynamic> data) => {...data, 'isDocumentVerify': false};

  static Future<List<User>> getAllWorkers() async {
    List<User> products = [];
    QuerySnapshot<Map<String, dynamic>> productsQuery = await firestore.collection(WORKERS).where('providerId', isEqualTo: MyAppState.currentUser!.id).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        products.add(User.fromJson(document.data()));
      } catch (e) {
        log('FireStoreUtils.getVendorProducts Parse error $e');
      }
    });
    return products;
  }

  static Future<List<User>> getAllOnlineWorkers() async {
    List<User> products = [];
    QuerySnapshot<Map<String, dynamic>> productsQuery = await firestore.collection(WORKERS).where('providerId', isEqualTo: MyAppState.currentUser!.id).where('online', isEqualTo: true).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        products.add(User.fromJson(document.data()));
      } catch (e) {
        log('FireStoreUtils.getVendorProducts Parse error $e');
      }
    });
    return products;
  }

  static Future<User> firebaseUpdateWorker(User User) async {
    // `fcmToken` is the worker app's to write: the copy here was loaded when
    // the list opened, and writing it back replaced a newer token (or wrote '')
    // so the worker stopped receiving assignments.
    final Map<String, dynamic> data = User.toJson()..remove('fcmToken');
    // An edited worker takes the provider's own users.regionId (APP-SPEC-114
    // §8); none stored: the worker keeps theirs, maybe set by the admin.
    final String? regionId = ownProviderRegionId();
    if (regionId != null) data['regionId'] = regionId;
    await firestore.collection(WORKERS).doc(User.id).setKnownFields(data);

    return User;
  }

  /// Deletes worker [workerId]: their sign-in, then their record
  /// ([WorkerRemoval]). True when both are gone.
  static Future<bool> deleteWorker(String workerId) => WorkerRemoval.removeWith(
        deleteSignIn: () => _deleteSignInOnServer(workerId),
        deleteRecord: () => firestore.collection(WORKERS).doc(workerId).delete(),
      );

  /// Deletes every worker of provider [providerId] as [deleteWorker] does.
  /// True when all of them are gone.
  static Future<bool> deleteWorkersOf(String providerId) async {
    try {
      final QuerySnapshot<Map<String, dynamic>> workers = await firestore.collection(WORKERS).where("providerId", isEqualTo: providerId).get();
      return await WorkerRemoval.removeAll(workers.docs.map((worker) => worker.id), deleteWorker);
    } catch (e, s) {
      log('FireStoreUtils.deleteWorkersOf $e $s');
      return false;
    }
  }

  static getPlaceHolderImage() async {
    var collection = firestore.collection(Setting);
    var docSnapshot = await collection.doc('placeHolderImage').get();
    Map<String, dynamic>? data = docSnapshot.data();
    var value = data?['image'];
    placeholderImage = value;
    return const Center();
  }

  static Future<User?>? getWorker(id) async {
    User? providerModel;
    QuerySnapshot<Map<String, dynamic>> productsQuery = await firestore.collection(WORKERS).where('id', isEqualTo: id).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        providerModel = User.fromJson(document.data());
      } catch (e) {
        log('FireStoreUtils.getProviderrProducts Parse error $e');
      }
    });
    return providerModel;
  }

  addOffer(CouponModel couponModel, BuildContext context) async {
    DocumentReference docRef = firestore.collection(COUPONS).doc();
    couponModel.id = docRef.id;
    docRef.set(couponModel.toJson()).then((value) {});
  }

  static Future<CouponModel> firebaseAddOrUpdateCoupon(CouponModel couponModel) async {
    if (couponModel.id != null) {
      await firestore.collection(COUPONS).doc(couponModel.id).set(couponModel.toJson());
    } else {
      DocumentReference docRef = firestore.collection(COUPONS).doc();
      couponModel.id = docRef.id;
      docRef.set(couponModel.toJson());
    }
    return couponModel;
  }

  static Future<List<CouponModel>> getCoupons() async {
    List<CouponModel> products = [];

    QuerySnapshot<Map<String, dynamic>> productsQuery = await firestore.collection(COUPONS).where('providerId', isEqualTo: MyAppState.currentUser!.id).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        products.add(CouponModel.fromJson(document.data()));
      } catch (e) {
        log('FireStoreUtils.getVendorProducts Parse error $e');
      }
    });
    return products;
  }

  /// The provider's bookings in [statuses] created in [start, endExclusive)
  /// (booking history export). Same shape as the booking-list tabs
  /// (`provider.author` + `status whereIn` + `orderBy createdAt desc`), so it
  /// rides on the index those tabs already use, with a range on `createdAt`.
  /// Should that index be missing (failed-precondition), it falls back to
  /// the owner-only query and filters status and dates here.
  static Future<List<OnProviderOrderModel>> getProviderBookingsCreatedBetween({
    required String providerId,
    required List<String> statuses,
    required DateTime start,
    required DateTime endExclusive,
  }) async {
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
    bool filterHere = false;
    try {
      final snapshot = await firestore
          .collection(PROVIDER_ORDER)
          .where("provider.author", isEqualTo: providerId)
          .where("status", whereIn: statuses)
          .where("createdAt", isGreaterThanOrEqualTo: Timestamp.fromDate(start))
          .where("createdAt", isLessThan: Timestamp.fromDate(endExclusive))
          .orderBy("createdAt", descending: true)
          .get();
      docs = snapshot.docs;
    } on FirebaseException catch (e) {
      if (e.code != 'failed-precondition') rethrow;
      log("getProviderBookingsCreatedBetween: index missing, filtering in code ($e)");
      docs = (await firestore.collection(PROVIDER_ORDER).where("provider.author", isEqualTo: providerId).get()).docs;
      filterHere = true;
    }

    final List<OnProviderOrderModel> bookings = [];
    for (final doc in docs) {
      final Map<String, dynamic> data = doc.data();
      if (filterHere) {
        final dynamic created = data['createdAt'];
        if (created is! Timestamp || !statuses.contains(data['status'])) continue;
        final DateTime at = created.toDate();
        if (at.isBefore(start) || !at.isBefore(endExclusive)) continue;
      }
      try {
        bookings.add(OnProviderOrderModel.fromJson(data));
      } catch (e) {
        log("getProviderBookingsCreatedBetween: booking ${doc.id} skipped ($e)");
      }
    }
    return bookings;
  }

  Future<OnProviderOrderModel?> getProviderOrderById(String? orderId) async {
    DocumentSnapshot<Map<String, dynamic>> userDocument = await firestore.collection(PROVIDER_ORDER).doc(orderId).get();
    if (userDocument.data() != null && userDocument.exists) {
      return OnProviderOrderModel.fromJson(userDocument.data()!);
    } else {
      return null;
    }
  }

  static sendPayoutMail({required String amount, required String payoutrequestid}) async {
    EmailTemplateModel? emailTemplateModel = await FireStoreUtils.getEmailTemplates(payoutRequest);

    String body = emailTemplateModel!.subject.toString();
    body = body.replaceAll("{userid}", MyAppState.currentUser!.id);

    String newString = emailTemplateModel.message.toString();
    newString = newString.replaceAll("{username}", MyAppState.currentUser!.firstName + " " + MyAppState.currentUser!.lastName);
    newString = newString.replaceAll("{userid}", MyAppState.currentUser!.id);
    newString = newString.replaceAll("{amount}", amountShow(amount: amount));
    newString = newString.replaceAll("{date}", DateFormat('dd-MM-yyyy').format(Timestamp.now().toDate()));
    newString = newString.replaceAll("{payoutrequestid}", payoutrequestid.toString());
    newString = newString.replaceAll("{usercontactinfo}", "${MyAppState.currentUser!.email}\n${MyAppState.currentUser!.phoneNumber}");
    await sendMail(subject: body, isAdmin: emailTemplateModel.isSendToAdmin, body: newString, recipients: [MyAppState.currentUser!.email]);
  }

  static Future<EmailTemplateModel?> getEmailTemplates(String type) async {
    EmailTemplateModel? emailTemplateModel;
    await firestore.collection(emailTemplates).where('type', isEqualTo: type).get().then((value) {
      print("------>");
      if (value.docs.isNotEmpty) {
        print(value.docs.first.data());
        emailTemplateModel = EmailTemplateModel.fromJson(value.docs.first.data());
      }
    });
    return emailTemplateModel;
  }

  static Future<bool> getFirestOrderOrNOt(OnProviderOrderModel orderModel) async {
    bool isFirst = true;
    await firestore.collection(PROVIDER_ORDER).where('authorID', isEqualTo: orderModel.authorID).where('section_id', isEqualTo: orderModel.sectionId).get().then((value) {
      if (value.size == 1) {
        isFirst = true;
      } else {
        isFirst = false;
      }
    });
    return isFirst;
  }

  static Future<SectionModel?> getSectionBySectionId(String uid) async {
    DocumentSnapshot<Map<String, dynamic>> userDocument = await firestore.collection(sections).doc(uid).get();
    if (userDocument.data() != null && userDocument.exists) {
      return SectionModel.fromJson(userDocument.data()!);
    } else {
      return null;
    }
  }

  static Future updateReferralAmount(OnProviderOrderModel orderModel) async {
    ReferralModel? referralModel;
    print(orderModel.authorID);
    print(orderModel.sectionId);
    await getSectionBySectionId(orderModel.sectionId.toString()).then((valueSection) async {
      await firestore.collection(REFERRAL).doc(orderModel.authorID).get().then((value) {
        if (value.data() != null) {
          referralModel = ReferralModel.fromJson(value.data()!);
        } else {
          return;
        }
      });

      print("refferealAMount----->${valueSection!.referralAmount.toString()}");
      print("refferealAMount----->${referralModel!.referralBy}");

      if (referralModel != null) {
        if (referralModel!.referralBy != null && referralModel!.referralBy!.isNotEmpty) {
          await firestore.collection(USERS).doc(referralModel!.referralBy).get().then((value) async {
            DocumentSnapshot<Map<String, dynamic>> userDocument = value;
            if (userDocument.data() != null && userDocument.exists) {
              try {
                User user = User.fromJson(userDocument.data()!);
                await firestore.collection(USERS).doc(user.id).update({"wallet_amount": user.walletAmount + double.parse(valueSection.referralAmount.toString())}).then((value) => print("north"));

                await FireStoreUtils.createPaymentId().then((value) async {
                  final paymentID = value;
                  await FireStoreUtils.topUpWalletAmountRefral(
                      paymentMethod: "Referral Amount", amount: double.parse(valueSection.referralAmount.toString()), id: paymentID, userId: referralModel!.referralBy);
                });
              } catch (error) {
                print(error);
                if (error.toString() == "Bad state: field does not exist within the DocumentSnapshotPlatform") {
                  print("does not exist");
                } else {
                  print("went wrong!!");
                }
              }
              print("data val");
            }
          });
        } else {
          return;
        }
      }
    });
  }

  static Future topUpWalletAmountRefral({String paymentMethod = "test", bool isTopup = true, required amount, required id, orderId = "", userId}) async {
    print("this is te payment id");
    print(id);
    print(userId);

    await firestore.collection(WALLET).doc(id).set({
      "user_id": userId,
      "payment_method": paymentMethod,
      "amount": amount,
      "id": id,
      "order_id": orderId,
      "isTopUp": isTopup,
      "payment_status": "success",
      "date": DateTime.now(),
      "transactionUser": "driver",
    }).then((value) {
      firestore.collection(WALLET).doc(id).get().then((value) {
        DocumentSnapshot<Map<String, dynamic>> documentData = value;
        print("nato");
        print(documentData.data());
      });
    });

    return "updated Amount".tr;
  }

  static Future<List<OnBoardingModel>> getOnBoardingList() async {
    List<OnBoardingModel> onBoardingModel = [];
    await firestore.collection("on_boarding").where("type", isEqualTo: "provider").get().then((value) {
      for (var element in value.docs) {
        OnBoardingModel documentModel = OnBoardingModel.fromJson(element.data());
        onBoardingModel.add(documentModel);
      }
    }).catchError((error) {
      log(error.toString());
    });
    return onBoardingModel;
  }

  static Future<WithdrawMethodModel?> getWithdrawMethod() async {
    WithdrawMethodModel? withdrawMethodModel;
    await firestore.collection('withdraw_method').where("userId", isEqualTo: MyAppState.currentUser!.id).get().then((value) async {
      if (value.docs.isNotEmpty) {
        withdrawMethodModel = WithdrawMethodModel.fromJson(value.docs.first.data());
      }
    });
    return withdrawMethodModel;
  }

  static Future<WithdrawMethodModel?> setWithdrawMethod(WithdrawMethodModel withdrawMethodModel) async {
    if (withdrawMethodModel.id == null) {
      withdrawMethodModel.id = Uuid().v4();
      withdrawMethodModel.id = MyAppState.currentUser!.id;
    }
    // getWithdrawMethod finds the document by userId: it was never written.
    if ((withdrawMethodModel.userId ?? '').isEmpty) withdrawMethodModel.userId = MyAppState.currentUser!.id;
    await firestore.collection('withdraw_method').doc(withdrawMethodModel.id).set(withdrawMethodModel.toJson()).then((value) async {});
    return withdrawMethodModel;
  }

  static Future<List<SectionModel>> getSections() async {
    List<SectionModel> sections = [];
    QuerySnapshot<Map<String, dynamic>> productsQuery = await firestore.collection(SECTION).where("isActive", isEqualTo: true).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        if (document.data()['name'] != "Banner") {
          sections.add(SectionModel.fromJson(document.data()));
        }
      } catch (e) {
        print('**-FireStoreUtils.getSection Parse error $e');
      }
    });

    return sections;
  }

  static Future<List<SubscriptionPlanModel>> getAllSubscriptionPlans(String sectionId) async {
    List<SubscriptionPlanModel> subscriptionPlanModels = [];
    await firestore.collection(subscriptionPlans).where("isCommissionPlan", isEqualTo: false).where("sectionId", isEqualTo: sectionId).where('isEnable', isEqualTo: true).get().then((value) async {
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
    print("=====>");
    await firestore.collection(subscriptionPlans).where("isCommissionPlan", isEqualTo: true).where("sectionId", isEqualTo: sectionId).where('isEnable', isEqualTo: true).get().then((value) async {
      if (value.docs.isNotEmpty) {
        for (var element in value.docs) {
          print("=====>");
          print(element.data());
          SubscriptionPlanModel subscriptionPlanModel = SubscriptionPlanModel.fromJson(element.data());
          subscriptionPlanModels.add(subscriptionPlanModel);
        }
      }
    });
    return subscriptionPlanModels;
  }

  static Future<SubscriptionPlanModel> setSubscriptionPlan(SubscriptionPlanModel subscriptionPlanModel) async {
    if (subscriptionPlanModel.id?.isEmpty == true) {
      subscriptionPlanModel.id = const Uuid().v4();
    }
    await firestore.collection(subscriptionPlans).doc(subscriptionPlanModel.id).set(subscriptionPlanModel.toJson()).then((value) async {});
    return subscriptionPlanModel;
  }

  static Future<bool?> setSubscriptionTransaction(SubscriptionHistoryModel subscriptionPlan) async {
    bool isAdded = false;
    await firestore.collection(subscriptionHistory).doc(subscriptionPlan.id).set(subscriptionPlan.toJson()).then((value) {
      isAdded = true;
    }).catchError((error) {
      log("Failed to update user: $error");
      isAdded = false;
    });
    return isAdded;
  }

  static Future<List<SubscriptionHistoryModel>> getSubscriptionHistory() async {
    List<SubscriptionHistoryModel> subscriptionHistoryList = [];
    await firestore.collection(subscriptionHistory).where('user_id', isEqualTo: MyAppState.currentUser!.id).orderBy('createdAt', descending: true).get().then((value) async {
      if (value.docs.isNotEmpty) {
        for (var element in value.docs) {
          SubscriptionHistoryModel subscriptionHistoryModel = SubscriptionHistoryModel.fromJson(element.data());
          subscriptionHistoryList.add(subscriptionHistoryModel);
        }
      }
    });
    return subscriptionHistoryList;
  }

  static Future<SectionModel?> getSectionsById(String sectionId) async {
    SectionModel? sectionModel;
    await firestore.collection(SECTION).doc(sectionId).get().then((value) {
      sectionModel = SectionModel.fromJson(value.data()!);
    });
    return sectionModel;
  }

  static Future<PayFastModel?> getPayFastSettingData() async {
    PayFastModel? payFastSettingData;
    await firestore.collection(Setting).doc("payFastSettings").get().then((payFastData) {
      try {
        payFastSettingData = PayFastModel.fromJson(payFastData.data()!);
      } catch (error) {
        debugPrint("error>>>122");
        debugPrint(error.toString());
      }
    });
    return payFastSettingData;
  }

  static Future<MercadoPagoModel?> getMercadoPagoSettingData() async {
    MercadoPagoModel? mercadoPagoDataModel;
    await firestore.collection(Setting).doc("MercadoPago").get().then((mercadoPago) {
      try {
        mercadoPagoDataModel = MercadoPagoModel.fromJson(mercadoPago.data()!);
      } catch (error) {
        debugPrint(error.toString());
      }
    });
    return mercadoPagoDataModel;
  }

  static Future<PayPalModel?> getPaypalSettingData() async {
    PayPalModel? paypalDataModel;
    await firestore.collection(Setting).doc("paypalSettings").get().then((paypalData) {
      try {
        paypalDataModel = PayPalModel.fromJson(paypalData.data()!);
      } catch (error) {
        debugPrint(error.toString());
      }
    });
    return paypalDataModel;
  }

  static Future<StripeSettingData?> getStripeSettingData() async {
    StripeSettingData? stripeSettingData;
    await firestore.collection(Setting).doc("stripeSettings").get().then((stripeData) {
      try {
        stripeSettingData = StripeSettingData.fromJson(stripeData.data()!);
      } catch (error) {
        debugPrint(error.toString());
      }
    });
    return stripeSettingData;
  }

  static Future<FlutterWaveModel?> getFlutterWaveSettingData() async {
    FlutterWaveModel? flutterWaveSettingData;
    await firestore.collection(Setting).doc("flutterWave").get().then((flutterWaveData) {
      try {
        flutterWaveSettingData = FlutterWaveModel.fromJson(flutterWaveData.data()!);
      } catch (error) {
        debugPrint("error>>>122");
        debugPrint(error.toString());
      }
    });
    return flutterWaveSettingData;
  }

  static Future<PayStackModel?> getPayStackSettingData() async {
    PayStackModel? payStackSettingData;
    await firestore.collection(Setting).doc("payStack").get().then((payStackData) {
      try {
        payStackSettingData = PayStackModel.fromJson(payStackData.data()!);
      } catch (error) {
        debugPrint("error>>>122");
        debugPrint(error.toString());
      }
    });
    return payStackSettingData;
  }

  static Future<PaytmModel?> getPaytmSettingData() async {
    PaytmModel? paytmSettingData;
    await firestore.collection(Setting).doc("PaytmSettings").get().then((paytmData) {
      try {
        paytmSettingData = PaytmModel.fromJson(paytmData.data()!);
      } catch (error) {
        debugPrint(error.toString());
      }
    });
    return paytmSettingData;
  }

  static Future<WalletSettingModel?> getWalletSettingData() async {
    WalletSettingModel? walletEnable;
    await firestore.collection(Setting).doc('walletSettings').get().then((walletSetting) {
      try {
        walletEnable = WalletSettingModel.fromJson(walletSetting.data()!);
      } catch (e) {
        debugPrint(e.toString());
      }
    });
    return walletEnable;
  }

  static Future<OrangeMoney?> getOrangeMoneySettingData() async {
    OrangeMoney? payStackSettingData;
    await firestore.collection(Setting).doc("orange_money_settings").get().then((payStackData) {
      try {
        payStackSettingData = OrangeMoney.fromJson(payStackData.data()!);
      } catch (error) {
        print(error.toString());
      }
    });
    return payStackSettingData;
  }

  static Future<Xendit?> getXenditSettingData() async {
    Xendit? payStackSettingData;
    await firestore.collection(Setting).doc("xendit_settings").get().then((payStackData) {
      try {
        payStackSettingData = Xendit.fromJson(payStackData.data()!);
      } catch (error) {
        print(error.toString());
      }
    });
    return payStackSettingData;
  }

  static Future<MidTrans?> getMidTransSettingData() async {
    MidTrans? payStackSettingData;
    await firestore.collection(Setting).doc("midtrans_settings").get().then((payStackData) {
      try {
        payStackSettingData = MidTrans.fromJson(payStackData.data()!);
      } catch (error) {
        print(error.toString());
      }
    });
    return payStackSettingData;
  }

  /// The hosted gateways' settings (MyCoolPay, MyPVIT, Sebpay), by
  /// `PaymentGateway` name, with the keys the app calls the gateway with
  /// (like every other gateway's settings). A document the admin removed (or
  /// one that could not be read) gives no entry and forgets its `regionIds`:
  /// nothing stale is kept.
  static Future<Map<String, HostedGatewaySettings>> getHostedGatewaySettings() async {
    final Map<String, HostedGatewaySettings> settings = {};
    await Future.wait(HostedGateways.all.map((g) async {
      Map<String, dynamic>? data;
      try {
        final doc = await firestore.collection(Setting).doc(g.settingsDoc).get();
        data = doc.exists ? doc.data() : null;
      } catch (error) {
        debugPrint(error.toString());
      }
      RegionService.rememberGatewayRegions(g.settingsDoc, data?['regionIds']);
      if (data != null) settings[g.method] = HostedGatewaySettings.fromJson(data, doc: g.settingsDoc);
    }));
    return settings;
  }

  static Future<RazorPayModel?> getRazorPayDemo() async {
    RazorPayModel? userModel;
    await firestore.collection(Setting).doc("razorpaySettings").get().then((user) {
      try {
        userModel = RazorPayModel.fromJson(user.data()!);
      } catch (e) {
        debugPrint('FireStoreUtils.getUserByID failed to parse user object ${user.id}');
      }
    });
    return userModel;
    //yield* razorPayStreamController.stream;
  }

  static Future<bool> userExistOrNot(String uid) async {
    bool isExist = false;

    await firestore.collection(USERS).doc(uid).get().then((value) {
      if (value.exists) {
        isExist = true;
      } else {
        isExist = false;
      }
    }).catchError((error) {
      log("Failed to check user exist: $error");
      isExist = false;
    });
    return isExist;
  }

  static Future<User?> getUserProfile(String uuid) async {
    User? userModel;
    await firestore.collection(USERS).doc(uuid).get().then((value) {
      if (value.exists) {
        userModel = User.fromJson(value.data()!);
        MyAppState.currentUser = userModel;
      }
    });
    return userModel;
  }

  /// The other party of a chat, looked up without touching
  /// [MyAppState.currentUser].
  ///
  /// [getUserProfile] assigns whatever it reads to `MyAppState.currentUser`,
  /// which is right for "load me" but wrong for "load the person I am talking
  /// to" — the chat screen used it and replaced the signed-in provider with the
  /// customer. It also only reads `users`, so a chat with a worker resolved to
  /// null and no push was ever sent (bug #3); workers live in [WORKERS].
  static Future<User?> getChatUser(String uuid) async {
    if (uuid.isEmpty || uuid == 'admin') return null;
    try {
      final DocumentSnapshot<Map<String, dynamic>> user = await firestore.collection(USERS).doc(uuid).get();
      if (user.exists && user.data() != null) return User.fromJson(user.data()!);
      final DocumentSnapshot<Map<String, dynamic>> worker = await firestore.collection(WORKERS).doc(uuid).get();
      if (worker.exists && worker.data() != null) return User.fromJson(worker.data()!);
    } catch (e) {
      log("getChatUser failed for $uuid: $e");
    }
    return null;
  }

  static Future addChat(ConversationModel conversationModel) async {
    return await firestore.collection(ChatWorker).doc(conversationModel.orderId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson()).then((document) {
      return conversationModel;
    });
  }

  static Future addInbox(InboxModel inboxModel) async {
    return await firestore.collection(ChatWorker).doc(inboxModel.orderId).set(inboxModel.toJson()).then((document) {
      return inboxModel;
    });
  }

  static StreamSubscription<QuerySnapshot>? orderChatSeenSubscription;

  /// The signed-in user's uid, '' when nobody is signed in
  /// ([getCurrentUid] throws then).
  static String _signedInUid() => auth.FirebaseAuth.instance.currentUser?.uid ?? '';

  /// The unread messages of the order chat [orderId] addressed to [me]
  /// (the signed-in user): `chat/{orderId}/thread` where `receiverId == me` and
  /// `seen == false`, at most [unreadBadgeQueryLimit]. Two equality filters,
  /// so no composite index is needed.
  static Query<Map<String, dynamic>> _unreadOrderChatQuery(String orderId, String me) => firestore
      .collection("chat")
      .doc(orderId)
      .collection("thread")
      .where('receiverId', isEqualTo: me)
      .where('seen', isEqualTo: false)
      .limit(unreadBadgeQueryLimit);

  /// Live unread count of one conversation of the inbox (badge on its row);
  /// 0 for an id that is not a document id or when nobody is signed in.
  static Stream<int> unreadOrderChatCount(String orderId) {
    final String id = orderId.trim();
    final String me = _signedInUid();
    if (id.isEmpty || id.contains('/') || me.isEmpty) return Stream<int>.value(0);
    return _unreadOrderChatQuery(id, me).snapshots().map((snapshot) => snapshot.size).handleError((Object e) => log("Unread chat count of $id not read: $e"));
  }

  /// Live unread count of the Help & Support thread (`chat/{me}/thread`,
  /// messages from the admin not seen yet), the same messages
  /// [setSeen] marks seen when the thread is open.
  static Stream<int> unreadAdminChatCount() {
    final String me = _signedInUid();
    if (me.isEmpty) return Stream<int>.value(0);
    return firestore
        .collection("chat")
        .doc(me)
        .collection("thread")
        .where('senderId', isEqualTo: adminType)
        .where('seen', isEqualTo: false)
        .limit(unreadBadgeQueryLimit)
        .snapshots()
        .map((snapshot) => snapshot.size)
        .handleError((Object e) => log("Unread support chat count not read: $e"));
  }

  /// Marks seen, while the conversation is open, every message of
  /// [orderId] addressed to the signed-in user -- the messages the inbox badge
  /// counts. Before, it marked every message not sent by the provider, so a
  /// customer's message to the booking's worker (same thread) was marked
  /// seen by the provider; and the listener was never cancelled, so messages
  /// arriving after the chat was closed were marked seen too and the badge
  /// could never show them. [stopSeenChatForOrder] ends it (ChatController.onClose).
  static void setSeenChatForOrder({required String orderId}) {
    orderChatSeenSubscription?.cancel();
    orderChatSeenSubscription = null;
    final String me = _signedInUid();
    if (orderId.trim().isEmpty || orderId.contains('/') || me.isEmpty) return;
    orderChatSeenSubscription = _unreadOrderChatQuery(orderId, me).snapshots().listen(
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

  static void stopSeenChatForOrder() {
    orderChatSeenSubscription?.cancel();
    orderChatSeenSubscription = null;
  }

  static StreamSubscription<QuerySnapshot>? adminChatSeenSubscription;

  static void setSeen() {
    final currentUserId = _signedInUid();
    adminChatSeenSubscription?.cancel();
    if (currentUserId.isEmpty) return;

    adminChatSeenSubscription = firestore.collection("chat").doc(currentUserId).collection("thread").where('senderId', isEqualTo: adminType).where('seen', isEqualTo: false).snapshots().listen(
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

  /// Stores the Notification Center copy of a push to a customer at
  /// `users/{customerId}/notifications/{id}` (.claude/CUSTOMER-NOTIFICATIONS.md)
  /// and returns its id for the push data, or null when the record was refused
  /// (then the push goes without `notificationId` and the customer app stores
  /// its own copy on receipt). Best effort: never throws, and waits at most
  /// [wait] for the server -- offline the write stays queued and the id is
  /// returned, so the push is never held up. Known limit: if that queued write
  /// is refused once it reaches the server, the push carries an id with no
  /// document and the customer app's fallback skips it, so that entry is
  /// lost; dropping the id on timeout would store it twice instead.
  static Future<String?> recordCustomerNotification({
    required String customerId,
    required String title,
    required String body,
    required String kind,
    required Map<String, String> data,
    Duration wait = const Duration(seconds: 4),
  }) async {
    try {
      final DocumentReference<Map<String, dynamic>> ref = firestore.collection(USERS).doc(customerId.trim()).collection(customerNotificationsCollection).doc();
      final Map<String, dynamic> record = buildCustomerNotificationRecord(id: ref.id, title: title, body: body, kind: kind, data: data)
        ..['createdAt'] = FieldValue.serverTimestamp();
      bool failed = false;
      final Future<void> write = ref.set(record).catchError((Object e) {
        failed = true;
        log("Customer notification '$kind' not stored: $e");
      });
      await write.timeout(wait, onTimeout: () {
        log("Customer notification '$kind' queued (no server answer yet).");
      });
      return failed ? null : ref.id;
    } catch (e) {
      log("Customer notification '$kind' not stored: $e");
      return null;
    }
  }
}
