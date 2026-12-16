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
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/customer_notification.dart';
import 'package:spideliworker/utils/booking_settlement.dart';
import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:spideliworker/utils/transaction_guard.dart';
import 'package:spideliworker/utils/receipt_signature.dart';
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

  static Future<CurrencyModel?> getCurrency() async {
    CurrencyModel? currency;
    await firestore.collection(Currency).where("isActive", isEqualTo: true).get().then((value) {
      if (value.docs.isNotEmpty) {
        currency = CurrencyModel.fromJson(value.docs.first.data());
      }
    });
    return currency;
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

  /// Completes the job and credits its provider, in ONE transaction: never
  /// "Completed" without its credit ([BookingSettlement.completion]), unless the
  /// server refuses the credit ([BookingSettlement.send]). [proof] is what the
  /// worker attached (photos, the customer's signature). Returns false when it was
  /// completed before (by the provider, another device): then only what is still
  /// to be credited is. Tasks left to pay: [BookingNotReadyException].
  static Future<bool> completeBooking(OnProviderOrderModel order, {Map<String, dynamic> proof = const {}, FutureOr<void> Function()? onLate}) async {
    final DocumentReference<Map<String, dynamic>> bookingRef = firestore.collection(PROVIDER_ORDER).doc(order.id);
    final DocumentReference<Map<String, dynamic>> userRef = firestore.collection(USERS).doc(order.provider.author.toString());
    // Read outside the transaction: tasks left to pay stop the completion.
    final TaskSettlement? tasks = order.hasTasks
        ? await beforeSending(() async {
            final QuerySnapshot<Map<String, dynamic>> snapshot = await bookingRef.collection(TaskJob.tasks).get(const GetOptions(source: Source.server));
            return TaskSettlement.of(snapshot.docs.map((doc) => BookingTask.fromJson(doc.data(), id: doc.id)).toList());
          })
        : null;
    bool first = true;
    // The commit's answer lost, the SDK runs the transaction again and finds its
    // own status.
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
            settlement.writeTo(transaction, firestore, provider);
          }
          transaction.update(bookingRef, {'status': ORDER_STATUS_COMPLETED, ...proof, ...settlement.fields});
        }, timeout: TransactionGuard.firestoreLimit);

    BookingMoneyPart alone(String step, void Function(BookingSettlement settlement) part) =>
        (step: step, alone: ({required bool fresh}) async => BookingSettlement.alone(firestore, order, part, statuses: const [ORDER_STATUS_COMPLETED]));

    await BookingSettlement.send(
      write,
      parts: [
        alone('Provider credit', (s) => s.completion(null)),
        if (tasks != null) alone('Tasks credit', (s) => s.tasks(tasks)),
      ],
      scope: 'complete:${order.id}',
      id: order.id,
      checks: [GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'status', values: const [ORDER_STATUS_COMPLETED])],
      onLate: onLate,
    );
    return first;
  }

  static Future<User?> updateCurrentUser(User user) async {
    // Known fields only, so panel-written fields (regionId, isDocumentVerify)
    // survive a profile / online-status save. Never `fcmToken`: the copy in
    // memory is the one read at start-up, so an online toggle or a new photo
    // wrote an old (on iOS: empty) token over the one NotificationService had
    // just stored, and the worker stopped receiving pushes. Only
    // NotificationService writes the token.
    final Map<String, dynamic> data = user.toJson()..remove('fcmToken');
    // `update`: a worker their provider deleted (spec F30) is not created again.
    return await firestore.collection(WORKERS).doc(user.id).update(data).then((document) {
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

  /// A step of the job that moves no money by itself (Start, Stop Time): writes
  /// only [fields], unless the booking is [done] already (an earlier attempt,
  /// another device). A booking that ended throws [BookingClosedException].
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

  /// Never waited for endlessly ([beforeSending]).
  static Future<String> uploadCompletionPhoto(File image, String orderId) async {
    final Reference upload = storage.child('$STORAGE_ROOT/jobCompletion/$orderId/${const Uuid().v4()}.jpg');
    return _uploaded(() => upload.putFile(image, SettableMetadata(contentType: 'image/jpeg')));
  }

  /// Customer signature captured on "Complete" (PNG), stored as
  /// `provider_orders.completionSignature`.
  static Future<String> uploadCompletionSignature(Uint8List png, String orderId) async {
    final Reference upload = storage.child('$STORAGE_ROOT/jobCompletion/$orderId/signature_${const Uuid().v4()}.png');
    return _uploaded(() => upload.putData(png, SettableMetadata(contentType: 'image/png')));
  }

  static Future<String> _uploaded(Future<TaskSnapshot> Function() upload) => beforeSending(() async => (await upload()).ref.getDownloadURL(), limit: const Duration(seconds: 60));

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

    QuerySnapshot<Map<String, dynamic>> reviewQuery = await firestore.collection(Order_Rating).where('orderid', isEqualTo: serviceId).where('driverId', isEqualTo: MyAppState.currentUser?.id ?? '').get();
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
        "payment_method": "wallet",
        "amount": amount,
        "id": rowId,
        "order_id": "",
        "isTopUp": true,
        "payment_status": "success",
        "date": DateTime.now(),
        "note": "Referral Amount",
        "transactionUser": "driver",
      });
      transaction.update(userRef, {'wallet_amount': balance + amount});
    }));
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
