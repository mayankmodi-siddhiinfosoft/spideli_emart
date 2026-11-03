import 'dart:typed_data';
import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/constant/show_toast_dialog.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/chat_video_container.dart';
import 'package:spideliworker/model/conversation_model.dart';
import 'package:spideliworker/model/currency_model.dart';
import 'package:spideliworker/model/inbox_model.dart';
import 'package:spideliworker/model/notification_model.dart';
import 'package:spideliworker/model/on_boarding_model.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/model/rating_model.dart';
import 'package:spideliworker/model/referral_model.dart';
import 'package:spideliworker/model/sectionModel.dart';
import 'package:spideliworker/model/topupTranHistory.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/customer_notification.dart';
import 'package:spideliworker/utils/product_service_commission.dart';
import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:spideliworker/utils/account_deletion.dart';
import 'package:spideliworker/utils/chat_unread.dart';
import 'package:spideliworker/utils/login_validation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';
import 'package:video_compress/video_compress.dart';

enum FirebaseEnv { defaultDb, staging }

/// Change this to switch between default / staging
const FirebaseEnv currentEnv = FirebaseEnv.defaultDb;

extension KnownFieldsWrite on DocumentReference<Map<String, dynamic>> {
  /// Writes only the top-level keys of [data] and leaves every other field
  /// untouched, so fields written by the admin panel (`regionId`,
  /// `isDocumentVerify`, ...) survive an app-side update.
  Future<void> setKnownFields(Map<String, dynamic> data) {
    return set(data, SetOptions(mergeFields: data.keys.map((key) => FieldPath([key])).toList()));
  }
}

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

  static Future<CurrencyModel?> getCurrency() async {
    CurrencyModel? currency;
    await firestore.collection(Currency).where("isActive", isEqualTo: true).get().then((value) {
      if (value.docs.isNotEmpty) {
        currency = CurrencyModel.fromJson(value.docs.first.data());
      }
    });
    return currency;
  }

  static Future<bool> isMaintenanceMode() async {
    bool isMaintenance = false;
    try {
      final value = await firestore.collection(Setting).doc('maintenance_settings').get();
      isMaintenance = value.data()?['isMaintenanceModeForWorker'] == true;
    } catch (e) {
      // Unreachable Firestore: treated as "not in maintenance" so start-up
      // carries on instead of throwing out of the splash redirect.
      log("isMaintenanceMode failed: $e");
    }
    return isMaintenance;
  }

  static Future<User?> getWorkerCurrentUser(String uid) async {
    DocumentSnapshot<Map<String, dynamic>> userDocument = await firestore.collection(WORKERS).doc(uid).get();
    if (userDocument.data() != null && userDocument.exists) {
      return User.fromJson(userDocument.data()!);
    } else {
      return null;
    }
  }

  static Future<User?> getUser(String uid) async {
    DocumentSnapshot<Map<String, dynamic>> userDocument = await firestore.collection(USERS).doc(uid).get();
    if (userDocument.data() != null && userDocument.exists) {
      return User.fromJson(userDocument.data()!);
    } else {
      return null;
    }
  }

  /// The other party of a chat. A worker talks to the customer and to its
  /// provider (both in [USERS]) but may also be handed another worker's id, so
  /// fall back to [WORKERS] rather than returning null and silently sending no
  /// push (bug #3).
  static Future<User?> getChatUser(String uid) async {
    if (uid.isEmpty || uid == 'admin') return null;
    try {
      final DocumentSnapshot<Map<String, dynamic>> user = await firestore.collection(USERS).doc(uid).get();
      if (user.exists && user.data() != null) return User.fromJson(user.data()!);
      final DocumentSnapshot<Map<String, dynamic>> worker = await firestore.collection(WORKERS).doc(uid).get();
      if (worker.exists && worker.data() != null) return User.fromJson(worker.data()!);
    } catch (e) {
      log("getChatUser failed for $uid: $e");
    }
    return null;
  }

  /// Credits the provider for a booking: what it earns, less the current admin
  /// commission and the Admin Product & Service Commission, each with its
  /// `wallet` row. Once per booking, whichever app or screen gets here first.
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
      await firestore.runTransaction<void>((transaction) async {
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
          transaction.update(userRef, {'wallet_amount': balance + settlement.credit - productService});
        }
        transaction.update(bookingRef, {
          TaskJob.tasksCredited: true,
          if (productService > 0) ProductServiceCommission.amountField: ProductServiceCommission.amountOf(booking) + productService,
        });
      });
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
      await firestore.runTransaction<void>((transaction) async {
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
          transaction.update(userRef, {'wallet_amount': balance + due});
        }
        transaction.update(bookingRef, {'extraChargesCredited': paid});
      });
    } catch (e) {
      log("Extra charges credit failed for ${order.id}: $e");
    }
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
      await firestore.runTransaction<void>((transaction) async {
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
        // Only the wallet field: a full set with the worker's User model erased
        // every provider field it does not know. A balance stored as text
        // (older panel writes) reads as its number.
        if (userSnap.exists) {
          final num balance = num.tryParse('${userSnap.data()?['wallet_amount'] ?? 0}') ?? 0;
          transaction.update(userRef, {'wallet_amount': balance + credit - adminCommission - productService});
        }
        transaction.update(bookingRef, {
          'providerCredited': true,
          if (extrasInCredit > 0) 'extraChargesCredited': extrasInCredit,
          if (productService > 0) ProductServiceCommission.amountField: productService,
        });
      });
    } catch (e) {
      log("Provider credit failed for ${order.id}: $e");
    }
  }

  static Future<User?> updateCurrentUser(User user) async {
    // Known fields only, so panel-written fields (regionId, isDocumentVerify)
    // survive a profile / online-status save. Never `fcmToken`: the copy in
    // memory is the one read at start-up, so an online toggle or a new photo
    // wrote an old (on iOS: empty) token over the one NotificationService had
    // just stored, and the worker stopped receiving pushes. Only
    // NotificationService writes the token.
    final Map<String, dynamic> data = user.toJson()..remove('fcmToken');
    return await firestore.collection(WORKERS).doc(user.id).setKnownFields(data).then((document) {
      return user;
    });
  }

  /// The signed-in worker, null when the account has no worker document, or
  /// a friendly message (a translation key, see [LoginValidation]) when the
  /// sign-in failed. Firebase's own error text is never returned.
  static Future<dynamic> loginWithEmailAndPassword(String email, String password) async {
    try {
      auth.UserCredential result = await auth.FirebaseAuth.instance.signInWithEmailAndPassword(email: email, password: password);
      DocumentSnapshot<Map<String, dynamic>> documentSnapshot = await firestore.collection(WORKERS).doc(result.user?.uid ?? '').get();
      User? user;

      if (documentSnapshot.exists) {
        user = User.fromJson(documentSnapshot.data() ?? {});
        // The FCM token is stored after login by
        // NotificationService.syncTokenToUserDoc (LoginController). Reading it
        // here threw on iOS before the APNs token arrived, which reported a
        // successful sign-in as "Login failed".
        return user;
      }
    } on auth.FirebaseAuthException catch (exception, s) {
      log('$exception$s');
      // One message for a wrong email, a wrong password or both
      // ('invalid-credential' used to give "Unexpected firebase error").
      return LoginValidation.authErrorMessage(exception.code);
    } on FirebaseException catch (exception, s) {
      // The worker document read ('unavailable' when offline).
      log('$exception$s');
      return LoginValidation.authErrorMessage(exception.code);
    } catch (e, s) {
      log('$e$s');
      return LoginValidation.genericError;
    }
  }

  static Future<Center> getPlaceHolderImage() async {
    var collection = firestore.collection(Setting);
    var docSnapshot = await collection.doc('placeHolderImage').get();
    Map<String, dynamic>? data = docSnapshot.data();
    var value = data?['image'];
    placeholderImage = value;
    return const Center();
  }

  static Future<String> uploadUserImageToFireStorage(File image, String userID) async {
    Reference upload = storage.child('$STORAGE_ROOT/images/$userID.png');
    UploadTask uploadTask = upload.putFile(image);
    var downloadUrl = await (await uploadTask.whenComplete(() {})).ref.getDownloadURL();
    return downloadUrl.toString();
  }

  /// Deletes the worker's account: its chats, then its `providers_workers`
  /// document, and its Firebase sign-in last ([AccountDeletion]) - the data
  /// can only be deleted while signed in. A failure to delete the sign-in
  /// used to be only logged, leaving the email taken.
  static Future<AccountDeletionOutcome> deleteUser() async {
    final String uid = auth.FirebaseAuth.instance.currentUser!.uid;
    try {
      // Awaited, every one: once the sign-in is gone, a delete still under
      // way would be refused.
      for (final String field in ["customerId", "restaurantId"]) {
        final chats = await firestore.collection(ChatWorker).where(field, isEqualTo: uid).get();
        for (var chat in chats.docs) {
          final QuerySnapshot<Map<String, dynamic>> thread = await chat.reference.collection('thread').get();
          await Future.wait(thread.docs.map((doc) => doc.reference.delete()));
          await chat.reference.delete();
        }
      }

      await firestore.collection(WORKERS).doc(uid).delete();
    } catch (e, s) {
      log('FireStoreUtils.deleteUser $e $s');
      return AccountDeletionOutcome.failed;
    }
    final bool signInDeleted = await AccountDeletion.deleteSignIn();
    return signInDeleted ? AccountDeletionOutcome.deleted : AccountDeletionOutcome.signInKept;
  }

  static String getCurrentUid() {
    return auth.FirebaseAuth.instance.currentUser!.uid;
  }

  static Future<User?> getProviderUser(String uid) async {
    DocumentSnapshot<Map<String, dynamic>> userDocument = await firestore.collection(USERS).doc(uid).get();
    if (userDocument.data() != null && userDocument.exists) {
      return User.fromJson(userDocument.data()!);
    } else {
      return null;
    }
  }

  /// Job status writes: only the given fields of `provider_orders/{id}`, so
  /// every other field (regionId, panel fields, the customer's author map)
  /// is left as it is.
  /// Adds one extra charge to booking [orderId], after the ones it already
  /// has. Read and written in one transaction, so a charge the provider or
  /// another worker adds at the same moment is never overwritten.
  static Future<void> addExtraCharge(String orderId, ExtraCharge charge) async {
    final DocumentReference<Map<String, dynamic>> ref = firestore.collection(PROVIDER_ORDER).doc(orderId);
    await firestore.runTransaction<void>((transaction) async {
      final DocumentSnapshot<Map<String, dynamic>> snapshot = await transaction.get(ref);
      final Map<String, dynamic>? data = snapshot.data();
      if (data == null) throw StateError('booking $orderId not found');
      transaction.update(ref, ExtraCharge.addTo(data, charge));
    });
  }

  static Future<void> updateOrderFields(String orderId, Map<String, dynamic> data) async {
    await firestore.collection(PROVIDER_ORDER).doc(orderId).update(data);
  }

  static Future<String> uploadCompletionPhoto(File image, String orderId) async {
    final Reference upload = storage.child('$STORAGE_ROOT/jobCompletion/$orderId/${const Uuid().v4()}.jpg');
    final TaskSnapshot task = await upload.putFile(image, SettableMetadata(contentType: 'image/jpeg'));
    return task.ref.getDownloadURL();
  }

  /// Customer signature captured on "Complete" (PNG), stored as
  /// `provider_orders.completionSignature`.
  static Future<String> uploadCompletionSignature(Uint8List png, String orderId) async {
    final Reference upload = storage.child('$STORAGE_ROOT/jobCompletion/$orderId/signature_${const Uuid().v4()}.png');
    final TaskSnapshot task = await upload.putData(png, SettableMetadata(contentType: 'image/png'));
    return task.ref.getDownloadURL();
  }

  /// The worker's bookings created in [start, endExclusive) in [statuses],
  /// for the booking history PDF export.
  ///
  /// Same filters as the Jobs list (`workerId` == the worker, `status` in the
  /// tab statuses, ordered by `createdAt`), bounded by a `createdAt` range so
  /// only the period is read. The range sits on the field the list already
  /// orders by, so it is served by the list's own index. Should that index
  /// be missing anyway (failed-precondition), the bookings are read by
  /// `workerId` alone and filtered here.
  static Future<List<OnProviderOrderModel>> getWorkerBookingsInPeriod({
    required String workerId,
    required List<String> statuses,
    required DateTime start,
    required DateTime endExclusive,
  }) async {
    final CollectionReference<Map<String, dynamic>> orders = firestore.collection(PROVIDER_ORDER);
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
    try {
      docs = (await orders
              .where('workerId', isEqualTo: workerId)
              .where('status', whereIn: statuses)
              .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
              .where('createdAt', isLessThan: Timestamp.fromDate(endExclusive))
              .orderBy('createdAt', descending: true)
              .get())
          .docs;
    } on FirebaseException catch (e) {
      if (e.code != 'failed-precondition') rethrow;
      log('getWorkerBookingsInPeriod: index missing, filtering in the app: ${e.message}');
      docs = (await orders.where('workerId', isEqualTo: workerId).get()).docs;
    }
    final List<OnProviderOrderModel> result = [];
    for (final QueryDocumentSnapshot<Map<String, dynamic>> doc in docs) {
      final Map<String, dynamic> data = doc.data();
      final dynamic createdAt = data['createdAt'];
      if (createdAt is! Timestamp || !statuses.contains(data['status'])) continue;
      final DateTime created = createdAt.toDate();
      if (created.isBefore(start) || !created.isBefore(endExclusive)) continue;
      try {
        final OnProviderOrderModel order = OnProviderOrderModel.fromJson(data);
        if (order.id.isEmpty) order.id = doc.id;
        result.add(order);
      } catch (e) {
        log('getWorkerBookingsInPeriod: booking ${doc.id} not readable: $e');
      }
    }
    return result;
  }

  static Future<List<RatingModel>> getReviewByProviderServiceId(String serviceId) async {
    List<RatingModel> providerReview = [];

    QuerySnapshot<Map<String, dynamic>> reviewQuery = await firestore.collection(Order_Rating).where('orderid', isEqualTo: serviceId).where('driverId', isEqualTo: MyAppState.currentUser!.id).get();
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

  static Future addInbox(InboxModel inboxModel) async {
    return await firestore.collection(ChatWorker).doc(inboxModel.orderId).set(inboxModel.toJson()).then((document) {
      return inboxModel;
    });
  }

  static Future addChat(ConversationModel conversationModel) async {
    return await firestore.collection(ChatWorker).doc(conversationModel.orderId).collection("thread").doc(conversationModel.id).set(conversationModel.toJson()).then((document) {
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

  static Future<ChatVideoContainer?> uploadChatVideoToFireStorage(File video) async {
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
                  await FireStoreUtils.topUpWalletAmountRefral(paymentMethod: "wallet", amount: double.parse(valueSection.referralAmount.toString()), id: paymentID, userId: referralModel!.referralBy);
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

  static Future createPaymentId({collectionName = "wallet"}) async {
    DocumentReference documentReference = firestore.collection(collectionName).doc();
    final paymentId = documentReference.id;
    return paymentId;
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
      "note": "Referral Amount",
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
    await firestore.collection("on_boarding").where("type", isEqualTo: "worker").get().then((value) {
      for (var element in value.docs) {
        OnBoardingModel documentModel = OnBoardingModel.fromJson(element.data());
        onBoardingModel.add(documentModel);
      }
    }).catchError((error) {
      log(error.toString());
    });
    return onBoardingModel;
  }

  static late StreamSubscription<QuerySnapshot> adminChatSeenSubscription;

  static void setSeen() {
    final currentUserId = FireStoreUtils.getCurrentUid();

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
    adminChatSeenSubscription.cancel();
  }

  /// Marks every message of the order chat [orderId] addressed to this worker
  /// as seen, live, for as long as the returned subscription runs: the chat
  /// screen holds it and cancels it when it closes (ChatController.onClose).
  ///
  /// Before, one static subscription was started per opened chat and never
  /// cancelled, so a conversation kept being marked seen after the worker had
  /// left it (its inbox unread badge could never show), and its
  /// `senderId != me` + `seen` query needed a composite index. The filter is
  /// now exactly the badge's (`receiverId == me`, `seen == false`,
  /// lib/utils/chat_unread.dart): equality filters only, no composite index.
  /// Returns null when there is no order id or no signed-in worker.
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? markOrderChatSeen({required String orderId}) {
    final String threadId = orderId.trim();
    // getCurrentUid() throws when nobody is signed in.
    final String me = auth.FirebaseAuth.instance.currentUser?.uid ?? '';
    if (threadId.isEmpty || threadId.contains('/') || me.isEmpty) return null;
    return _unreadOrderChatQuery(threadId, me).snapshots().listen(
      (querySnapshot) async {
        if (querySnapshot.docs.isEmpty) return;
        final WriteBatch batch = firestore.batch();
        for (final doc in querySnapshot.docs) {
          batch.update(doc.reference, {'seen': true});
        }
        try {
          await batch.commit();
        } catch (e) {
          log('chat: messages not marked seen: $e');
        }
      },
      onError: (error) {
        log(error.toString());
      },
    );
  }

  /// The messages of `chat/{threadId}/thread` addressed to [me] and not seen,
  /// at most [chatUnreadQueryLimit] (lib/utils/chat_unread.dart).
  static Query<Map<String, dynamic>> _unreadOrderChatQuery(String threadId, String me) {
    return firestore.collection(ChatWorker).doc(threadId).collection("thread").where('receiverId', isEqualTo: me).where('seen', isEqualTo: false).limit(chatUnreadQueryLimit);
  }

  /// The live unread count of one inbox conversation for the signed-in worker
  /// (`.claude/CUSTOMER-NOTIFICATIONS.md` 2): a listener on at most
  /// [chatUnreadQueryLimit] unread messages addressed to the worker, never the
  /// whole thread. A conversation without a usable id, or a read error, is 0.
  static Stream<int> orderChatUnreadCount(String? orderId) {
    final String threadId = orderId?.trim() ?? '';
    // getCurrentUid() throws when nobody is signed in.
    final String me = auth.FirebaseAuth.instance.currentUser?.uid ?? '';
    if (threadId.isEmpty || threadId.contains('/') || me.isEmpty) return Stream<int>.value(0);
    return _unreadOrderChatQuery(threadId, me)
        .snapshots()
        .map((snapshot) => unreadChatCount(snapshot.docs.map((d) => d.data()), me))
        .handleError((Object error) => log('chat: unread count not read: $error'));
  }

  // ------------------------------------------------ customer notifications --

  /// A new id for `users/{customerId}/notifications` (Firestore auto id; no
  /// read or write).
  static String newCustomerNotificationId(String customerId) {
    return firestore.collection(USERS).doc(customerId.trim()).collection(customerNotificationsCollection).doc().id;
  }

  /// Writes the customer's Notification Center record
  /// (`.claude/CUSTOMER-NOTIFICATIONS.md` 1) with a server `createdAt`. A
  /// `set` on the given id, so a retry of the same push writes it once.
  static Future<void> recordCustomerNotification(String customerId, String notificationId, Map<String, dynamic> record) {
    return firestore
        .collection(USERS)
        .doc(customerId.trim())
        .collection(customerNotificationsCollection)
        .doc(notificationId)
        .set(<String, dynamic>{...record, 'createdAt': FieldValue.serverTimestamp()});
  }
}
