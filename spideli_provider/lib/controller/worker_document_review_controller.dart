import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/model/document_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/model/worker_verification.dart';
import 'package:spideliprovider/services/worker_document_push.dart';
import 'package:spideliprovider/services/worker_verification_service.dart';
import 'package:spideliprovider/utils/account_marks.dart';
import 'package:spideliprovider/utils/account_status.dart';
import 'package:spideliprovider/utils/verified_rules.dart';

/// One worker's documents, reviewed by their provider. The worker record, the
/// uploads, the required types and the verification setting are followed
/// live, so a re-upload (or any decision) shows at once.
class WorkerDocumentReviewController extends GetxController {
  final String workerId;

  WorkerDocumentReviewController(this.workerId);

  RxBool isLoading = true.obs;
  RxBool busy = false.obs;

  /// The required types could not be read: no action is offered.
  RxBool typesLoadFailed = false.obs;

  /// The worker does not exist or is not this provider's worker.
  RxBool notYourWorker = false.obs;
  Rxn<User> worker = Rxn<User>();
  RxList<DocumentType> types = <DocumentType>[].obs;
  RxMap<String, UploadedDocument> uploads = <String, UploadedDocument>{}.obs;

  /// `documents_verify/{worker}` is another holder's record (driver, owner,
  /// ...): nothing is shown or reviewed from it.
  RxBool notWorkerRecord = false.obs;

  /// `isWorkerVerification`; null until known (treated as on).
  Rxn<bool> verificationRequired = Rxn<bool>();

  final List<StreamSubscription> _subs = [];
  bool _workerRead = false;
  bool _uploadsRead = false;
  bool _typesRead = false;

  @override
  void onInit() {
    super.onInit();
    load();
  }

  void _settle() {
    if (_workerRead && _uploadsRead && _typesRead) isLoading.value = false;
  }

  Future<void> load() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    _workerRead = _uploadsRead = _typesRead = false;
    isLoading.value = true;
    _subs.add(WorkerVerificationService.workerRef(workerId).snapshots().listen((snap) {
      final data = snap.data();
      notYourWorker.value = !WorkerVerificationRules.canReview(data, WorkerVerificationService.providerId);
      worker.value = data == null ? null : User.fromJson(data);
      _workerRead = true;
      _settle();
    }, onError: (_) {
      notYourWorker.value = true;
      _workerRead = true;
      _settle();
    }));
    _subs.add(WorkerVerificationService.verifyRef(workerId).snapshots().listen((snap) {
      final data = snap.data();
      notWorkerRecord.value = data != null && !WorkerVerificationRules.isWorkerRecord(data);
      uploads.value = WorkerVerificationRules.uploadsFromRecord(data);
      _uploadsRead = true;
      _settle();
    }, onError: (_) {
      _uploadsRead = true;
      _settle();
    }));
    _subs.add(WorkerVerificationService.requiredTypesStream().listen((t) {
      // A cache miss after a good read keeps the types already known.
      if (!(t.failed && types.isNotEmpty)) {
        types.value = t.types;
        typesLoadFailed.value = t.failed;
      }
      _typesRead = true;
      _settle();
    }, onError: (_) {
      typesLoadFailed.value = types.isEmpty;
      _typesRead = true;
      _settle();
    }));
    _subs.add(WorkerVerificationService.verificationRequiredStream().listen((required) {
      if (required != null) verificationRequired.value = required;
    }, onError: (_) {}));
  }

  DocumentStatus statusOf(DocumentType type) => WorkerVerificationRules.statusOf(uploads[type.id]);

  /// Not submitted / Pending / Action required / Verified, from the required
  /// documents ([WorkerVerificationRules.overall]).
  WorkerOverallStatus get state =>
      WorkerVerificationRules.overall(types, uploads, isDocumentVerify: worker.value?.isDocumentVerify, verificationRequired: verificationRequired.value);

  /// Client point 111: the green badge after the worker's name. The live
  /// flag AND [state] (shown on this screen) must both say verified; never
  /// while loading, when the required types could not be read, or for a
  /// worker that is not this provider's.
  bool get verifiedBadge =>
      !isLoading.value &&
      !typesLoadFailed.value &&
      !notYourWorker.value &&
      !notWorkerRecord.value &&
      VerifiedRules.worker(flag: worker.value?.isDocumentVerify, overall: state);

  /// F33: green as [verifiedBadge]; grey when this screen's status is known
  /// and not verified; nothing while loading, when the required types could
  /// not be read, or for a worker that is not this provider's.
  AccountMark get badge => AccountMarks.workerRule(
        known: !isLoading.value && !typesLoadFailed.value && !notYourWorker.value && !notWorkerRecord.value,
        flag: worker.value?.isDocumentVerify,
        overall: state,
      );

  List<DocumentType> get missing => WorkerVerificationRules.missing(types, uploads);

  /// At least one required document waits for a decision.
  bool get hasPending => types.any((t) => statusOf(t) == DocumentStatus.pendingReview);

  bool get canAct => !isLoading.value && !busy.value && !notYourWorker.value && !notWorkerRecord.value && !typesLoadFailed.value;

  /// [plan] gets the required types as read from the server by
  /// [WorkerVerificationService.review], not this screen's (possibly cached)
  /// list.
  Future<WorkerReviewResult> _run(
      WorkerReviewAction action, WorkerReviewOutcome Function(List<DocumentType> types, dynamic stored, bool? currentFlag, String reviewerId, Timestamp at) plan,
      {String reason = ''}) async {
    busy.value = true;
    try {
      return await WorkerVerificationService.review(
        workerId: workerId,
        action: action,
        reason: reason,
        plan: plan,
      );
    } finally {
      busy.value = false;
    }
  }

  Future<WorkerReviewResult> approve(DocumentType type) => _run(
        WorkerReviewAction.approve,
        (serverTypes, stored, flag, reviewerId, at) => WorkerVerificationRules.approve(types: serverTypes, stored: stored, documentId: type.id, reviewerId: reviewerId, at: at, currentFlag: flag),
      );

  Future<WorkerReviewResult> reject(DocumentType type, String reason) => _run(
        WorkerReviewAction.reject,
        (serverTypes, stored, flag, reviewerId, at) =>
            WorkerVerificationRules.reject(types: serverTypes, stored: stored, documentId: type.id, reason: reason, reviewerId: reviewerId, at: at, currentFlag: flag),
        reason: reason,
      );

  Future<WorkerReviewResult> approveAll() => _run(
        WorkerReviewAction.approveAll,
        (serverTypes, stored, flag, reviewerId, at) => WorkerVerificationRules.approveAll(types: serverTypes, stored: stored, reviewerId: reviewerId, at: at, currentFlag: flag),
      );

  @override
  void onClose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.onClose();
  }
}
