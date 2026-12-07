import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:get/get.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/document_model.dart';
import 'package:spideliworker/services/document_service.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/utils/profile_gone.dart';
import 'package:spideliworker/utils/region_service.dart';
import 'package:spideliworker/utils/account_marks.dart';
import 'package:spideliworker/utils/account_status.dart';
import 'package:spideliworker/utils/verified_rules.dart';

/// Live verification state of the signed-in worker (spec 3.6 / 11) and the
/// worker's region (zone-bound jobs). Registered by the dashboard ([ensure]);
/// the Jobs, Profile and Documents screens and the job actions read it.
///
/// Everything it depends on is LIVE (Firestore listeners), so an approval or
/// rejection by the admin panel or by the worker's provider, a document type
/// added or disabled, or verification switched on or off shows at once,
/// without restarting the app; a listener that started offline catches up by
/// itself once the device is back online.
class VerificationController extends GetxController {
  /// The registered controller, created when there is none yet (a job action
  /// reached before the dashboard, e.g. from a push).
  static VerificationController ensure() => Get.isRegistered<VerificationController>() ? Get.find<VerificationController>() : Get.put(VerificationController());

  RxBool isLoading = true.obs;

  /// `settings/document_verification_settings.isWorkerVerification`; null
  /// until it is known (then treated as on, [DocumentService.canReceiveJobs]).
  Rxn<bool> verificationRequired = Rxn<bool>();
  RxList<DocumentModel> documentTypes = <DocumentModel>[].obs;

  /// The admin's document types could not be read (offline, rules): the
  /// Documents screen offers a retry instead of saying none are configured,
  /// and the job gate stays closed.
  RxBool typesLoadFailed = false.obs;
  Rxn<WorkerDocumentModel> uploaded = Rxn<WorkerDocumentModel>();
  Rxn<bool> isDocumentVerify = Rxn<bool>();

  final List<StreamSubscription> _subs = [];
  final Set<String> _pending = {};

  String get _uid => MyAppState.currentUser?.id ?? '';

  /// `documents_verify/{uid}` holds another holder's record (driver, owner,
  /// ...): it is not read as the worker's, and an upload is refused.
  RxBool recordTypeConflict = false.obs;

  /// Not submitted / Pending / Action required / Verified, from the REQUIRED
  /// documents only ([DocumentService.overallStatus]); the flag alone never
  /// verifies while verification is on.
  WorkerOverallStatus get overallStatus =>
      DocumentService.overallStatus(documentTypes, uploaded.value, isDocumentVerify: isDocumentVerify.value, verificationRequired: verificationRequired.value);

  /// The green "Verified" badge after the worker's own name (client point
  /// 111, Profile identity card): [ownVerifiedBadge] of the live state. Reads
  /// every observable it depends on, so a GetX / Obx builder calling it
  /// follows an approval or a rejection at once.
  bool get showsVerifiedBadge {
    final bool loaded = !isLoading.value;
    final WorkerOverallStatus overall = overallStatus;
    return ownVerifiedBadge(loaded: loaded, liveFlag: isDocumentVerify.value, overall: overall, userFlag: MyAppState.currentUser?.isDocumentVerify);
  }

  /// F33: the badge after the worker's own name: green as
  /// [showsVerifiedBadge], grey once the live state is known and not
  /// verified, nothing else while loading ([AccountMarks.own]). No
  /// signed-in worker: none.
  AccountMark get ownMark {
    final bool loaded = !isLoading.value;
    final WorkerOverallStatus overall = overallStatus;
    if (_uid.trim().isEmpty) return AccountMark.none;
    return AccountMarks.own(loaded: loaded, liveFlag: isDocumentVerify.value, overall: overall, userFlag: MyAppState.currentUser?.isDocumentVerify);
  }

  /// The worker's own badge: once the listeners have answered ([loaded]),
  /// the live `providers_workers.isDocumentVerify` ([liveFlag]) AND the
  /// computed [overall] status must both say verified, so the badge never
  /// contradicts the Documents tab ([VerifiedRules.worker]). Before that, the
  /// signed-in worker's last read flag ([userFlag], `MyAppState.currentUser`)
  /// decides alone, as nothing is computed yet.
  static bool ownVerifiedBadge({required bool loaded, bool? liveFlag, required WorkerOverallStatus overall, bool? userFlag}) =>
      loaded ? VerifiedRules.worker(flag: liveFlag, overall: overall) : VerifiedRules.worker(flag: userFlag);

  /// Unverified workers do not see, start or get assigned jobs and cannot go
  /// online ([DocumentService.canReceiveJobs]). False while loading.
  bool get canReceiveJobs =>
      !isLoading.value &&
      DocumentService.canReceiveJobs(
        verificationRequired: verificationRequired.value,
        types: documentTypes,
        typesLoadFailed: typesLoadFailed.value,
        uploaded: uploaded.value,
        isDocumentVerify: isDocumentVerify.value,
      );

  VerificationStatus statusOf(DocumentModel type) => DocumentService.statusOf(uploaded.value?.documentFor(type.id));

  /// Waits (up to [timeout]) for the first answer of every listener. False
  /// when the state is still unknown then.
  Future<bool> whenLoaded({Duration timeout = const Duration(seconds: 15)}) async {
    if (!isLoading.value) return true;
    try {
      await isLoading.stream.firstWhere((loading) => !loading).timeout(timeout);
      return true;
    } catch (_) {
      return !isLoading.value;
    }
  }

  /// [canReceiveJobs] once the state is known; false when it cannot be known.
  Future<bool> checkCanReceiveJobs() async => await whenLoaded() && canReceiveJobs;

  @override
  void onInit() {
    super.onInit();
    load();
  }

  void _answered(String key) {
    _pending.remove(key);
    if (_pending.isEmpty) isLoading.value = false;
  }

  /// (Re)subscribes every listener: used at start and by "Retry" /
  /// pull-to-refresh.
  Future<void> load() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    if (_uid.isEmpty) {
      isLoading.value = false;
      return;
    }
    final String uid = _uid;
    isDocumentVerify.value = MyAppState.currentUser?.isDocumentVerify;
    _pending
      ..clear()
      ..addAll(['settings', 'types', 'uploads', 'worker']);
    isLoading.value = true;

    try {
      await Future.wait([
        RegionService.ensureLoaded(),
        RegionService.resolveWorkerRegion(uid, workerDocRegionId: MyAppState.currentUser?.regionId),
      ]);
    } catch (e) {
      // The region only filters offered jobs; the verification state must
      // still load.
      log('Worker region not resolved: $e');
    }

    _subs.add(DocumentService.settingsRef().snapshots(includeMetadataChanges: true).listen((snap) {
      final bool? required = DocumentService.verificationRequiredFrom(exists: snap.exists, isFromCache: snap.metadata.isFromCache, data: snap.data());
      // An empty cache answer is not an answer: the value stays unknown
      // (treated as on) until the server's arrives.
      if (required != null || !snap.metadata.isFromCache) verificationRequired.value = required;
      _answered('settings');
    }, onError: (_) => _answered('settings')));

    _subs.add(DocumentService.typesQuery().snapshots(includeMetadataChanges: true).listen((QuerySnapshot<Map<String, dynamic>> snap) {
      final bool unreadable = DocumentService.typesUnreadable(isEmpty: snap.docs.isEmpty, isFromCache: snap.metadata.isFromCache);
      typesLoadFailed.value = unreadable;
      documentTypes.value = DocumentService.documentTypesFrom(snap.docs.map((doc) => MapEntry(doc.id, doc.data())));
      _answered('types');
    }, onError: (_) {
      typesLoadFailed.value = true;
      _answered('types');
    }));

    _subs.add(DocumentService.verifyRef(uid).snapshots().listen((snap) {
      // Only the worker's own record (type "worker"): another holder's record
      // under the same uid is never shown or counted as the worker's.
      final Map<String, dynamic>? data = snap.exists ? snap.data() : null;
      recordTypeConflict.value = data != null && DocumentService.uploadedFrom(data) == null;
      uploaded.value = DocumentService.uploadedFrom(data);
      _answered('uploads');
    }, onError: (_) => _answered('uploads')));

    // The admin or the provider sets providers_workers.isDocumentVerify (it
    // only verifies together with the documents, see overallStatus), and the
    // admin may move the worker to another region: follow both live.
    // Gone from the server: their provider deleted them (spec F30). What the
    // cache alone does not have says nothing.
    _subs.add(FireStoreUtils.firestore.collection(WORKERS).doc(uid).snapshots(includeMetadataChanges: true).listen((snap) {
      final data = snap.data();
      if (data == null && !snap.metadata.isFromCache) {
        _stopListening();
        unawaited(ProfileGone.leave());
      }
      if (data != null) {
        final bool? verified = data['isDocumentVerify'] is bool ? data['isDocumentVerify'] : null;
        isDocumentVerify.value = verified;
        MyAppState.currentUser?.isDocumentVerify = verified;
        final regionId = data['regionId']?.toString();
        if (regionId != null && regionId.isNotEmpty && regionId != RegionService.workerRegionId) {
          RegionService.workerRegionId = regionId;
          update();
        }
      }
      _answered('worker');
    }, onError: (_) {
      _answered('worker');
      // Refused: the sign-in may be what was deleted.
      unawaited(ProfileGone.leaveIfSignInGone());
    }));
  }

  void _stopListening() {
    for (final sub in _subs) {
      sub.cancel();
    }
    _subs.clear();
  }

  @override
  void onClose() {
    _stopListening();
    super.onClose();
  }
}
