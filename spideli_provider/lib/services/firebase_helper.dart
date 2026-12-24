import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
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
import 'package:spideliprovider/utils/email_verification.dart';
import 'package:spideliprovider/utils/legal_text.dart';
import 'package:spideliprovider/utils/product_service_commission.dart';
import 'package:spideliprovider/utils/provider_credit_reversal.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/booking_response.dart';
import 'package:spideliprovider/utils/booking_settlement.dart';
import 'package:spideliprovider/utils/plan_purchase.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:spideliprovider/utils/receipt_signature.dart';
import 'package:spideliprovider/utils/login_validation.dart';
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
import 'package:spideliprovider/utils/service_names.dart';

/// Update of an existing document that writes only [data]'s keys (contract
/// lesson 2): a full `set(model.toJson())` would delete every field the model
/// doesn't know, such as the panel's `regionId`. Creates the doc if missing.
extension SetKnownFields on DocumentReference<Map<String, dynamic>> {
  Future<void> setKnownFields(Map<String, dynamic> data) {
    return set(data, SetOptions(mergeFields: data.keys.map((k) => FieldPath([k])).toList()));
  }
}

/// The worker was deleted (spec F30) while the list showing them was open.
class WorkerGoneException implements Exception {
  const WorkerGoneException();

  static const String text = 'This worker no longer exists.';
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
    TransactionGuard.db = () => firestore;
    ReceiptSignature.db = () => firestore;
  }

  /// A step a transaction needs before it is sent (a read, an upload): without
  /// an answer in time nothing was sent, so it is being offline, not an unknown
  /// result.
  static Future<T> beforeSending<T>(Future<T> Function() step, {Duration limit = const Duration(seconds: 10)}) async {
    try {
      return await step().timeout(limit);
    } catch (e) {
      if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) throw const OfflineException();
      rethrow;
    }
  }

  static Reference storage = FirebaseStorage.instance.ref();
  static FirebaseMessaging firebaseMessaging = FirebaseMessaging.instance;

  /// [acceptedTerms]: the sign-up's box was ticked (spec F51).
  static firebaseSignUpWithEmailAndPassword(String emailAddress, String password, File? image, String firstName, String lastName, String mobile, bool? auto_approve_restaurant,
      {bool acceptedTerms = false}) async {
    try {
      auth.UserCredential result = await auth.FirebaseAuth.instance.createUserWithEmailAndPassword(email: emailAddress, password: password);
      // Spec F39: the admin may ask new e-mail provider accounts to confirm
      // the address first. Read while signed in; unreadable = off.
      final bool mustConfirm = await EmailVerification.requiredAtSignUp(EmailVerification.providers);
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
          emailVerificationRequired: mustConfirm,
          profilePictureURL: profilePicUrl);
      String? errorMessage = await firebaseCreateNewUser(user, acceptedTerms: acceptedTerms);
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

  /// [acceptedTerms]: a sign-up whose box was ticked. The acceptance is saved
  /// with the server's time in the same write as the profile (spec F51).
  static Future<String?> firebaseCreateNewUser(User user, {bool acceptedTerms = false}) async => await firestore
      .collection(USERS)
      .doc(user.id)
      .set({...user.toJson(), if (acceptedTerms) LegalText.acceptedAtField: FieldValue.serverTimestamp()})
      .then((value) => null, onError: (e) => e);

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
  ///
  /// [create] only at sign-up. Otherwise an `update`: a profile deleted
  /// meanwhile (spec F30) is not created again, and null is returned.
  /// [acceptedTerms] only with [create], when the sign-up's box was ticked.
  static Future<User?> updateCurrentUser(User user, {bool create = false, bool acceptedTerms = false}) async {
    final Map<String, dynamic> data = user.toJson();
    final String? token = tokenForUserWrite(
      deviceToken: user.id == _signedInUid() ? NotificationService.deviceToken : null,
      modelToken: user.fcmToken,
    );
    if (token == null) {
      data.remove('fcmToken');
    } else {
      data['fcmToken'] = token;
      user.fcmToken = token;
    }
    // The balance moves only through its own transactions: a profile save
    // from a copy loaded earlier wrote an old balance back.
    if (!create) data.remove('wallet_amount');
    // Spec F51: the acceptance, with the server's time, in the same write as
    // the new profile. The model keeps none, so a later save leaves it alone.
    if (acceptedTerms) data[LegalText.acceptedAtField] = FieldValue.serverTimestamp();
    final DocumentReference<Map<String, dynamic>> ref = firestore.collection(USERS).doc(user.id);
    if (create) {
      await ref.setKnownFields(data);
    } else if (!await updateIfExists(ref, data)) {
      return null;
    }
    return user;
  }

  /// `update` of [ref], false when the document does not exist (deleted,
  /// spec F30): nothing is created then.
  static Future<bool> updateIfExists(DocumentReference<Map<String, dynamic>> ref, Map<String, dynamic> data) async {
    try {
      await ref.update(data);
      return true;
    } on FirebaseException catch (e) {
      if (e.code != 'not-found') rethrow;
      log('${ref.path} no longer exists: nothing written');
      return false;
    }
  }

  /// Whether `[collection]/[uid]` is gone, asked of the server: true or false,
  /// null when it cannot be told now (offline). A read that may come from the
  /// cache never decides a sign-out.
  static Future<bool?> goneOnServer(String collection, String uid) async {
    if (uid.isEmpty) return null;
    try {
      return !(await firestore.collection(collection).doc(uid).get(const GetOptions(source: Source.server)).timeout(const Duration(seconds: 15))).exists;
    } catch (e) {
      log('goneOnServer $collection/$uid: $e');
      return null;
    }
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

  /// Writes [data] into `users/{uid}`. [create] only at sign-up (the
  /// document may not exist yet); otherwise a deleted profile is skipped.
  static Future<void> writeUserFields(String uid, Map<String, dynamic> data, {bool create = false}) async {
    if (uid.isEmpty || data.isEmpty) return;
    final DocumentReference<Map<String, dynamic>> ref = firestore.collection(USERS).doc(uid);
    create ? await ref.setKnownFields(data) : await updateIfExists(ref, data);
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

  /// The ids of the signed-in provider's services.
  static Future<List<String>> getProviderServiceIds() async {
    final QuerySnapshot<Map<String, dynamic>> services = await firestore.collection(PROVIDERS_SERVICES).where('author', isEqualTo: MyAppState.currentUser!.id).get();
    return [for (final doc in services.docs) doc.id];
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

  static String getCurrentUid() {
    return auth.FirebaseAuth.instance.currentUser!.uid;
  }

  /// Adds one extra charge to booking [orderId], after the ones it already
  /// has, and returns it. Read and written in one transaction, so a charge
  /// someone else adds at the same moment is never overwritten. A retry is the
  /// same charge (its `addedAt` is the attempt's id) and is never added twice.
  static Future<ExtraCharge> addExtraCharge(String orderId, {required double amount, required String description, void Function(ExtraCharge charge)? onLate}) async {
    final DocumentReference<Map<String, dynamic>> ref = firestore.collection(PROVIDER_ORDER).doc(orderId);
    final String scope = 'extra:$orderId:$amount:$description';
    await settleOthers('extra:$orderId:', scope);
    final String id = AttemptIds.of(scope, () => '${DateTime.now().microsecondsSinceEpoch}');
    final ExtraCharge charge = ExtraCharge(amount: amount, description: description, addedAt: Timestamp.fromMicrosecondsSinceEpoch(int.parse(id)));
    await TransactionGuard.run<void>(
      () => firestore.runTransaction<void>((transaction) async {
        final DocumentSnapshot<Map<String, dynamic>> snapshot = await transaction.get(ref);
        final Map<String, dynamic>? data = snapshot.data();
        if (data == null) throw StateError('booking $orderId not found');
        if ((ExtraCharge.tryParseList(data['extraChargesList']) ?? const []).any(charge.sameAs)) return;
        transaction.update(ref, ExtraCharge.addOnce(data, charge, id));
      }, timeout: TransactionGuard.firestoreLimit),
      scope: scope,
      id: id,
      label: 'Extra charge',
      checks: [GuardCheck('$PROVIDER_ORDER/$orderId', field: ExtraCharge.proofField(id), values: const ['true'])],
      onLate: onLate == null ? null : () => onLate(charge),
    );
    return charge;
  }

  /// The form was changed and sent again while its earlier content (a [prefix]
  /// scope other than [scope]) has no answer: nothing more is sent before that
  /// is known, or both would be added.
  static Future<void> settleOthers(String prefix, String scope) async {
    List<PendingTransaction> others() => [for (final p in TransactionGuard.pending) if (p.scope.startsWith(prefix) && p.scope != scope) p];
    final List<PendingTransaction> earlier = others();
    if (earlier.isEmpty) return;
    await TransactionGuard.requireOnline();
    await TransactionGuard.settlePending();
    if (others().isNotEmpty) throw const UnconfirmedException();
    for (final p in earlier) {
      if (AttemptIds.open(p.scope) == null) throw AlreadyDoneException(p.id);
    }
  }

  /// A step of the job that moves no money by itself (Assign to Myself, On
  /// Going, Stop Time): writes only [fields], unless the booking is [done]
  /// already (an earlier attempt, another device). A booking that ended throws
  /// [BookingClosedException].
  static Future<void> changeBooking(
    String orderId,
    Map<String, dynamic> fields, {
    required String scope,
    required bool Function(Map<String, dynamic> stored) done,
    required GuardCheck check,
    FutureOr<void> Function()? onLate,
  }) async {
    final DocumentReference<Map<String, dynamic>> ref = firestore.collection(PROVIDER_ORDER).doc(orderId);
    await TransactionGuard.run<void>(
      () => firestore.runTransaction<void>((transaction) async {
        final Map<String, dynamic>? stored = (await transaction.get(ref)).data();
        if (stored == null) throw const BookingClosedException('');
        if (done(stored)) return;
        if (const [ORDER_STATUS_CANCELLED, ORDER_STATUS_REJECTED, ORDER_STATUS_COMPLETED].contains(stored['status'])) throw BookingClosedException('${stored['status']}');
        transaction.update(ref, fields);
      }, timeout: TransactionGuard.firestoreLimit),
      scope: scope,
      id: orderId,
      label: 'Booking',
      checks: [check],
      onLate: onLate,
    );
  }

  /// Provider Accept, in ONE transaction, only while the booking is still "Order
  /// Placed" ([providerCanRespondToBooking]): the status, the credit of a
  /// fixed-price booking ([BookingSettlement.service]; an hourly one is credited
  /// at completion) and, with [countOnPlan], one booking less on the provider's
  /// plan, on the account and each of its services. Otherwise nothing is written
  /// and [BookingClosedException] is thrown. Its money refused by the server, see
  /// [BookingSettlement.send].
  static Future<void> acceptBooking(OnProviderOrderModel order, {required Timestamp newScheduleDateTime, required bool countOnPlan, FutureOr<void> Function()? onLate}) async {
    final String providerId = order.provider.author.toString();
    final DocumentReference<Map<String, dynamic>> bookingRef = firestore.collection(PROVIDER_ORDER).doc(order.id);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(providerId);
    final List<String> services = countOnPlan ? await beforeSending(getProviderServiceIds) : const [];
    final bool fixed = order.provider.priceUnit == "Fixed";
    const List<String> accepted = [ORDER_STATUS_ACCEPTED, ORDER_STATUS_ASSIGNED, ORDER_STATUS_ONGOING, ORDER_STATUS_COMPLETED];
    num? balance;
    String? ordersLeft;
    // The commit's answer lost, the SDK runs the transaction again and finds its
    // own status.
    bool sent = false;

    Future<void> write({required bool money}) => firestore.runTransaction<void>((transaction) async {
          final Map<String, dynamic>? stored = (await transaction.get(bookingRef)).data();
          final String status = '${stored?['status'] ?? ''}';
          if (sent && status == ORDER_STATUS_ACCEPTED) return;
          if (stored == null || !providerCanRespondToBooking(status)) throw BookingClosedException(status);
          final BookingSettlement settlement = BookingSettlement(order, stored);
          if (money) {
            final DocumentSnapshot<Map<String, dynamic>> provider = await transaction.get(userRef);
            if (fixed) settlement.service();
            ordersLeft = countOnPlan ? _ordersLeftAfterOne(provider.data()) : null;
            final List<DocumentReference<Map<String, dynamic>>> stillThere = ordersLeft == null ? const [] : await _existingServices(transaction, services);
            balance = settlement.writeTo(transaction, firestore, provider, also: {'subscriptionTotalOrders': ?ordersLeft});
            for (final ref in stillThere) {
              transaction.update(ref, _serviceFields({'subscriptionTotalOrders': ordersLeft}));
            }
          }
          sent = true;
          transaction.update(bookingRef, {'status': ORDER_STATUS_ACCEPTED, 'newScheduleDateTime': newScheduleDateTime, ...settlement.fields});
        }, timeout: TransactionGuard.firestoreLimit);

    void keep() {
      if (providerId != MyAppState.currentUser?.id) return;
      if (balance != null) MyAppState.currentUser?.walletAmount = balance!;
      if (ordersLeft != null) MyAppState.currentUser?.subscriptionTotalOrders = ordersLeft;
    }

    await BookingSettlement.send(
      write,
      parts: [
        if (fixed) (step: 'Provider credit', alone: ({required bool fresh}) async => balance = await BookingSettlement.alone(firestore, order, (s) => s.service(), statuses: accepted)),
        // Not recognisable as done: only with a status this attempt wrote.
        if (countOnPlan)
          (
            step: 'Plan booking',
            alone: ({required bool fresh}) async {
              if (!fresh) return;
              ordersLeft = await firestore.runTransaction<String?>((transaction) async {
                final String? left = _ordersLeftAfterOne((await transaction.get(userRef)).data());
                if (left == null) return null;
                final List<DocumentReference<Map<String, dynamic>>> stillThere = await _existingServices(transaction, services);
                transaction.update(userRef, {'subscriptionTotalOrders': left});
                for (final ref in stillThere) {
                  transaction.update(ref, _serviceFields({'subscriptionTotalOrders': left}));
                }
                return left;
              }, timeout: TransactionGuard.firestoreLimit);
            },
          ),
      ],
      scope: 'accept:${order.id}',
      id: order.id,
      checks: [GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'status', values: accepted)],
      onLate: () async {
        keep();
        await onLate?.call();
      },
    );
    keep();
  }

  /// `subscriptionTotalOrders` after one more booking; null when the account has
  /// no plan, or one without a limit ('-1').
  static String? _ordersLeftAfterOne(Map<String, dynamic>? user) {
    if (user == null || user['subscription_plan'] == null) return null;
    final int? left = int.tryParse('${user['subscriptionTotalOrders'] ?? ''}');
    return left == null || left == -1 ? null : '${left - 1}';
  }

  /// Provider Decline, in ONE transaction, only while the booking is still "Order
  /// Placed": the status with the reason's [fields] and, when [refund] is above
  /// zero, the customer's wallet row (its id the same on every attempt) and
  /// balance. Otherwise nothing is written and [BookingClosedException] is thrown.
  /// The refund refused by the server, see [BookingSettlement.send].
  static Future<void> declineBooking(OnProviderOrderModel order, {required Map<String, dynamic> fields, required double refund, FutureOr<void> Function()? onLate}) async {
    final String customerId = order.author.id;
    final String rowId = 'refund_ondemand_${order.id}';
    final DocumentReference<Map<String, dynamic>> bookingRef = firestore.collection(PROVIDER_ORDER).doc(order.id);
    final DocumentReference<Map<String, dynamic>> customerRef = firestore.collection(USERS).doc(customerId);
    final DocumentReference<Map<String, dynamic>> rowRef = firestore.collection(WALLET).doc(rowId);
    bool sent = false;

    void giveBack(Transaction transaction, DocumentSnapshot<Map<String, dynamic>> customer) {
      final TopupTranHistoryModel row = TopupTranHistoryModel(
          amount: refund,
          id: rowId,
          orderId: "",
          userId: customerId,
          date: Timestamp.now(),
          isTopup: true,
          paymentMethod: "Wallet",
          paymentStatus: "success",
          transactionUser: "customer",
          note: 'Booking amount Refund',
          serviceType: 'ondemand-service');
      transaction.set(rowRef, row.toJson());
      if (customer.exists) {
        final num balance = num.tryParse('${customer.data()?['wallet_amount'] ?? 0}') ?? 0;
        transaction.update(customerRef, {'wallet_amount': balance + refund});
      }
    }

    Future<void> write({required bool money}) => firestore.runTransaction<void>((transaction) async {
          final Map<String, dynamic>? stored = (await transaction.get(bookingRef)).data();
          final String status = '${stored?['status'] ?? ''}';
          if (sent && status == ORDER_STATUS_REJECTED) return;
          if (stored == null || !providerCanRespondToBooking(status)) throw BookingClosedException(status);
          final DocumentSnapshot<Map<String, dynamic>>? customer = money && refund > 0 ? await transaction.get(customerRef) : null;
          sent = true;
          if (customer != null) giveBack(transaction, customer);
          transaction.update(bookingRef, {'status': ORDER_STATUS_REJECTED, ...fields});
        }, timeout: TransactionGuard.firestoreLimit);

    Future<void> refundAlone({required bool readRow}) => firestore.runTransaction<void>((transaction) async {
          final Map<String, dynamic>? stored = (await transaction.get(bookingRef)).data();
          if (stored?['status'] != ORDER_STATUS_REJECTED) return;
          if (readRow && (await transaction.get(rowRef)).exists) return;
          giveBack(transaction, await transaction.get(customerRef));
        }, timeout: TransactionGuard.firestoreLimit);

    await BookingSettlement.send(
      write,
      parts: [
        if (refund > 0)
          (
            step: 'Refund',
            alone: ({required bool fresh}) async {
              try {
                await refundAlone(readRow: true);
              } on FirebaseException catch (e) {
                // The customer's row may be theirs alone to read: it is only
                // known to be missing right after the status.
                if (e.code != 'permission-denied' || !fresh) rethrow;
                await refundAlone(readRow: false);
              }
            },
          ),
      ],
      scope: 'decline:${order.id}',
      id: order.id,
      checks: [GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'status', values: const [ORDER_STATUS_REJECTED])],
      onLate: onLate,
    );
  }

  /// Completes the booking and credits the provider, in ONE transaction: never
  /// "Completed" without its credit ([BookingSettlement.completion]), unless the
  /// server refuses the credit ([BookingSettlement.send]). Returns false when it
  /// was completed before (by a worker, another device): then only what is still
  /// to be credited is. Tasks left to pay: [BookingNotReadyException].
  static Future<bool> completeBooking(OnProviderOrderModel order, {FutureOr<void> Function()? onLate}) async {
    final String providerId = order.provider.author.toString();
    final DocumentReference<Map<String, dynamic>> bookingRef = firestore.collection(PROVIDER_ORDER).doc(order.id);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(providerId);
    // Read outside the transaction: tasks left to pay stop the completion.
    final TaskSettlement? tasks = order.hasTasks
        ? await beforeSending(() async {
            final QuerySnapshot<Map<String, dynamic>> snapshot = await bookingRef.collection(TaskJob.tasks).get(const GetOptions(source: Source.server));
            return TaskSettlement.of(snapshot.docs.map((doc) => BookingTask.fromJson(doc.data(), id: doc.id)).toList());
          })
        : null;
    num? balance;
    bool first = true;
    bool sent = false;

    Future<void> write({required bool money}) => firestore.runTransaction<void>((transaction) async {
          final Map<String, dynamic>? stored = (await transaction.get(bookingRef)).data();
          final String status = '${stored?['status'] ?? ''}';
          if (stored == null || status == ORDER_STATUS_CANCELLED || status == ORDER_STATUS_REJECTED) throw BookingClosedException(status);
          final String? problem = status == ORDER_STATUS_COMPLETED ? null : TaskJob.completionProblem(stored);
          if (problem != null) throw BookingNotReadyException(problem);
          // Tasks added since the screen read it.
          if (TaskJob.isTaskJob(stored) && tasks == null) throw StateError('booking ${order.id} has tasks now');
          final BookingSettlement settlement = BookingSettlement(order, stored);
          final DocumentSnapshot<Map<String, dynamic>>? provider = money ? await transaction.get(userRef) : null;
          first = sent || status != ORDER_STATUS_COMPLETED;
          sent = true;
          if (provider != null) {
            settlement.completion(tasks);
            balance = settlement.writeTo(transaction, firestore, provider);
          }
          transaction.update(bookingRef, {'status': ORDER_STATUS_COMPLETED, ...settlement.fields});
        }, timeout: TransactionGuard.firestoreLimit);

    void keep() {
      if (balance != null && providerId == MyAppState.currentUser?.id) MyAppState.currentUser?.walletAmount = balance!;
    }

    BookingMoneyPart alone(String step, void Function(BookingSettlement settlement) part) => (
          step: step,
          alone: ({required bool fresh}) async => balance = await BookingSettlement.alone(firestore, order, part, statuses: const [ORDER_STATUS_COMPLETED]) ?? balance,
        );

    await BookingSettlement.send(
      write,
      parts: [
        alone('Provider credit', (s) => s.completion(null)),
        if (tasks != null) alone('Tasks credit', (s) => s.tasks(tasks)),
      ],
      scope: 'complete:${order.id}',
      id: order.id,
      checks: [GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'status', values: const [ORDER_STATUS_COMPLETED])],
      onLate: () async {
        keep();
        await onLate?.call();
      },
    );
    keep();
    return first;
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
      ShowToastDialog.showToast("${'Error: '.tr}${e.toString()}");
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

  /// The attempt of a withdrawal of [amount] by [method].
  static String withdrawScope(double amount, String method) => 'withdraw:$amount:$method';

  /// The payout request and its debit, in ONE transaction with the balance
  /// checked: never one without the other, and once per attempt (its id).
  /// Throws [InsufficientBalanceException] when the balance does not cover it.
  static Future<void> withdraw(WithdrawHistoryModel payout, {FutureOr<void> Function()? onLate}) async {
    final double amount = double.parse('${payout.amount}');
    final DocumentReference<Map<String, dynamic>> payoutRef = firestore.collection(PAYOUTS).doc(payout.id);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(payout.vendorID);
    final num? balance = await TransactionGuard.run<num?>(
      () => BookingSettlement.withProof(({required bool readProof}) => firestore.runTransaction<num?>((transaction) async {
        if (readProof && (await transaction.get(payoutRef)).exists) return null;
        final DocumentSnapshot<Map<String, dynamic>> user = await transaction.get(userRef);
        final num before = num.tryParse('${user.data()?['wallet_amount'] ?? 0}') ?? 0;
        if (amount <= 0 || before < amount) throw const InsufficientBalanceException();
        transaction.set(payoutRef, payout.toJson());
        transaction.update(userRef, {'wallet_amount': before - amount});
        return before - amount;
      }, timeout: TransactionGuard.firestoreLimit)),
      scope: withdrawScope(amount, payout.withdrawMethod),
      id: payout.id,
      label: 'Withdrawal',
      checks: [GuardCheck('$PAYOUTS/${payout.id}')],
      onLate: onLate,
    );
    if (balance != null && payout.vendorID == MyAppState.currentUser?.id) MyAppState.currentUser?.walletAmount = balance;
  }

  /// A platform plan taken for free or paid by wallet, in ONE transaction: the
  /// debit and its row (wallet only, with the balance checked), the plan on the
  /// account and on each of its services, and the history. Returns the new
  /// balance, null when it did not change or an earlier attempt went through.
  /// Throws [InsufficientBalanceException].
  static Future<num?> buyPlan(PlanPurchase purchase) {
    final DocumentReference<Map<String, dynamic>> historyRef = firestore.collection(subscriptionHistory).doc(purchase.id);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(purchase.user.id);
    return TransactionGuard.run<num?>(
      () => BookingSettlement.withProof(({required bool readProof}) => firestore.runTransaction<num?>((transaction) async {
        if (readProof && (await transaction.get(historyRef)).exists) return null;
        final DocumentSnapshot<Map<String, dynamic>> user = await transaction.get(userRef);
        final List<DocumentReference<Map<String, dynamic>>> services = await _existingServices(transaction, purchase.serviceIds);
        final Timestamp now = Timestamp.now();
        num? balance;
        if (purchase.byWallet) {
          final num before = num.tryParse('${user.data()?['wallet_amount'] ?? 0}') ?? 0;
          if (before < purchase.amount) throw const InsufficientBalanceException();
          balance = before - purchase.amount;
          transaction.set(firestore.collection(WALLET).doc(purchase.walletRowId), purchase.walletRow(now));
        }
        transaction.set(historyRef, purchase.history(now));
        for (final ref in services) {
          transaction.update(ref, _serviceFields(purchase.serviceFields(now)));
        }
        transaction.update(userRef, {...purchase.userFields(now), 'wallet_amount': ?balance});
        return balance;
      }, timeout: TransactionGuard.firestoreLimit)),
      scope: purchase.scope,
      id: purchase.id,
      label: 'Subscription',
      checks: [GuardCheck('$subscriptionHistory/${purchase.id}')],
    );
  }

  /// The services still there, read in the transaction: one deleted meanwhile is
  /// neither brought back nor a reason to refuse the rest.
  static Future<List<DocumentReference<Map<String, dynamic>>>> _existingServices(Transaction transaction, List<String> ids) async {
    final List<DocumentReference<Map<String, dynamic>>> existing = [];
    for (final String id in ids) {
      final DocumentReference<Map<String, dynamic>> ref = firestore.collection(PROVIDERS_SERVICES).doc(id);
      if ((await transaction.get(ref)).exists) existing.add(ref);
    }
    return existing;
  }

  /// An edited service takes the provider's own region (APP-SPEC-114 §8).
  static Map<String, dynamic> _serviceFields(Map<String, dynamic> fields) => {...fields, 'regionId': ?ownProviderRegionId()};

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
        // The document's id: a worker is edited and deleted by it.
        products.add(User.fromJson({...document.data(), 'id': document.id}));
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
    // `update`: a worker deleted meanwhile (spec F30) is not created again.
    if (!await updateIfExists(firestore.collection(WORKERS).doc(User.id), data)) throw const WorkerGoneException();

    return User;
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
    newString = newString.replaceAll("{date}", DateFormat('dd-MM-yyyy', 'en_US').format(Timestamp.now().toDate()));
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

  /// The customer's referrer gets the section's referral amount for this booking,
  /// ONCE: the `wallet` row (the same id in the Provider and the Worker app) and
  /// the balance, in one transaction.
  static Future<void> updateReferralAmount(OnProviderOrderModel orderModel) async {
    final SectionModel? section = await getSectionBySectionId(orderModel.sectionId.toString());
    final double amount = double.tryParse('${section?.referralAmount ?? ''}') ?? 0;
    if (amount <= 0) return;
    final Map<String, dynamic>? referral = (await firestore.collection(REFERRAL).doc(orderModel.authorID).get()).data();
    final String referrer = referral == null ? '' : (ReferralModel.fromJson(referral).referralBy ?? '').trim();
    if (referrer.isEmpty) return;
    final String rowId = 'referral_ondemand_${orderModel.id}';
    final DocumentReference<Map<String, dynamic>> rowRef = firestore.collection(WALLET).doc(rowId);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(referrer);
    await BookingSettlement.withProof<void>(({required bool readProof}) => firestore.runTransaction<void>((transaction) async {
      if (readProof && (await transaction.get(rowRef)).exists) return;
      final DocumentSnapshot<Map<String, dynamic>> user = await transaction.get(userRef);
      if (!user.exists) return;
      final num balance = num.tryParse('${user.data()?['wallet_amount'] ?? 0}') ?? 0;
      transaction.set(rowRef, {
        "user_id": referrer,
        "payment_method": "Referral Amount",
        "amount": amount,
        "id": rowId,
        "order_id": "",
        "isTopUp": true,
        "payment_status": "success",
        "date": DateTime.now(),
        "transactionUser": "driver",
      });
      transaction.update(userRef, {'wallet_amount': balance + amount});
    }));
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
    // F62: the services' French names, for the section picker, read
    // alongside the sections (never throws).
    final Future<void> names = ServiceNames.load(firestore);
    QuerySnapshot<Map<String, dynamic>> productsQuery = await firestore.collection(SECTION).where("isActive", isEqualTo: true).get();
    await Future.forEach(productsQuery.docs, (QueryDocumentSnapshot<Map<String, dynamic>> document) {
      try {
        // A section's kind is its serviceTypeFlag (the caller keeps the
        // on-demand ones), never its name, which the admin can change: an
        // on-demand section named "Banner" was left out. Only a section
        // saved without a flag keeps the old name test.
        final bool flagged = (document.data()['serviceTypeFlag'] ?? '').toString().trim().isNotEmpty;
        if (flagged || document.data()['name'] != "Banner") {
          sections.add(SectionModel.fromJson(document.data()));
        }
      } catch (e) {
        print('**-FireStoreUtils.getSection Parse error $e');
      }
    });

    await names;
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
  static String _signedInUid() {
    try {
      return auth.FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      // No Firebase app (tests).
      return '';
    }
  }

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
