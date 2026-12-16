import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/collection_name.dart';
import 'package:driver/constant/send_notification.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/localized_name.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:driver/utils/replay_latest.dart';

/// Why a save or an answer did not go through (spec 2.7, 2.8), before or
/// inside the transaction.
class ReOwnerException implements Exception {
  /// A translation key.
  final String message;

  const ReOwnerException(this.message);

  @override
  String toString() => 'ReOwnerException($message)';
}

/// A Real Estate section as the owner's region choice reads it.
class ReSectionInfo {
  final String id;

  /// The English name; the copy stored in users.sectionNames.
  final String name;

  /// F62: `{en, fr}` from the admin; null on sections saved before F62.
  final Map<String, String>? names;

  /// The regions it serves (none: every region).
  final List<String> regionIds;

  const ReSectionInfo({required this.id, required this.name, this.names, required this.regionIds});

  /// The name to show, in the app's language (F62).
  String get displayName => LocalizedName.of(names, name);
}

/// The owner as their own screens read `users/{uid}` (spec 2.5).
class ReOwnerProfile {
  final String uid;
  final String firstName;
  final String regionId;
  final List<String> sectionIds;
  final Map<String, String> sectionNames;
  final bool approved;

  /// `ownerAddress {address, city, zipCode, location | null}`.
  final String address;
  final String city;
  final String zipCode;
  final ReLocation? location;

  const ReOwnerProfile({
    required this.uid,
    this.firstName = '',
    this.regionId = '',
    this.sectionIds = const [],
    this.sectionNames = const {},
    this.approved = false,
    this.address = '',
    this.city = '',
    this.zipCode = '',
    this.location,
  });

  factory ReOwnerProfile.fromJson(String uid, Map<String, dynamic> json) {
    final Object? a = json['ownerAddress'];
    final Map<String, dynamic> address = a is Map ? Map<String, dynamic>.from(a) : const {};
    final Object? names = json['sectionNames'];
    return ReOwnerProfile(
      uid: uid,
      firstName: (json['firstName'] ?? '').toString().trim(),
      regionId: (json['regionId'] ?? '').toString().trim(),
      sectionIds: json['sectionIds'] is List ? [for (final Object? s in json['sectionIds'] as List) if ((s ?? '').toString().isNotEmpty) s.toString()] : const [],
      sectionNames: names is Map ? {for (final e in names.entries) e.key.toString(): (e.value ?? '').toString()} : const {},
      approved: ReRules.ownerApproved(isDocumentVerify: json['isDocumentVerify'] == true, isAutoVerify: json['isAutoVerify'] == true),
      address: (address['address'] ?? '').toString().trim(),
      city: (address['city'] ?? '').toString().trim(),
      zipCode: (address['zipCode'] ?? '').toString().trim(),
      location: ReLocation.parse(address['location']),
    );
  }
}

/// A client as the owner sees them on a request (spec 5.5): first name and
/// initial, and the phone to call.
class ReClientContact {
  final String shortName;
  final String phone;

  const ReClientContact({required this.shortName, required this.phone});
}

/// A photo of the form: already stored ([url]) or picked now ([file]).
class RePhoto {
  final String url;
  final File? file;

  const RePhoto.stored(this.url) : file = null;
  const RePhoto.picked(File this.file) : url = '';

  bool get isNew => file != null;
}

/// The proof of ownership of the form: a file picked now, and its kind.
class ReProofFile {
  final File file;
  final String name;

  const ReProofFile({required this.file, required this.name});

  String get extension {
    final int dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  String get contentType => switch (extension) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        'webp' => 'image/webp',
        'heic' => 'image/heic',
        _ => 'image/jpeg',
      };
}

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 5): the owner
/// mode of the driver app. The owner's properties (`ownerId == uid`) with the
/// status rule of spec 2.7 and the private proof of ownership, the requests
/// they answer (`ownerId == uid`, no agency) with the flow of spec 2.8, and
/// their region and address (`regionId`, `ownerAddress`; never `location`).
/// Every query has one equality filter (no composite index); sorting is done
/// here.
abstract final class RealEstateOwnerService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in owner's uid (tests give their own).
  @visibleForTesting
  static String Function() uidSource = FireStoreUtils.getCurrentUid;

  /// The clock (tests give their own).
  static DateTime Function() now = DateTime.now;

  /// Uploads [file] to [path] and returns its link (tests give their own).
  @visibleForTesting
  static Future<String> Function(File file, String path, String contentType) upload = _upload;

  /// Tells the client their request moved (tests replace it).
  @visibleForTesting
  static Future<void> Function(ReRequest request, String to, String propertyTitle) notifyClient = _notifyClient;

  static String get _uid => uidSource();

  /// The signed-in owner's uid ('' when signed out).
  static String get uid => uidSource();

  // ---------------------------------------------------------------------------
  // Reads
  // ---------------------------------------------------------------------------

  /// The owner's `users/{uid}`, live.
  static Stream<ReOwnerProfile?> profile() {
    final String uid = _uid;
    if (uid.isEmpty) return Stream.value(null);
    return _db.collection(CollectionName.users).doc(uid).snapshots().map((s) => s.data() == null ? null : ReOwnerProfile.fromJson(uid, s.data()!)).replayLatest();
  }

  /// The owner's properties (spec 5.4), live, the latest changed first.
  static Stream<List<ReProperty>> myProperties() {
    final String uid = _uid;
    if (uid.isEmpty) return Stream.value(const <ReProperty>[]);
    return _db.collection(ReCollections.properties).where('ownerId', isEqualTo: uid).snapshots().map((s) {
      final List<ReProperty> list = [for (final d in s.docs) ReProperty.fromJson(d.data(), id: d.id)];
      return list..sort(_latestChanged);
    }).replayLatest();
  }

  static int _latestChanged(ReProperty a, ReProperty b) {
    final DateTime? x = a.updatedAt ?? a.createdAt;
    final DateTime? y = b.updatedAt ?? b.createdAt;
    if (x == null && y == null) return a.id.compareTo(b.id);
    if (x == null) return 1;
    if (y == null) return -1;
    return y.compareTo(x);
  }

  /// The requests the owner answers (spec 5.5), live, latest first.
  static Stream<List<ReRequest>> requestsToAnswer() {
    final String uid = _uid;
    if (uid.isEmpty) return Stream.value(const <ReRequest>[]);
    return _db.collection(ReCollections.requests).where('ownerId', isEqualTo: uid).snapshots().map((s) => [
          for (final d in s.docs) ReRequest.fromJson(d.data(), id: d.id),
        ].where((r) => ReRules.ownerAnswers(r, uid) && r.kind != ReRequestKind.estimate).toList()
          ..sort(ReRules.latestFirst)).replayLatest();
  }

  /// The property types switched on, by `order`.
  static Future<List<RePropertyType>> types() async {
    final snap = await _db.collection(ReCollections.propertyTypes).get();
    return [for (final d in snap.docs) RePropertyType.fromJson(d.data(), id: d.id)].where((t) => t.isActive).toList()..sort(RePropertyType.byOrder);
  }

  /// The region's settings (spec 2.3; none: the defaults). [fromServer]: the
  /// save reads them from the server.
  static Future<ReSettings> settings(String regionId, {bool fromServer = false}) async {
    if (regionId.isEmpty) return const ReSettings();
    final snap = await _db.collection(ReCollections.settings).doc(regionId).get(fromServer ? const GetOptions(source: Source.server) : null);
    return ReSettings.fromJson(snap.data());
  }

  /// The proof of ownership of [propertyId] (null: none yet, or not readable).
  static Future<ReOwnership?> ownership(String propertyId) async {
    if (propertyId.isEmpty) return null;
    try {
      final snap = await _ownershipRef(propertyId).get();
      return ReOwnership.parse(snap.data());
    } on FirebaseException catch (e) {
      debugPrint('real estate: proof not read (${e.code})');
      return null;
    }
  }

  /// The Real Estate sections (active ones).
  static Future<List<ReSectionInfo>> sections() async {
    final snap = await _db.collection(CollectionName.sections).where('serviceTypeFlag', isEqualTo: realEstateFlag).get();
    return [
      for (final d in snap.docs)
        if (d.data()['isActive'] != false)
          ReSectionInfo(
            id: d.id,
            name: (d.data()['name'] ?? '').toString(),
            names: LocalizedName.parse(d.data()['names']),
            regionIds: d.data()['regionIds'] is List ? [for (final Object? r in d.data()['regionIds'] as List) if ((r ?? '').toString().isNotEmpty) r.toString()] : const [],
          ),
    ];
  }

  /// The client [clientId] as the owner sees them; null when unknown.
  static Future<ReClientContact?> client(String clientId) async {
    if (clientId.isEmpty) return null;
    try {
      final snap = await _db.collection(CollectionName.users).doc(clientId).get();
      final Map<String, dynamic>? data = snap.data();
      if (data == null) return null;
      return ReClientContact(
        shortName: ReRules.clientShortName((data['firstName'] ?? '').toString(), (data['lastName'] ?? '').toString()),
        phone: ReRules.phoneOf((data['countryCode'] ?? '').toString(), (data['phoneNumber'] ?? '').toString()),
      );
    } on FirebaseException catch (e) {
      debugPrint('real estate: client not read (${e.code})');
      return null;
    }
  }

  static DocumentReference<Map<String, dynamic>> _propertyRef(String id) => _db.collection(ReCollections.properties).doc(id);

  static DocumentReference<Map<String, dynamic>> _ownershipRef(String propertyId) =>
      _propertyRef(propertyId).collection(ReCollections.privateFolder).doc(ReCollections.ownershipDoc);

  // ---------------------------------------------------------------------------
  // The owner's property (spec 2.6, 2.7, 5.4)
  // ---------------------------------------------------------------------------

  /// Saves [form] (its photos and proof uploaded first) and returns the status
  /// it is left in. [isNew]: a property not saved yet ([form] carries its
  /// new id). [send]: "Send for review". The status follows spec 2.7 on what
  /// the server has now: the region's review setting, the owner's approval and
  /// the proof. The property and its private proof are written together.
  /// Throws [ReOwnerException] when a rule stops it.
  static Future<String> saveProperty({
    required ReProperty form,
    required bool isNew,
    required bool send,
    required List<RePhoto> photos,
    required String proofType,
    ReProofFile? proofFile,
  }) async {
    final String uid = _uid;
    if (uid.isEmpty) throw const ReOwnerException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final userSnap = await _db.collection(CollectionName.users).doc(uid).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    final Map<String, dynamic> owner = userSnap.data() ?? const {};
    final bool approved = ReRules.ownerApproved(isDocumentVerify: owner['isDocumentVerify'] == true, isAutoVerify: owner['isAutoVerify'] == true);
    final ReSettings settings = await RealEstateOwnerService.settings(form.regionId, fromServer: true).timeout(TransactionGuard.firestoreLimit);
    if (photos.length > settings.maxPhotos) throw const ReOwnerException('Too many photos for this region.');

    // The files first: a link is written only once its file is stored.
    final List<String> urls = [];
    for (int i = 0; i < photos.length; i++) {
      final RePhoto photo = photos[i];
      if (!photo.isNew) {
        urls.add(photo.url);
        continue;
      }
      final String name = '${form.id}_${now().millisecondsSinceEpoch}_$i.jpg';
      urls.add(await upload(photo.file!, 'real_estate/$uid/photos/$name', 'image/jpeg'));
    }
    String? proofUrl;
    if (proofFile != null) {
      final String ext = proofFile.extension.isEmpty ? 'jpg' : proofFile.extension;
      proofUrl = await upload(proofFile.file, 'real_estate_private/$uid/${form.id}_${now().millisecondsSinceEpoch}.$ext', proofFile.contentType);
    }

    final ReProperty draft = ReProperty(
      id: form.id,
      sectionId: form.sectionId,
      regionId: form.regionId,
      currency: form.currency,
      typeId: form.typeId,
      purpose: form.purpose,
      title: form.title,
      description: form.description,
      rent: form.rent,
      sale: form.sale,
      address: form.address,
      city: form.city,
      district: form.address.locality,
      location: form.location,
      features: form.features,
      photos: urls,
      videoUrl: form.videoUrl,
      availableFrom: form.availableFrom,
      ownerId: uid,
    );
    final DocumentReference<Map<String, dynamic>> ref = _propertyRef(form.id);
    final DocumentReference<Map<String, dynamic>> proofRef = _ownershipRef(form.id);
    String status = ReStatus.draft;
    await _db.runTransaction<void>((t) async {
      final snap = await t.get(ref);
      final proofSnap = await t.get(proofRef);
      final Map<String, dynamic>? data = snap.data();
      if (isNew && data != null) throw const ReOwnerException('This property was already saved. Please open it again.');
      if (!isNew && data == null) throw const ReOwnerException('This property no longer exists.');
      String? current;
      if (data != null) {
        final ReProperty stored = ReProperty.fromJson(data, id: snap.id);
        if (stored.managedByAgency) throw const ReOwnerException('This property is managed by an agency: only the agency can change it.');
        if (ReStatus.locked.contains(stored.status)) throw const ReOwnerException('This property is closed: it can no longer be changed.');
        if (stored.ownerId != uid) throw const ReOwnerException('This property is not yours.');
        current = stored.status;
      }
      final ReOwnership? storedProof = ReOwnership.parse(proofSnap.data());
      final bool hasProof = proofUrl != null || storedProof != null;
      status = ReRules.nextStatus(current: current, send: send, reviewProperties: settings.reviewProperties, ownerApproved: approved, hasProof: hasProof);
      final RePropertyProblem? problem = ReRules.propertyProblem(draft, sending: status != ReStatus.draft, hasProof: hasProof, maxPhotos: settings.maxPhotos);
      if (problem != null) throw ReOwnerException(problem.message);
      final Map<String, dynamic> write = ReRules.ownerPropertyWrite(draft, uid: uid, status: status, isNew: isNew);
      if (isNew) {
        t.set(ref, write);
      } else {
        t.update(ref, write);
      }
      if (proofUrl != null) {
        t.set(proofRef, ReRules.ownershipWrite(type: proofType, url: proofUrl, uid: uid));
      } else if (storedProof != null && proofType.isNotEmpty && proofType != storedProof.type) {
        t.update(proofRef, {'type': proofType});
      }
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
    return status;
  }

  static Future<String> _upload(File file, String path, String contentType) async {
    final Reference ref = FirebaseStorage.instance.ref().child(path);
    final TaskSnapshot done = await ref.putFile(file, SettableMetadata(contentType: contentType)).timeout(const Duration(minutes: 3));
    return done.ref.getDownloadURL();
  }

  // ---------------------------------------------------------------------------
  // The requests (spec 2.8, 5.5)
  // ---------------------------------------------------------------------------

  /// Moves the request [r] to [to] with the owner's [text] (and [visitAt] for
  /// a planned visit), checked against the request as the server has it, then
  /// tells the client. Throws [ReOwnerException] when the flow stops it.
  static Future<void> answer(ReRequest r, {required String to, required String text, DateTime? visitAt, String propertyTitle = ''}) async {
    final String uid = _uid;
    if (uid.isEmpty) throw const ReOwnerException('Please sign in again.');
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> ref = _db.collection(ReCollections.requests).doc(r.id);
    ReRequest? moved;
    await _db.runTransaction<void>((t) async {
      final snap = await t.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data == null) throw const ReOwnerException('This request no longer exists.');
      final ReRequest fresh = ReRequest.fromJson(data, id: snap.id);
      final ReAnswerProblem? problem = ReRules.answerProblem(fresh, uid: uid, to: to, text: text, visitAt: visitAt, now: now());
      if (problem != null) {
        // The client cancelled it, or it was answered meanwhile.
        if (problem == ReAnswerProblem.notAllowed && fresh.status != r.status) throw const ReOwnerException('This request changed meanwhile: check it again.');
        throw ReOwnerException(problem.message);
      }
      t.update(ref, ReRules.answerWrite(fresh, to: to, text: text, visitAt: visitAt, by: 'owner:$uid'));
      moved = fresh;
    }, timeout: TransactionGuard.firestoreLimit, maxAttempts: 1).timeout(TransactionGuard.firestoreLimit);
    final ReRequest? done = moved;
    if (done != null) {
      unawaited(notifyClient(done, to, propertyTitle).catchError((Object e) => debugPrint('real estate: client not told (${e.runtimeType})')));
    }
  }

  /// The push to the client ([reRequestUpdatePush], a `dynamic_notification`
  /// template the admin writes; none is sent without it), recorded in their
  /// Notification Center.
  static Future<void> _notifyClient(ReRequest r, String to, String propertyTitle) async {
    final String token = await SendNotification.customerToken(customerId: r.clientId);
    await SendNotification.sendFcmMessage(
      reRequestUpdatePush,
      token,
      {'requestId': r.id, 'propertyId': r.propertyId, 'status': to},
      recipient: PushRecipient.customer,
      customerId: r.clientId,
      status: to,
      placeholders: {'property': propertyTitle, 'status': reRequestStatusText(to)},
    );
  }

  // ---------------------------------------------------------------------------
  // Region and address (spec 2.5, 5.6)
  // ---------------------------------------------------------------------------

  /// Saves the owner's region and address: `regionId` and `ownerAddress`
  /// only, field by field (never `location`, the drivers' live position).
  static Future<void> saveRegionAndAddress({required String regionId, required String address, required String city, required String zipCode, ReLocation? location}) async {
    final String uid = _uid;
    if (uid.isEmpty) throw const ReOwnerException('Please sign in again.');
    await TransactionGuard.requireOnline();
    await _db.collection(CollectionName.users).doc(uid).update({
      if (regionId.isNotEmpty) 'regionId': regionId,
      'ownerAddress': {
        'address': address.trim(),
        'city': city.trim(),
        'zipCode': zipCode.trim(),
        'location': location?.toJson(),
      },
    }).timeout(TransactionGuard.firestoreLimit);
  }
}

/// The push the owner's answer sends the client (`dynamic_notification`
/// type); the customer app opens My property requests on it.
const String reRequestUpdatePush = 're_request_update';

/// The push a client's new request sends the owner; the owner mode opens
/// Requests received on it.
const String reRequestNewPush = 're_request_new';

/// A request's status in English, for the push's `{status}` placeholder.
String reRequestStatusText(String status) => switch (status) {
      ReRequestStatus.newRequest => 'New',
      ReRequestStatus.inProgress => 'In progress',
      ReRequestStatus.visitPlanned => 'Visit planned',
      ReRequestStatus.done => 'Done',
      ReRequestStatus.refused => 'Refused',
      ReRequestStatus.cancelled => 'Cancelled',
      _ => status,
    };
