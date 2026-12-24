import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/commodities_model.dart' show ComRegion, comText;
import 'package:customer/models/section_model.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/commodities_rules.dart' show ComRules;
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/push_tap.dart' show PushTap;
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/replay_latest.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/travel_rules.dart';
import 'package:flutter/foundation.dart';

// Spideli Travel (APP-SPEC-TR-TRAVEL; design .qa/specs/TRAVEL-DESIGN.md): what
// the Customer app reads. It writes nothing of Travel (spec 3.5; design
// T-D1): booking, cancelling and changing a ticket are the website's pages
// (travel_widgets.dart), followed here through Firestore.
//
// Every query carries the rules' own filter, equality only (no composite
// index; Firestore rules are not filters): the routes and a day's departures
// `sectionId` (and `date`), the tickets `customerId == me`. Sorted in Dart.
// `tr_companies` is never read (spec 4, question 2).
//
// The customer's own tickets only: a ticket whose `customerId` is not the
// signed-in customer's (another account's, left in the phone's cache) reads
// as none, and only the customer's own are kept on the phone (T-D8). Errors
// are logged by their runtime type only.
//
// Unit tested in test/travel_service_test.dart.

abstract final class TrService {
  /// The Firestore the service reads (tests give their own; else the app's).
  @visibleForTesting
  static FirebaseFirestore? db;

  static FirebaseFirestore get _db => db ?? FireStoreUtils.fireStore;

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

  /// The region chosen in the app's region picker (spec 2.1, rung 2; none
  /// ships today: null).
  @visibleForTesting
  static String? Function() pickedRegionSource = () => RegionService.selectedRegionId;

  /// The signed-in customer's uid ('' for a guest).
  static String get uid => uidSource();

  /// The time the screens compare departures and validity with.
  static DateTime clock() => now();

  /// The Preferences key of the copy of the ticket [code] (design T-D8).
  static String copyKey(String code) => 'tr_ticket_$code';

  /// The Preferences key of the codes kept, latest first.
  static const String copiesKey = 'tr_tickets_saved';

  static CollectionReference<Map<String, dynamic>> get _routes => _db.collection(TrCollections.routes);

  static CollectionReference<Map<String, dynamic>> get _departures => _db.collection(TrCollections.departures);

  static CollectionReference<Map<String, dynamic>> get _bookings => _db.collection(TrCollections.bookings);

  static bool _denied(Object e) => e is FirebaseException && e.code == 'permission-denied';

  /// [source] with a "not readable" answer (permission-denied) read as null;
  /// other errors pass.
  static Stream<T?> _deniedAsNull<T>(Stream<T?> source) => source.transform(
        StreamTransformer<T?, T?>.fromHandlers(handleError: (Object e, StackTrace st, EventSink<T?> sink) {
          if (_denied(e)) {
            sink.add(null);
          } else {
            sink.addError(e, st);
          }
        }),
      );

  /// Whether a snapshot is what the server confirmed: not from the phone's
  /// cache, no write of the phone's pending (a website page's status, design
  /// T-D1, never closes the page on the cache).
  static bool _confirmed(SnapshotMetadata m) => !m.isFromCache && !m.hasPendingWrites;

  static Stream<DocumentSnapshot<Map<String, dynamic>>> _docSnaps(DocumentReference<Map<String, dynamic>> ref, bool confirmed) =>
      confirmed ? ref.snapshots(includeMetadataChanges: true).where((s) => _confirmed(s.metadata)) : ref.snapshots();

  static Stream<QuerySnapshot<Map<String, dynamic>>> _querySnaps(Query<Map<String, dynamic>> query, bool confirmed) =>
      confirmed ? query.snapshots(includeMetadataChanges: true).where((s) => _confirmed(s.metadata)) : query.snapshots();

  /// One document read from the server: null when missing or not readable.
  /// Throws when it cannot be read (offline, too slow).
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
  // The section and the customer's region (spec 2.1; design T-D2, T-D11)
  // ---------------------------------------------------------------------------

  /// The Travel section, for a screen opened without one (a push, a notice):
  /// the current section when it is the Travel one (and [sectionId]'s, when
  /// given), else `sections/{sectionId}` when it is a Travel section, else
  /// the first active Travel section; null when none. Never sets
  /// `Constant.sectionConstantModel`.
  static Future<SectionModel?> section({String? sectionId}) async {
    final SectionModel? current = Constant.sectionConstantModel;
    final String id = sectionId?.trim() ?? '';
    if (current != null && isTravelFlag(current.serviceTypeFlag) && (id.isEmpty || current.id == id)) return current;
    final CollectionReference<Map<String, dynamic>> sections = _db.collection(CollectionName.sections);
    try {
      if (PushTap.isDocId(id)) {
        final snap = await sections.doc(id).get().timeout(TransactionGuard.readLimit);
        final Map<String, dynamic>? data = snap.data();
        if (data != null && isTravelFlag(data['serviceTypeFlag']?.toString())) return SectionModel.fromJson({...data, 'id': snap.id});
      }
      final q = await sections.where('serviceTypeFlag', isEqualTo: travelFlag).where('isActive', isEqualTo: true).limit(1).get().timeout(TransactionGuard.readLimit);
      if (q.docs.isEmpty) return null;
      return SectionModel.fromJson({...q.docs.first.data(), 'id': q.docs.first.id});
    } catch (e) {
      debugPrint('travel: section not read (${e.runtimeType})');
      return null;
    }
  }

  /// The customer's region in [section] (spec 2.1; design T-D2: Commodities'
  /// rule, ComRules.customerRegion), from a fresh read of `users/{uid}`
  /// (the signed-in profile when it cannot be read); null: none known, the
  /// search shows every region of the section.
  static Future<ComRegion?> customerRegion(SectionModel section) async {
    await RegionService.ensureLoaded();
    final String me = uid;
    Map<String, dynamic>? user;
    if (me.isNotEmpty) {
      try {
        user = (await _db.collection(CollectionName.users).doc(me).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit)).data();
      } catch (e) {
        debugPrint('travel: account not read for the region (${e.runtimeType})');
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
  // Routes and departures (spec 2.3, 2.4, 3.1, 3.2; design T-D4-T-D6)
  // ---------------------------------------------------------------------------

  /// The routes of the section [sectionId], live (every route: the search
  /// keeps the active ones of the region, TrRules.cities / shortcuts).
  /// Nothing for a guest (signed-in reads, spec 4).
  static Stream<List<TrRoute>> watchRoutes(String sectionId) {
    if (uid.isEmpty || sectionId.trim().isEmpty) return Stream.value(const <TrRoute>[]);
    return _routes
        .where('sectionId', isEqualTo: sectionId.trim())
        .snapshots()
        .map((s) => [for (final d in s.docs) TrRoute.fromJson(d.data(), id: d.id)])
        .replayLatest();
  }

  /// The departures of the section [sectionId] on the day [date]
  /// ("2026-12-23", TrRules.dayKey), live, by `departAt` then id: every one
  /// of that day (the search keeps the ones on sale, TrRules.results).
  static Stream<List<TrDeparture>> watchDepartures(String sectionId, String date) {
    if (uid.isEmpty || sectionId.trim().isEmpty || date.trim().isEmpty) return Stream.value(const <TrDeparture>[]);
    return _departures
        .where('sectionId', isEqualTo: sectionId.trim())
        .where('date', isEqualTo: date.trim())
        .snapshots()
        .map((s) => [for (final d in s.docs) TrDeparture.fromJson(d.data(), id: d.id)]..sort(TrRules.byDeparture))
        .replayLatest();
  }

  /// The search's results (spec 3.1; design T-D5): [watchDepartures] kept to
  /// [regionId] (null: every region), [from] and [to], on sale at each event
  /// (a departure stays `scheduled` until the hourly job).
  static Stream<List<TrDeparture>> watchResults(String sectionId, String date, {String? regionId, String? from, String? to}) =>
      watchDepartures(sectionId, date).map((all) => TrRules.results(all, regionId: regionId, from: from, to: to, now: now()));

  /// The departure [id], live: null when missing or not readable.
  /// [confirmed]: only what the server confirmed.
  static Stream<TrDeparture?> watchDeparture(String id, {bool confirmed = false}) {
    if (uid.isEmpty || !PushTap.isDocId(id.trim())) return Stream.value(null);
    return _deniedAsNull<TrDeparture>(_docSnaps(_departures.doc(id.trim()), confirmed).map((s) => s.data() == null ? null : TrDeparture.fromJson(s.data()!, id: s.id))).replayLatest();
  }

  /// The departure [id] as the server has it now; null when missing or not
  /// readable. Throws when it cannot be read (offline).
  static Future<TrDeparture?> readDeparture(String id) async {
    if (uid.isEmpty || !PushTap.isDocId(id.trim())) return null;
    final Map<String, dynamic>? data = await _read(_departures.doc(id.trim()));
    return data == null ? null : TrDeparture.fromJson(data, id: id.trim());
  }

  // ---------------------------------------------------------------------------
  // The customer's tickets (spec 2.5, 3.3, 3.4; design T-D7, T-D8)
  // ---------------------------------------------------------------------------

  /// [data] of the ticket [code] as the customer [me] may see it: null when
  /// missing or another customer's.
  static TrBooking? _mine(Map<String, dynamic>? data, String code, String me) {
    if (data == null || me.isEmpty) return null;
    final TrBooking b = TrBooking.fromJson(data, id: code);
    return b.customerId == me ? b : null;
  }

  /// The customer's tickets, live, the latest departure first (design
  /// T-D7). [confirmed]: only what the server confirmed (a website page's
  /// status). Nothing for a guest.
  static Stream<List<TrBooking>> watchMyTickets({bool confirmed = false}) {
    final String me = uid;
    if (me.isEmpty) return Stream.value(const <TrBooking>[]);
    return _querySnaps(_bookings.where('customerId', isEqualTo: me), confirmed)
        .map((s) => TrRules.sortTickets([
              for (final d in s.docs)
                if (_mine(d.data(), d.id, me) case final TrBooking b) b,
            ]))
        .replayLatest();
  }

  /// The codes of the customer's tickets on the server now (before the
  /// website books a new one, design T-D1). Throws when it cannot be read.
  static Future<Set<String>> myTicketCodes() async {
    final String me = uid;
    if (me.isEmpty) return const <String>{};
    final snap = await _bookings.where('customerId', isEqualTo: me).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.firestoreLimit);
    return {for (final d in snap.docs) d.id};
  }

  /// The customer's first ticket not in [before], live, as the server
  /// confirms it: `{code, status}`, or null while there is none.
  static Stream<Map<String, dynamic>?> watchNewTicket(Set<String> before) => watchMyTickets(confirmed: true).map((mine) => TrRules.newTicketOf(mine, before));

  /// [watchNewTicket], read from the server (null when it cannot be read).
  static Future<Map<String, dynamic>?> readNewTicket(Set<String> before) async {
    final String me = uid;
    if (me.isEmpty) return null;
    try {
      final snap = await _bookings.where('customerId', isEqualTo: me).get(const GetOptions(source: Source.server)).timeout(TransactionGuard.readLimit);
      return TrRules.newTicketOf(
        TrRules.sortTickets([
          for (final d in snap.docs)
            if (_mine(d.data(), d.id, me) case final TrBooking b) b,
        ]),
        before,
      );
    } catch (e) {
      debugPrint('travel: new ticket not read (${e.runtimeType})');
      return null;
    }
  }

  /// The ticket [code], live: null when missing, not readable or another
  /// customer's. Offline, Firestore's cache gives its last copy; the screen
  /// falls back to [cachedTicket] when this errors or has nothing.
  /// [confirmed]: only what the server confirmed (a website page's status).
  static Stream<TrBooking?> watchTicket(String code, {bool confirmed = false}) {
    final String me = uid;
    final String id = code.trim();
    if (me.isEmpty || !PushTap.isDocId(id)) return Stream.value(null);
    return _deniedAsNull<TrBooking>(_docSnaps(_bookings.doc(id), confirmed).map((s) => _mine(s.data(), s.id, me))).replayLatest();
  }

  /// The ticket [code] as the server has it now; null when missing, not
  /// readable or another customer's. Throws when it cannot be read.
  static Future<TrBooking?> readTicket(String code) async {
    final String me = uid;
    final String id = code.trim();
    if (me.isEmpty || !PushTap.isDocId(id)) return null;
    return _mine(await _read(_bookings.doc(id)), id, me);
  }

  // ---------------------------------------------------------------------------
  // The copy kept on the phone (design T-D8)
  // ---------------------------------------------------------------------------

  /// Keeps a copy of the customer's own ticket [b] on the phone (the fields
  /// the card shows), latest first, at most TrRules.maxSavedTickets (the
  /// oldest is removed). Another customer's ticket is never kept. Never
  /// throws.
  static Future<void> saveTicketCopy(TrBooking b) async {
    final String me = uid;
    if (me.isEmpty || b.customerId != me || !PushTap.isDocId(b.code)) return;
    try {
      // Another account's copies (signed in before on this phone) go first.
      await clearCopies(keepFor: me);
      await Preferences.setString(copyKey(b.code), jsonEncode(b.toCache(savedAt: now())));
      final List<String> codes = [b.code, ...savedCodes().where((c) => c != b.code)];
      for (final String old in codes.skip(TrRules.maxSavedTickets)) {
        await Preferences.clearKeyData(copyKey(old));
      }
      await Preferences.setString(copiesKey, jsonEncode(codes.take(TrRules.maxSavedTickets).toList()));
    } catch (e) {
      debugPrint('travel: ticket copy not kept (${e.runtimeType})');
    }
  }

  /// Removes the copy of the ticket [code] (the server says it is gone or
  /// not the customer's any more: a stale copy must not show its QR code).
  /// Never throws.
  static Future<void> dropTicketCopy(String code) async {
    final String id = code.trim();
    if (id.isEmpty) return;
    try {
      await Preferences.clearKeyData(copyKey(id));
      final List<String> codes = savedCodes();
      if (codes.contains(id)) await Preferences.setString(copiesKey, jsonEncode(codes.where((c) => c != id).toList()));
    } catch (e) {
      debugPrint('travel: ticket copy not removed (${e.runtimeType})');
    }
  }

  /// Removes the copies kept on the phone: every one (sign-out, an account
  /// deleted), or every one that is not [keepFor]'s (another account signed
  /// in on this phone). Passengers' names never stay for the next account.
  /// Never throws.
  static Future<void> clearCopies({String keepFor = ''}) async {
    try {
      final List<String> kept = [];
      for (final String code in savedCodes()) {
        String owner = '';
        try {
          final Object? copy = jsonDecode(Preferences.getString(copyKey(code)));
          if (copy is Map) owner = comText(copy['customerId']);
        } catch (_) {
          owner = '';
        }
        if (keepFor.isNotEmpty && owner == keepFor) {
          kept.add(code);
        } else {
          await Preferences.clearKeyData(copyKey(code));
        }
      }
      if (kept.isEmpty) {
        await Preferences.clearKeyData(copiesKey);
      } else {
        await Preferences.setString(copiesKey, jsonEncode(kept));
      }
    } catch (e) {
      debugPrint('travel: ticket copies not cleared (${e.runtimeType})');
    }
  }

  /// The codes of the copies kept, latest first.
  static List<String> savedCodes() {
    try {
      final Object? list = jsonDecode(Preferences.getString(copiesKey, defaultValue: '[]'));
      return [for (final Object? c in (list is List ? list : const [])) if (c is String && c.isNotEmpty) c];
    } catch (_) {
      return const [];
    }
  }

  /// The copy of the ticket [code] kept on the phone, null when none, not
  /// readable, or another customer's (an account signed in before).
  static TrBooking? cachedTicket(String code) {
    final String me = uid;
    final String id = code.trim();
    if (me.isEmpty || !PushTap.isDocId(id)) return null;
    try {
      final String raw = Preferences.getString(copyKey(id));
      if (raw.isEmpty) return null;
      final TrBooking? b = TrBooking.fromCache(jsonDecode(raw));
      return b != null && b.code == id && b.customerId == me ? b : null;
    } catch (_) {
      return null;
    }
  }
}
