import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart' show CpDocType, CpDocUpload;
import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/carpool_rules.dart' show CpRules;
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/push_tap.dart' show PushTap;
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/replay_latest.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

// Spideli Commodities (APP-SPEC-CO-COMMODITIES; design
// .qa/specs/COMMODITIES-DESIGN.md): what the Customer app reads, and the one
// thing it writes, the customer's documents (spec 3.5, 3.6; design D10).
// Posts, interests and deals are written by the website's server and the
// admin: the app opens the website's pages for them (commodities_widgets.dart)
// and follows the result here.
//
// Every query carries the rules' own filter (design D4; Firestore rules are
// not filters): the home `sectionId` and `status == 'open'` (and the region),
// My posts `ownerId`, My interests `userId`, my deals `buyerId` or
// `sellerId`. No orderBy (no composite index): sorted in Dart.
//
// Never read: `users/{ownerId}`, a deal's other side, anybody's interests but
// the customer's (design D8). Errors are logged by their runtime type only.
//
// Unit tested in test/commodities_service_test.dart.

abstract final class ComService {
  static FirebaseFirestore get _db => FireStoreUtils.fireStore;

  /// The signed-in customer's uid, '' for a guest (never throws; tests give
  /// their own).
  @visibleForTesting
  static String Function() uidSource = _signedInUid;

  static String _signedInUid() {
    try {
      return FireStoreUtils.getCurrentUid();
    } catch (_) {
      return '';
    }
  }

  /// The clock (tests give their own).
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Uploads [file] to Storage at [path] (its extension included) and
  /// returns its link (tests give their own).
  @visibleForTesting
  static Future<String> Function(File file, String path) uploader = _upload;

  /// The size of [file] in bytes (tests give their own).
  @visibleForTesting
  static Future<int> Function(File file) fileSize = (File file) => file.length();

  /// The region chosen in the app's region picker (spec 2.1, rung 2; none
  /// ships today: null).
  @visibleForTesting
  static String? Function() pickedRegionSource = () => RegionService.selectedRegionId;

  /// The signed-in customer's uid ('' for a guest).
  static String get uid => uidSource();

  /// The time the screens compare `validUntil` with.
  static DateTime clock() => now();

  static CollectionReference<Map<String, dynamic>> get _items => _db.collection(ComCollections.items);

  static CollectionReference<Map<String, dynamic>> get _interests => _db.collection(ComCollections.interests);

  static CollectionReference<Map<String, dynamic>> get _deals => _db.collection(ComCollections.deals);

  static CollectionReference<Map<String, dynamic>> get _users => _db.collection(CollectionName.users);

  static List<ComItem> _itemsOf(QuerySnapshot<Map<String, dynamic>> s) => [for (final d in s.docs) ComItem.fromJson(d.data(), id: d.id)];

  static List<ComInterest> _interestsOf(QuerySnapshot<Map<String, dynamic>> s) => [for (final d in s.docs) ComInterest.fromJson(d.data(), id: d.id)];

  static List<ComDeal> _dealsOf(QuerySnapshot<Map<String, dynamic>> s) => [for (final d in s.docs) ComDeal.fromJson(d.data(), id: d.id)];

  static bool _denied(Object e) => e is FirebaseException && e.code == 'permission-denied';

  /// [source] with a "not readable" answer (permission-denied: a post that
  /// left `open`, a deal of someone else) read as null; other errors pass.
  static Stream<T?> _deniedAsNull<T>(Stream<T?> source) => source.transform(
        StreamTransformer<T?, T?>.fromHandlers(handleError: (Object e, StackTrace st, EventSink<T?> sink) {
          if (_denied(e)) {
            sink.add(null);
          } else {
            sink.addError(e, st);
          }
        }),
      );

  /// One document read from the server: null when missing or not readable.
  static Future<Map<String, dynamic>?> _read(DocumentReference<Map<String, dynamic>> ref) async {
    try {
      final snap = await ref.get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return snap.data();
    } catch (e) {
      if (_denied(e)) return null;
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // The section and the customer's region (spec 2.1; design D2, D12)
  // ---------------------------------------------------------------------------

  /// The Commodities section, for a screen opened without one (a push, a
  /// notice): the current section when it is the Commodities one (and
  /// [sectionId]'s, when given), else `sections/{sectionId}` when it is a
  /// Commodities section, else the first active Commodities section; null
  /// when none. Never sets `Constant.sectionConstantModel`.
  static Future<SectionModel?> section({String? sectionId}) async {
    final SectionModel? current = Constant.sectionConstantModel;
    final String id = sectionId?.trim() ?? '';
    if (current != null && isCommoditiesFlag(current.serviceTypeFlag) && (id.isEmpty || current.id == id)) return current;
    final CollectionReference<Map<String, dynamic>> sections = _db.collection(CollectionName.sections);
    try {
      if (PushTap.isDocId(id)) {
        final snap = await sections.doc(id).get().timeout(TransactionGuard.readLimit);
        final Map<String, dynamic>? data = snap.data();
        if (data != null && isCommoditiesFlag(data['serviceTypeFlag']?.toString())) return SectionModel.fromJson({...data, 'id': snap.id});
      }
      final q = await sections.where('serviceTypeFlag', isEqualTo: commoditiesFlag).where('isActive', isEqualTo: true).limit(1).get().timeout(TransactionGuard.readLimit);
      if (q.docs.isEmpty) return null;
      return SectionModel.fromJson({...q.docs.first.data(), 'id': q.docs.first.id});
    } catch (e) {
      debugPrint('commodities: section not read (${e.runtimeType})');
      return null;
    }
  }

  /// The customer's region in [section] (spec 2.1; design D2), from a fresh
  /// read of `users/{uid}` (its `regionIds`, `countryISOCode`, `countryCode`;
  /// the signed-in profile when it cannot be read); null: "Commodities is
  /// not open in your region yet".
  static Future<ComRegion?> customerRegion(SectionModel section) async {
    await RegionService.ensureLoaded();
    final String me = uid;
    Map<String, dynamic>? user;
    if (me.isNotEmpty) {
      try {
        user = (await _users.doc(me).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit)).data();
      } catch (e) {
        debugPrint('commodities: account not read for the region (${e.runtimeType})');
      }
      user ??= {
        'regionIds': Constant.userModel?.regionIds ?? const <String>[],
        'countryISOCode': Constant.userModel?.countryISOCode ?? '',
        'countryCode': Constant.userModel?.countryCode ?? '',
      };
    }
    return ComRules.customerRegion(
      sectionRegionIds: section.regionIds ?? const [],
      userRegionIds: RegionService.toIdList(user?['regionIds']),
      pickedRegionId: pickedRegionSource(),
      countryIso: comText(user?['countryISOCode']),
      phoneCode: comText(user?['countryCode']),
      currencyOf: (id) => RegionService.currencyForRegion(id)?.code ?? '',
      countryOf: (id) => RegionService.regionById(id)?.countryCode,
      nameOf: (id) {
        final String name = RegionService.regionById(id)?.name?.trim() ?? '';
        return name.isEmpty ? id : name;
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Posts (spec 2.3, 3.1, 3.2, 3.4; design D4, D5)
  // ---------------------------------------------------------------------------

  /// The published posts of the section [sectionId], live, newest first: in
  /// the region [regionId], or every region when null (spec 3.1). Published
  /// is checked again at each event (an expired post stays `open` until the
  /// admin's hourly job). Nothing for a guest (signed-in reads, spec 4).
  static Stream<List<ComItem>> watchPublished(String sectionId, {String? regionId}) {
    if (uid.isEmpty || sectionId.isEmpty) return Stream.value(const <ComItem>[]);
    Query<Map<String, dynamic>> q = _items.where('sectionId', isEqualTo: sectionId).where('status', isEqualTo: ComStatus.open);
    if ((regionId ?? '').isNotEmpty) q = q.where('regionId', isEqualTo: regionId);
    return q.snapshots().map((s) => ComRules.published(_itemsOf(s), now())).replayLatest();
  }

  /// The post [id], live: null once missing or not readable (it left `open`
  /// and is not the customer's).
  /// [confirmed]: only what the server confirmed (a website page's status).
  static Stream<ComItem?> watchItem(String id, {bool confirmed = false}) {
    if (uid.isEmpty || !PushTap.isDocId(id)) return Stream.value(null);
    return _deniedAsNull<ComItem>(_docSnaps(_items.doc(id), confirmed).map((s) => s.data() == null ? null : ComItem.fromJson(s.data()!, id: s.id))).replayLatest();
  }

  /// The snapshots of [ref]; [confirmed]: only those the server confirmed.
  /// A website page's status (design D1) never reads the phone's cache: it
  /// may still hold what the server no longer has (a post or an interest
  /// deleted since), and its first snapshot would close the page at once
  /// as if the customer had done it.
  static Stream<DocumentSnapshot<Map<String, dynamic>>> _docSnaps(DocumentReference<Map<String, dynamic>> ref, bool confirmed) =>
      confirmed ? ref.snapshots(includeMetadataChanges: true).where((s) => !s.metadata.isFromCache) : ref.snapshots();

  /// [_docSnaps] for a query.
  static Stream<QuerySnapshot<Map<String, dynamic>>> _querySnaps(Query<Map<String, dynamic>> query, bool confirmed) =>
      confirmed ? query.snapshots(includeMetadataChanges: true).where((s) => !s.metadata.isFromCache) : query.snapshots();

  /// The post [id] as the server has it now; null when missing or not
  /// readable. Throws when it cannot be read (offline).
  static Future<ComItem?> readItem(String id) async {
    if (uid.isEmpty || !PushTap.isDocId(id)) return null;
    final Map<String, dynamic>? data = await _read(_items.doc(id));
    return data == null ? null : ComItem.fromJson(data, id: id);
  }

  /// The customer's own posts, any status, live: `updatedAt` newest first.
  /// [confirmed]: only what the server confirmed (a website page's status).
  static Stream<List<ComItem>> watchMine({bool confirmed = false}) {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <ComItem>[]);
    return _querySnaps(_items.where('ownerId', isEqualTo: me), confirmed).map((s) => _itemsOf(s)..sort(ComRules.mineNewestFirst)).replayLatest();
  }

  /// The ids of the customer's posts on the server now (before the website
  /// posts a new one, design D1).
  static Future<Set<String>> myItemIds() async {
    final String me = uid;
    if (me.isEmpty) return const <String>{};
    final snap = await _items.where('ownerId', isEqualTo: me).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    return {for (final d in snap.docs) d.id};
  }

  /// The customer's first post (newest) not in [before]:
  /// `{id, code, status}`, or null while there is none.
  static Map<String, dynamic>? newPostOf(List<ComItem> mine, Set<String> before) {
    for (final ComItem i in mine) {
      if (!before.contains(i.id)) return {'id': i.id, 'code': i.code, 'status': i.status};
    }
    return null;
  }

  /// [newPostOf], live, as the server confirms it (a post the phone's cache
  /// still holds but the server deleted is never taken for the new one).
  static Stream<Map<String, dynamic>?> watchNewPost(Set<String> before) => watchMine(confirmed: true).map((mine) => newPostOf(mine, before));

  /// [newPostOf], read from the server.
  static Future<Map<String, dynamic>?> readNewPost(Set<String> before) async {
    final String me = uid;
    if (me.isEmpty) return null;
    try {
      final snap = await _items.where('ownerId', isEqualTo: me).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return newPostOf(_itemsOf(snap)..sort(ComRules.mineNewestFirst), before);
    } catch (e) {
      debugPrint('commodities: new post not read (${e.runtimeType})');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Interests (spec 2.4, 3.2, 3.4)
  // ---------------------------------------------------------------------------

  /// The customer's interests, live, newest first.
  static Stream<List<ComInterest>> watchMyInterests() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <ComInterest>[]);
    return _interests.where('userId', isEqualTo: me).snapshots().map((s) => _interestsOf(s)..sort(ComRules.interestsNewestFirst)).replayLatest();
  }

  /// The customer's interest in the post [itemId], live (null: none yet).
  /// A query, never a get by id: the rules refuse reading a missing one.
  /// [confirmed]: only what the server confirmed (a website page's status).
  static Stream<ComInterest?> interestFor(String itemId, {bool confirmed = false}) {
    final String me = uid;
    if (me.isEmpty || itemId.isEmpty) return Stream.value(null);
    return _querySnaps(_interests.where('userId', isEqualTo: me).where('itemId', isEqualTo: itemId), confirmed)
        .map((s) => s.docs.isEmpty ? null : ComInterest.fromJson(s.docs.first.data(), id: s.docs.first.id))
        .replayLatest();
  }

  /// [interestFor], read from the server. Throws when it cannot be read.
  static Future<ComInterest?> readInterestFor(String itemId) async {
    final String me = uid;
    if (me.isEmpty || itemId.isEmpty) return null;
    final snap = await _interests
        .where('userId', isEqualTo: me)
        .where('itemId', isEqualTo: itemId)
        .get(const GetOptions(source: Source.server))
        .timeout(TransactionGuard.readLimit);
    return snap.docs.isEmpty ? null : ComInterest.fromJson(snap.docs.first.data(), id: snap.docs.first.id);
  }

  // ---------------------------------------------------------------------------
  // Deals (spec 2.5, 3.4)
  // ---------------------------------------------------------------------------

  /// The customer's deals, live: the ones they buy and the ones they sell
  /// (two queries, the rules' two filters), each once, newest first.
  static Stream<List<ComDeal>> watchMyDeals() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <ComDeal>[]);
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? buying;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? selling;
    List<ComDeal>? bought;
    List<ComDeal>? sold;
    late final StreamController<List<ComDeal>> out;
    void emit() {
      if (bought != null && sold != null && !out.isClosed) out.add(ComRules.mergeDeals(bought!, sold!));
    }

    out = StreamController<List<ComDeal>>.broadcast(
      onListen: () {
        buying = _deals.where('buyerId', isEqualTo: me).snapshots().listen((s) {
          bought = _dealsOf(s);
          emit();
        }, onError: out.addError);
        selling = _deals.where('sellerId', isEqualTo: me).snapshots().listen((s) {
          sold = _dealsOf(s);
          emit();
        }, onError: out.addError);
      },
      onCancel: () async {
        final List<Future<void>> cancels = [if (buying != null) buying!.cancel(), if (selling != null) selling!.cancel()];
        buying = null;
        selling = null;
        bought = null;
        sold = null;
        await Future.wait(cancels);
      },
    );
    return out.stream.replayLatest();
  }

  /// The deal [id], live: null once missing or not readable.
  /// [confirmed]: only what the server confirmed (a website page's status).
  static Stream<ComDeal?> watchDeal(String id, {bool confirmed = false}) {
    if (uid.isEmpty || !PushTap.isDocId(id)) return Stream.value(null);
    return _deniedAsNull<ComDeal>(_docSnaps(_deals.doc(id), confirmed).map((s) => s.data() == null ? null : ComDeal.fromJson(s.data()!, id: s.id))).replayLatest();
  }

  /// The deal [id] as the server has it now; null when missing or not
  /// readable (not the customer's). Throws when it cannot be read.
  static Future<ComDeal?> readDeal(String id) async {
    if (uid.isEmpty || !PushTap.isDocId(id)) return null;
    final Map<String, dynamic>? data = await _read(_deals.doc(id));
    return data == null ? null : ComDeal.fromJson(data, id: id);
  }

  // ---------------------------------------------------------------------------
  // The catalogue (spec 2.2)
  // ---------------------------------------------------------------------------

  /// The active categories (by `order`, then name) and the active products
  /// of active categories (by name).
  static Future<({List<ComCategory> categories, List<ComProduct> products})> catalogue() async {
    final results = await Future.wait([
      _db.collection(ComCollections.categories).get().timeout(TransactionGuard.firestoreLimit),
      _db.collection(ComCollections.products).get().timeout(TransactionGuard.firestoreLimit),
    ]);
    final List<ComCategory> categories = [
      for (final d in results[0].docs)
        if (ComCategory.fromJson(d.data(), id: d.id).active) ComCategory.fromJson(d.data(), id: d.id),
    ]..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final Set<String> open = {for (final ComCategory c in categories) c.id};
    final List<ComProduct> products = [
      for (final d in results[1].docs)
        if (ComProduct.fromJson(d.data(), id: d.id) case final ComProduct p when p.active && open.contains(p.categoryId)) p,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return (categories: categories, products: products);
  }

  // ---------------------------------------------------------------------------
  // Documents (spec 2.7, 3.5; design D10): written by the app, as carpool's
  // ---------------------------------------------------------------------------

  /// `users/{uid}.commoditiesDocumentVerify` as a three-way flag.
  static bool? docFlagOf(Map<String, dynamic>? user) {
    final Object? v = user?[commoditiesVerifyField];
    return v is bool ? v : null;
  }

  /// The customer's documents flag, live (null: not sent, or a guest).
  static Stream<bool?> watchDocFlag() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(null);
    return _users.doc(me).snapshots().map((s) => docFlagOf(s.data())).replayLatest();
  }

  /// The customer's documents flag as the server has it now. Throws when it
  /// cannot be read.
  static Future<bool?> readDocFlag() async {
    final String me = uid;
    if (me.isEmpty) return null;
    return docFlagOf(await _read(_users.doc(me)));
  }

  /// Where the customer's documents stand, as the server has it now (the
  /// flag; when it is false, the uploads of the Commodities types too).
  /// Throws when it cannot be read.
  static Future<ComDocState> readDocState() async {
    final String me = uid;
    if (me.isEmpty) return ComDocState.needed;
    final bool? flag = await readDocFlag();
    if (flag != false) return ComRules.docState(flag, const {}, const []);
    final List<CpDocType> types = await docTypes();
    final Map<String, dynamic>? record = await _read(_db.collection(CollectionName.documentsVerify).doc(me));
    return ComRules.docState(flag, uploadsOf(record), [for (final CpDocType t in types) t.id]);
  }

  /// Where the customer's documents stand, live: the flag and the uploads
  /// of the Commodities types (read once when listened to). A guest:
  /// needed.
  static Stream<ComDocState> watchDocState() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(ComDocState.needed);
    StreamSubscription<bool?>? flagSub;
    StreamSubscription<Map<String, CpDocUpload>>? docsSub;
    bool flagRead = false;
    bool? flag;
    Map<String, CpDocUpload>? uploads;
    List<String>? typeIds;
    Object? typesError;
    StackTrace? typesStack;
    late final StreamController<ComDocState> out;
    void emit() {
      if (!flagRead || out.isClosed) return;
      // The uploads (and so the types) count only while the flag is false.
      if (flag != false) {
        out.add(ComRules.docState(flag, const {}, const []));
      } else if (typesError != null) {
        out.addError(typesError!, typesStack);
      } else if (uploads != null && typeIds != null) {
        out.add(ComRules.docState(flag, uploads!, typeIds!));
      }
    }

    out = StreamController<ComDocState>.broadcast(
      onListen: () {
        typesError = null;
        docTypes().then((types) {
          typeIds = [for (final CpDocType t in types) t.id];
          emit();
        }, onError: (Object e, StackTrace st) {
          typesError = e;
          typesStack = st;
          emit();
        });
        flagSub = watchDocFlag().listen((f) {
          flag = f;
          flagRead = true;
          emit();
        }, onError: out.addError);
        docsSub = watchMyDocs().listen((u) {
          uploads = u;
          emit();
        }, onError: out.addError);
      },
      onCancel: () async {
        final List<Future<void>> cancels = [if (flagSub != null) flagSub!.cancel(), if (docsSub != null) docsSub!.cancel()];
        flagSub = null;
        docsSub = null;
        flagRead = false;
        uploads = null;
        typeIds = null;
        await Future.wait(cancels);
      },
    );
    return out.stream.replayLatest();
  }

  /// The documents Spideli asks Commodities customers for (`documents`,
  /// `type == "commodities"`, enabled ones), by title.
  static Future<List<CpDocType>> docTypes() async {
    final snap = await _db.collection(CollectionName.documents).where('type', isEqualTo: commoditiesDocumentType).get().timeout(TransactionGuard.firestoreLimit);
    return [
      for (final d in snap.docs)
        if (d.data()['enable'] == true) CpDocType.fromJson(d.data(), id: d.id),
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  /// The customer's uploads (`documents_verify/{uid}`, every type's), by
  /// document id, live. Count only the Commodities types'
  /// (ComRules.commoditiesUploads, ComRules.docState).
  static Stream<Map<String, CpDocUpload>> watchMyDocs() {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <String, CpDocUpload>{});
    return _db.collection(CollectionName.documentsVerify).doc(me).snapshots().map((s) => uploadsOf(s.data())).replayLatest();
  }

  /// The uploads of a `documents_verify` record, by document id.
  static Map<String, CpDocUpload> uploadsOf(Map<String, dynamic>? record) {
    // Lenient: a record whose `documents` is not a list holds none.
    final Object? raw = record?['documents'];
    final List<Object?> list = raw is List ? raw : const [];
    final Map<String, CpDocUpload> out = {};
    for (final Object? e in list) {
      final CpDocUpload u = CpDocUpload.fromJson(e);
      if (u.documentId.isNotEmpty) out[u.documentId] = u;
    }
    return out;
  }

  /// Sends the document [type] ([front], and [back] when it has a back side)
  /// for Spideli's check: the photos (JPG, PNG or WEBP, under 8 MB) go to
  /// Storage under `commodities_documents/{uid}/`, the entry to
  /// `documents_verify/{uid}` (status `uploaded`, every other entry kept as
  /// stored), and the customer is being checked again
  /// (`commoditiesDocumentVerify: false`, an update, never a whole-user
  /// save), in one transaction. An approved document is not sent again.
  /// Throws ComException (why), StateError('sign_in_required'), or the
  /// failure of the upload or the write.
  static Future<void> sendDocument(CpDocType type, {required File front, File? back}) async {
    final String me = uid;
    if (me.isEmpty) throw StateError('sign_in_required');
    if (type.backSide && back == null) throw const ComException(ComRules.backMissingKey);
    final String frontExt = await _checkedPhoto(front);
    final String? backExt = back == null ? null : await _checkedPhoto(back);
    await TransactionGuard.requireOnline();
    final DocumentReference<Map<String, dynamic>> dv = _db.collection(CollectionName.documentsVerify).doc(me);
    // Before the upload, so a locked document leaves no file behind.
    if (_approved(await _read(dv), type.id)) throw const ComException(ComRules.approvedLockedKey);
    final int ms = now().millisecondsSinceEpoch;
    final String frontUrl = await uploader(front, '${ComStorage.documents}/$me/${type.id}_front_$ms$frontExt');
    final String backUrl = back == null ? '' : await uploader(back, '${ComStorage.documents}/$me/${type.id}_back_$ms$backExt');
    await _db
        .runTransaction<void>(
          (t) async {
            final snap = await t.get(dv);
            if (_approved(snap.data(), type.id)) throw const ComException(ComRules.approvedLockedKey);
            final List<Object?> current = (snap.data()?['documents'] as List?) ?? const [];
            final bool typed = (snap.data()?['type'] ?? '').toString().trim().isNotEmpty;
            t.set(dv, {
              'id': me,
              // The holder type, as carpool and the other apps write theirs.
              if (!typed) 'type': CpRules.documentHolderType,
              'documents': CpRules.docUploadsWith(current, documentId: type.id, frontImage: frontUrl, backImage: backUrl),
            }, SetOptions(merge: true));
            t.update(_users.doc(me), {commoditiesVerifyField: false});
          },
          timeout: TransactionGuard.firestoreLimit,
          maxAttempts: 1,
        )
        .timeout(TransactionGuard.firestoreLimit);
  }

  /// Whether the record [record] holds [documentId] approved.
  static bool _approved(Map<String, dynamic>? record, String documentId) => CpRules.docState(uploadsOf(record)[documentId]) == 'approved';

  /// The extension [file] is sent with; throws when it is not a JPG, PNG or
  /// WEBP, or is 8 MB or more (spec 3.5).
  static Future<String> _checkedPhoto(File file) async {
    final String? ext = ComRules.photoExtension(file.path);
    if (ext == null) throw const ComException(ComRules.photoTypeKey);
    if (await fileSize(file) >= ComRules.maxPhotoBytes) throw const ComException(ComRules.photoTooBigKey);
    return ext;
  }

  static Future<String> _upload(File file, String path) async {
    final String ext = ComRules.photoExtension(path) ?? '.jpg';
    final TaskSnapshot snap = await FirebaseStorage.instance
        .ref()
        .child(path)
        .putFile(file, SettableMetadata(contentType: ComRules.contentType(ext)))
        .timeout(const Duration(minutes: 2));
    return snap.ref.getDownloadURL();
  }
}
