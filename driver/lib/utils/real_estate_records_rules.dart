import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;

import '../models/real_estate_model.dart';
import '../models/real_estate_records.dart';
import 'real_estate_rules.dart';

// Spideli Real Estate, phase 2 (10 Dec 2026): the rules the Store panel, the
// website and the admin already apply, for what the apps show and write:
// RE4 (an owner hands a property to an agency), RE5 (the tenant's leases and
// rents), RE5b (the tenant's reports, the owner's approval of repairs), RE6
// (projects, units, reservations) and RE9 (the owner's monthly statement).
// The texts of the problems are translation keys (the screens add `.tr`).
//
// This file is the same in the Customer and the Driver app (copy it; md5
// checked), with lib/models/real_estate_records.dart. Unit tested in
// test/real_estate_records_test.dart.

int _latestFirst(DateTime? x, DateTime? y) {
  if (x == null && y == null) return 0;
  if (x == null) return 1;
  if (y == null) return -1;
  return y.compareTo(x);
}

/// A number without needless decimals ("8", "7.5").
String rePlainNumber(num v) {
  if (v == v.roundToDouble()) return v.round().toString();
  return v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

// -----------------------------------------------------------------------------
// RE4: an owner hands a property to an agency
// -----------------------------------------------------------------------------

/// What stops the owner's request or answer on a mandate (RE4 3.1).
enum ReMandateProblem {
  propertyRequired('Choose the property.'),
  propertyNotFree('This property cannot be handed to an agency now: it is managed by an agency, closed, or already asked.'),
  agencyRequired('Choose the agency.'),
  agencyNotOffered('This agency no longer manages properties here: choose another one.'),
  feeChanged("This agency's fee changed: check it and accept it again."),
  feeNotAccepted("Tick the box to accept the agency's fee."),
  notAllowed('This request changed meanwhile: check it again.'),
  reasonTooLong('The reason is too long (1000 characters at most).');

  const ReMandateProblem(this.message);

  /// Its translation key.
  final String message;
}

abstract final class ReMandateRules {
  static const int reasonMax = 1000;

  /// The notice when the region sets none (RE4 2.4).
  static const int defaultNoticeDays = 30;

  /// [p] can be handed to an agency (RE4 3.1 1): the owner's, managed by
  /// them, not sold or archived, with no open mandate.
  static bool canHand(ReProperty p, String uid, Iterable<ReMandate> mandates) =>
      uid.isNotEmpty &&
      p.ownerId == uid &&
      !p.managedByAgency &&
      p.status != ReStatus.sold &&
      p.status != ReStatus.archived &&
      !mandates.any((m) => m.propertyId == p.id && m.isOpen);

  /// [a] is offered for [p] (RE4 3.1 2): the property's section and region,
  /// active, approved, with a management fee.
  static bool offers(ReAgency a, ReProperty p) =>
      a.isActive && a.approved && a.managementFee != null && a.sectionId.isNotEmpty && a.sectionId == p.sectionId && a.regionId.isNotEmpty && a.regionId == p.regionId;

  /// "8 %", "7.5 %".
  static String feeText(num fee) => '${rePlainNumber(fee)} %';

  /// `rem_<milliseconds>_<10 lowercase letters / digits>`.
  static String newMandateId(DateTime now, [Random? random]) => ReRules.newId('rem', now, random);

  /// What stops handing [property] to [agency]; null: it can go. [feeShown]:
  /// the fee the owner accepted on screen, compared with the agency's now.
  static ReMandateProblem? handProblem({
    ReProperty? property,
    ReAgency? agency,
    required String uid,
    required Iterable<ReMandate> mandates,
    required bool feeAccepted,
    num? feeShown,
  }) {
    if (property == null) return ReMandateProblem.propertyRequired;
    if (!canHand(property, uid, mandates)) return ReMandateProblem.propertyNotFree;
    if (agency == null) return ReMandateProblem.agencyRequired;
    if (!offers(agency, property)) return ReMandateProblem.agencyNotOffered;
    if (feeShown != null && agency.managementFee != feeShown) return ReMandateProblem.feeChanged;
    if (!feeAccepted) return ReMandateProblem.feeNotAccepted;
    return null;
  }

  /// A line of the history, by the owner. Its time is the phone's: a
  /// server time cannot go in a list.
  static Map<String, dynamic> historyLine(DateTime at, String action, String note) => {'at': Timestamp.fromDate(at), 'by': 'owner', 'action': action, 'note': note};

  /// The new mandate (RE4 2.1, 3.1 4): `requested`, the agency's fee read
  /// now, server times, one history line ("8 %").
  static Map<String, dynamic> newMandate({required String id, required ReProperty property, required ReAgency agency, required String uid, required DateTime now}) => {
        'id': id,
        'propertyId': property.id,
        'propertyTitle': property.title,
        'ownerId': uid,
        'agencyId': agency.id,
        'agencyName': agency.name,
        'sectionId': property.sectionId,
        'regionId': property.regionId,
        'feePercent': agency.managementFee,
        'status': ReMandateStatus.requested,
        'requestedAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'history': [historyLine(now, 'requested', feeText(agency.managementFee ?? 0))],
      };

  /// "Withdraw the request" is offered (RE4 3.1: while waiting).
  static bool canWithdraw(ReMandate m, String uid) => uid.isNotEmpty && m.ownerId == uid && m.status == ReMandateStatus.requested;

  /// "Take the property back" is offered (RE4 3.1: while managed).
  static bool canTakeBack(ReMandate m, String uid) => uid.isNotEmpty && m.ownerId == uid && m.status == ReMandateStatus.active;

  /// Withdrawing (RE4 3.1): `cancelled` and a history line.
  static Map<String, dynamic> withdrawWrite(ReMandate m, DateTime now) => {
        'status': ReMandateStatus.cancelled,
        'history': [...m.historyRaw, historyLine(now, 'cancelled', '')],
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Taking the property back (RE4 3.1): `ending`, notice by the owner now,
  /// `endsAt` = now + [noticeDays] (0: now, the server's time; the admin's
  /// hourly job then gives it back), the reason and a history line. Never
  /// the property's `managedBy` / `agencyId` / `mandateId`.
  static Map<String, dynamic> takeBackWrite(ReMandate m, {required int noticeDays, required String reason, required DateTime now}) => {
        'status': ReMandateStatus.ending,
        'noticeBy': 'owner',
        'noticeAt': FieldValue.serverTimestamp(),
        'endsAt': noticeDays <= 0 ? FieldValue.serverTimestamp() : Timestamp.fromDate(now.add(Duration(days: noticeDays))),
        'endReason': reason.trim(),
        'history': [...m.historyRaw, historyLine(now, 'notice', reason.trim())],
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Open ones first, then the newest (RE4 3.1).
  static int listOrder(ReMandate a, ReMandate b) {
    if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
    final int byDate = _latestFirst(a.requestedAt ?? a.createdAt, b.requestedAt ?? b.createdAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }

  /// The mandate that manages or was asked for [p]: its `mandateId`, else
  /// its open one.
  static ReMandate? of(ReProperty p, Iterable<ReMandate> mandates) {
    for (final ReMandate m in mandates) {
      if (p.mandateId.isNotEmpty && m.id == p.mandateId) return m;
    }
    for (final ReMandate m in mandates) {
      if (m.propertyId == p.id && m.isOpen) return m;
    }
    return null;
  }
}

// -----------------------------------------------------------------------------
// RE5: the tenant's leases and rents
// -----------------------------------------------------------------------------

abstract final class ReLeaseRules {
  /// The website (RE5 3.4).
  static const String siteBase = 'https://spideli.com';

  static String _base(String base) => base.trim().replaceFirst(RegExp(r'/+$'), '');

  /// The tenant's leases.
  static Uri leasesPage({String base = siteBase}) => Uri.parse('${_base(base)}/my-rentals');

  /// A lease: accept or refuse it.
  static Uri leasePage(String leaseId, {String base = siteBase}) => Uri.parse('${_base(base)}/my-rentals/${Uri.encodeComponent(leaseId)}');

  /// A rent: pay it, or declare it paid another way.
  static Uri rentPage(String rentId, {String base = siteBase}) => Uri.parse('${_base(base)}/my-rentals/rent/${Uri.encodeComponent(rentId)}');

  /// Waiting ones first, then the newest (RE5 3.1).
  static int listOrder(ReLease a, ReLease b) {
    final bool x = a.status == ReLeaseStatus.pending, y = b.status == ReLeaseStatus.pending;
    if (x != y) return x ? -1 : 1;
    final int byDate = _latestFirst(a.createdAt, b.createdAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }

  /// The newest month first (RE5 3.2).
  static int rentsNewestFirst(ReLeaseRent a, ReLeaseRent b) {
    final int byPeriod = b.period.compareTo(a.period);
    return byPeriod != 0 ? byPeriod : b.id.compareTo(a.id);
  }

  /// The rent "Pay the rent" opens (RE5 3.1): the oldest due or late one.
  static ReLeaseRent? rentToPay(Iterable<ReLeaseRent> rents) {
    final List<ReLeaseRent> open = rents.where((r) => r.toPay).toList()..sort((a, b) => a.period.compareTo(b.period));
    return open.isEmpty ? null : open.first;
  }

  /// The late rents (RE5 3.1).
  static int lateCount(Iterable<ReLeaseRent> rents) => rents.where((r) => r.status == ReRentStatus.late).length;

  /// The first day of [period] ("2027-01"); null when it is not a month.
  static DateTime? monthOf(String period) {
    final RegExpMatch? m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(period.trim());
    if (m == null) return null;
    final int month = int.parse(m[2]!);
    if (month < 1 || month > 12) return null;
    return DateTime(int.parse(m[1]!), month);
  }

  /// The due day of the rent of [period] (RE5 2.2: the period and the
  /// lease's due day, never `dueDate` in the phone's time zone).
  static DateTime? dueOn(String period, int dueDay) {
    final DateTime? month = monthOf(period);
    return month == null ? null : DateTime(month.year, month.month, dueDay.clamp(1, 28));
  }

  /// A rent push (RE5 3.5) opens the rent while it is to pay, else the lease.
  static bool pushOpensRent(ReLeaseRent? rent) => rent != null && rent.toPay;

  /// The lease is the tenant's own and they may answer it (RE5 3.2).
  static bool awaitsTenant(ReLease l, String uid) => uid.isNotEmpty && l.tenantId == uid && l.status == ReLeaseStatus.pending;
}

/// The wallet lines of a rent paid through Spideli (RE5 2.3, RE5b 2.4): the
/// website writes them with `order_id` the rent's id (`rel_..._2027-01`), no
/// `regionId`, and an English note: "Real Estate rent 2027-01" (the tenant's
/// payment `_t`, the owner's `_o` and the agency's `_a` shares) or "Real
/// Estate repair reimbursement 2027-01" (`_r`).
abstract final class ReRentWalletLine {
  static const String rentKey = 'Real Estate rent (@month)';
  static const String repairKey = 'Real Estate repair reimbursement (@month)';

  static final RegExp _rent = RegExp(r'^Real Estate rent (\d{4}-\d{2})$');
  static final RegExp _repair = RegExp(r'^Real Estate repair reimbursement (\d{4}-\d{2})$');

  /// A line of a rent: its order id is a rent's (whose region is the rent's).
  static bool isRentOrder(String? orderId) => (orderId ?? '').trim().startsWith('rel_');

  /// The line's title key and its month ("2027-01"), null for any other note.
  static ({String key, String period})? title(String? note) {
    final String n = (note ?? '').trim();
    final RegExpMatch? rent = _rent.firstMatch(n);
    if (rent != null && ReLeaseRules.monthOf(rent[1]!) != null) return (key: rentKey, period: rent[1]!);
    final RegExpMatch? repair = _repair.firstMatch(n);
    if (repair != null && ReLeaseRules.monthOf(repair[1]!) != null) return (key: repairKey, period: repair[1]!);
    return null;
  }
}

// -----------------------------------------------------------------------------
// RE5b: the tenant's reports and the owner's approval of repairs
// -----------------------------------------------------------------------------

/// What stops a tenant's report or reply (RE5b 3.1, 3.2).
enum ReTicketProblem {
  leaseNotActive('You can report a problem only while the lease is active.'),
  kindRequired('Choose a repair or a complaint.'),
  titleRequired('Enter the subject.'),
  titleTooLong('The subject is too long (120 characters at most).'),
  descriptionRequired('Describe what happens.'),
  descriptionTooLong('The description is too long (2000 characters at most).'),
  tooManyPhotos('6 photos at most.'),
  closed('This report is closed: it takes no more messages.'),
  replyEmpty('Write a message or add a photo.'),
  replyTooLong('The message is too long (2000 characters at most).'),
  tooManyReplyPhotos('4 photos at most.');

  const ReTicketProblem(this.message);

  /// Its translation key.
  final String message;
}

abstract final class ReTicketRules {
  static const int titleMax = 120;
  static const int descriptionMax = 2000;
  static const int photosMax = 6;
  static const int replyMax = 2000;
  static const int replyPhotosMax = 4;

  /// `rtk_<milliseconds>_<10 lowercase letters / digits>`.
  static String newTicketId(DateTime now, [Random? random]) => ReRules.newId('rtk', now, random);

  /// "Report a problem" is offered (RE5b 3.1): the tenant's active lease.
  static bool canReport(ReLease l, String uid) => uid.isNotEmpty && l.tenantId == uid && l.status == ReLeaseStatus.active;

  /// What stops the report; null: it can go.
  static ReTicketProblem? reportProblem({required ReLease lease, required String uid, required String kind, required String title, required String description, required int photos}) {
    if (!canReport(lease, uid)) return ReTicketProblem.leaseNotActive;
    if (!ReTicketKind.all.contains(kind)) return ReTicketProblem.kindRequired;
    if (title.trim().isEmpty) return ReTicketProblem.titleRequired;
    if (title.trim().length > titleMax) return ReTicketProblem.titleTooLong;
    if (description.trim().isEmpty) return ReTicketProblem.descriptionRequired;
    if (description.trim().length > descriptionMax) return ReTicketProblem.descriptionTooLong;
    if (photos > photosMax) return ReTicketProblem.tooManyPhotos;
    return null;
  }

  /// The new report (RE5b 2.1, 3.2): copied from the active lease, `open`,
  /// no message, no repair, `source: "app"`, server times.
  static Map<String, dynamic> newTicket({
    required String id,
    required ReLease lease,
    required String uid,
    required String tenantName,
    required String kind,
    required String title,
    required String description,
    required bool urgent,
    required List<String> photos,
  }) =>
      {
        'id': id,
        'kind': kind,
        'title': title.trim(),
        'description': description.trim(),
        'photos': photos,
        'urgency': urgent ? 'urgent' : 'normal',
        'status': ReTicketStatus.open,
        'messages': <Map<String, dynamic>>[],
        'leaseId': lease.id,
        'propertyId': lease.propertyId,
        'propertyTitle': lease.propertyTitle,
        'tenantId': uid,
        'tenantName': tenantName.trim(),
        'ownerId': lease.ownerId,
        'agencyId': lease.agencyId,
        'sectionId': lease.sectionId,
        'regionId': lease.regionId,
        'repairId': '',
        'closedAt': null,
        'closedBy': '',
        'source': 'app',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// The tenant may reply to and close [t] (RE5b 3.2): theirs, not closed.
  static bool canReply(ReTicket t, String uid) => uid.isNotEmpty && t.tenantId == uid && !t.isClosed;

  /// What stops the reply; null: it can go.
  static ReTicketProblem? replyProblem(ReTicket t, String uid, {required String text, required int photos}) {
    if (!canReply(t, uid)) return ReTicketProblem.closed;
    if (text.trim().isEmpty && photos == 0) return ReTicketProblem.replyEmpty;
    if (text.trim().length > replyMax) return ReTicketProblem.replyTooLong;
    if (photos > replyPhotosMax) return ReTicketProblem.tooManyReplyPhotos;
    return null;
  }

  /// A reply (RE5b 3.2): one more message by the tenant (the phone's time:
  /// a server time cannot go in a list); a solved report opens again.
  static Map<String, dynamic> replyWrite(ReTicket t, {required String name, required String text, required List<String> photos, required DateTime now}) => {
        'messages': [
          ...t.messagesRaw,
          {'at': Timestamp.fromDate(now), 'by': 'tenant', 'name': name.trim(), 'text': text.trim(), 'photos': photos},
        ],
        if (t.status == ReTicketStatus.solved) 'status': ReTicketStatus.open,
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Closing it (RE5b 3.2).
  static Map<String, dynamic> closeWrite() => {
        'status': ReTicketStatus.closed,
        'closedBy': 'tenant',
        'closedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  static int _rank(String status) => switch (status) {
        ReTicketStatus.open || ReTicketStatus.inProgress => 0,
        ReTicketStatus.solved => 1,
        _ => 2,
      };

  /// Open ones first (urgent first among them), then solved, then closed;
  /// the newest first in each.
  static int listOrder(ReTicket a, ReTicket b) {
    final int byRank = _rank(a.status).compareTo(_rank(b.status));
    if (byRank != 0) return byRank;
    if (_rank(a.status) == 0 && a.urgent != b.urgent) return a.urgent ? -1 : 1;
    final int byDate = _latestFirst(a.createdAt, b.createdAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }
}

/// What stops the owner's answer on a repair (RE5b 3.3).
enum ReRepairProblem {
  notWaiting('This repair was already answered.'),
  noteRequired('Write why you refuse it.'),
  noteTooLong('The note is too long (1000 characters at most).');

  const ReRepairProblem(this.message);

  /// Its translation key.
  final String message;
}

abstract final class ReRepairRules {
  static const int noteMax = 1000;

  /// The owner answers [r] (RE5b 3.3): theirs, waiting for them.
  static bool canAnswer(ReRepair r, String uid) => uid.isNotEmpty && r.ownerId == uid && r.waitingForOwner;

  /// What stops the answer; null: it can go. Refusing needs a note.
  static ReRepairProblem? answerProblem(ReRepair r, String uid, {required bool approve, required String note}) {
    if (!canAnswer(r, uid)) return ReRepairProblem.notWaiting;
    if (!approve && note.trim().isEmpty) return ReRepairProblem.noteRequired;
    if (note.trim().length > noteMax) return ReRepairProblem.noteTooLong;
    return null;
  }

  /// Approving (RE5b 3.3): `approved`, all of the cost still to take from
  /// the rents, when and the owner's note.
  static Map<String, dynamic> approveWrite(ReRepair r, {required String note}) => {
        'status': ReRepairStatus.approved,
        'remaining': r.cost,
        'approvedAt': FieldValue.serverTimestamp(),
        'ownerAnswer': {'at': FieldValue.serverTimestamp(), 'note': note.trim()},
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Refusing (RE5b 3.3): `refused` with the owner's note.
  static Map<String, dynamic> refuseWrite({required String note}) => {
        'status': ReRepairStatus.refused,
        'ownerAnswer': {'at': FieldValue.serverTimestamp(), 'note': note.trim()},
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Waiting for the owner first, then the newest.
  static int listOrder(ReRepair a, ReRepair b) {
    if (a.waitingForOwner != b.waitingForOwner) return a.waitingForOwner ? -1 : 1;
    final int byDate = _latestFirst(a.createdAt, b.createdAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }
}

// -----------------------------------------------------------------------------
// RE6: projects, units and reservations
// -----------------------------------------------------------------------------

/// What stops a client's reservation request (RE6 3.3), the website's texts.
enum ReReservationProblem {
  signIn('Please log in to reserve a unit.'),
  projectClosed('This project no longer takes reservations.'),
  ownProject('This is your own project.'),
  unitRequired('Choose a unit.'),
  unitTaken('This unit is no longer available.'),
  alreadyAsked('You have already asked to reserve this unit.'),
  messageTooLong('The message is too long (1000 characters at most).');

  const ReReservationProblem(this.message);

  /// Its translation key.
  final String message;
}

abstract final class ReProjectRules {
  static const int messageMax = 1000;

  /// The website's page of a project.
  static Uri projectPage(String projectId, {String base = ReLeaseRules.siteBase}) =>
      Uri.parse('${base.trim().replaceFirst(RegExp(r'/+$'), '')}/real-estate/project/${Uri.encodeComponent(projectId)}');

  /// Public (RE6 2.1): not cancelled, not hidden, and accepted by the owner
  /// when an agency made it for them.
  static bool isPublic(ReProject p) =>
      p.status != ReProjectStatus.cancelled && !p.hidden && (p.agencyId.isEmpty || p.ownerId.isEmpty || p.ownerStatus == ReOwnerStatus.accepted);

  /// On the customer's Real Estate home (RE6 3.1): public, of the section,
  /// in the customer's regions (none known: every region).
  static bool listed(ReProject p, {required String sectionId, required List<String> customerRegions}) =>
      isPublic(p) && p.sectionId == sectionId && (customerRegions.isEmpty || customerRegions.contains(p.regionId));

  /// Under construction first, then the latest (RE6 3.1).
  static int homeOrder(ReProject a, ReProject b) {
    final bool x = a.status == ReProjectStatus.active, y = b.status == ReProjectStatus.active;
    if (x != y) return x ? -1 : 1;
    final int byDate = _latestFirst(a.createdAt, b.createdAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }

  /// The available units and the lowest available price (RE6 3.1).
  static ({int available, num? from}) unitsSummary(Iterable<RePresaleUnit> units) {
    int n = 0;
    num? low;
    for (final RePresaleUnit u in units) {
      if (!u.available) continue;
      n++;
      if (low == null || u.price < low) low = u.price;
    }
    return (available: n, from: low);
  }

  /// Available first, then the cheapest, then by title.
  static int unitOrder(RePresaleUnit a, RePresaleUnit b) {
    if (a.available != b.available) return a.available ? -1 : 1;
    final int byPrice = a.price.compareTo(b.price);
    if (byPrice != 0) return byPrice;
    final int byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
  }

  /// "expected {Mon YYYY}": the day of [expectedEnd] ("Y-m-d").
  static DateTime? expectedOn(ReProject p) => reDayOf(p.expectedEnd);

  /// An agency's project waiting for the owner's answer (D36).
  static bool waitingForOwner(ReProject p) => p.forOwnerByAgency && p.ownerStatus == ReOwnerStatus.pending;

  /// The owner's list (RE6 4.1): waiting first, then the latest.
  static int ownerOrder(ReProject a, ReProject b) {
    final bool x = waitingForOwner(a), y = waitingForOwner(b);
    if (x != y) return x ? -1 : 1;
    final int byDate = _latestFirst(a.createdAt, b.createdAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }

  /// The owner may accept or refuse [p] (RE6 4.2).
  static bool canAnswer(ReProject p, String uid) => uid.isNotEmpty && p.ownerId == uid && waitingForOwner(p);

  /// The owner's answer (RE6 4.2).
  static Map<String, dynamic> ownerAnswerWrite({required bool accept}) => {
        'ownerStatus': accept ? ReOwnerStatus.accepted : ReOwnerStatus.refused,
        'ownerAnsweredAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Spent (RE6 2.3): the sum of the expenses.
  static num spent(Iterable<ReProjectExpense> expenses) => expenses.fold<num>(0, (total, e) => total + e.amount);

  /// Left: the budget less the spending; null without a budget.
  static num? left(num? budget, num spent) => budget == null ? null : budget - spent;

  /// The latest first (the updates' `at`, the expenses' `date`).
  static int updatesLatestFirst(ReProjectUpdate a, ReProjectUpdate b) {
    final int byDate = _latestFirst(a.at, b.at);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }

  static int expensesLatestFirst(ReProjectExpense a, ReProjectExpense b) {
    final int byDate = b.date.compareTo(a.date);
    if (byDate != 0) return byDate;
    final int byCreated = _latestFirst(a.createdAt, b.createdAt);
    return byCreated != 0 ? byCreated : b.id.compareTo(a.id);
  }

  /// The customer is the project's own (RE6 3.3): its owner, one of its
  /// agency's people, or the agency's owner.
  static bool isOwnProject(ReProject p, {required String uid, String userAgencyId = '', String agencyAuthorId = ''}) =>
      uid.isNotEmpty && (p.ownerId == uid || (p.agencyId.isNotEmpty && (userAgencyId == p.agencyId || agencyAuthorId == uid)));

  /// [uid] has a waiting or confirmed reservation on [unitId].
  static bool alreadyAsked(Iterable<ReReservation> mine, {required String uid, required String unitId}) =>
      mine.any((r) => r.clientId == uid && r.unitId == unitId && (r.status == ReReservationStatus.requested || r.status == ReReservationStatus.confirmed));

  /// What stops the reservation request; null: it can go (RE6 3.3).
  /// [mine]: the client's reservations as the server has them.
  static ReReservationProblem? reservationProblem({
    required ReProject project,
    RePresaleUnit? unit,
    required String uid,
    String userAgencyId = '',
    String agencyAuthorId = '',
    required Iterable<ReReservation> mine,
    required String message,
  }) {
    if (uid.isEmpty) return ReReservationProblem.signIn;
    if (project.status != ReProjectStatus.active || !isPublic(project)) return ReReservationProblem.projectClosed;
    if (isOwnProject(project, uid: uid, userAgencyId: userAgencyId, agencyAuthorId: agencyAuthorId)) return ReReservationProblem.ownProject;
    if (unit == null) return ReReservationProblem.unitRequired;
    if (!unit.available || unit.projectId != project.id) return ReReservationProblem.unitTaken;
    if (alreadyAsked(mine, uid: uid, unitId: unit.id)) return ReReservationProblem.alreadyAsked;
    if (message.trim().length > messageMax) return ReReservationProblem.messageTooLong;
    return null;
  }

  /// `rsv_<milliseconds>_<10 lowercase letters / digits>`.
  static String newReservationId(DateTime now, [Random? random]) => ReRules.newId('rsv', now, random);

  /// The reservation request (RE6 2.5, 3.3): copied from the unit and the
  /// project, `requested`, no deposit, no answer, `source: "app"`, server
  /// times. The unit is not changed.
  static Map<String, dynamic> newReservation({
    required String id,
    required RePresaleUnit unit,
    required ReProject project,
    required String uid,
    required String clientName,
    required String message,
  }) =>
      {
        'id': id,
        'unitId': unit.id,
        'unitTitle': unit.title,
        'projectId': project.id,
        'projectTitle': project.title,
        'agencyId': project.agencyId,
        'ownerId': project.ownerId,
        'sectionId': project.sectionId,
        'regionId': project.regionId,
        'price': unit.price,
        'currency': unit.currency.isNotEmpty ? unit.currency : project.currency,
        'clientId': uid,
        'clientName': clientName.trim(),
        'message': message.trim(),
        'status': ReReservationStatus.requested,
        'deposit': null,
        'answer': '',
        'source': 'app',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// The client may cancel while it is still asked (RE6 3.4).
  static bool canCancel(ReReservation r, String uid) => uid.isNotEmpty && r.clientId == uid && r.status == ReReservationStatus.requested;

  /// Cancelling (RE6 3.4).
  static Map<String, dynamic> cancelWrite() => {
        'status': ReReservationStatus.cancelled,
        'cancelledBy': 'client',
        'answer': '',
        'cancelledAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// The latest first.
  static int reservationsLatestFirst(ReReservation a, ReReservation b) {
    final int byDate = _latestFirst(a.createdAt, b.createdAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }
}

// -----------------------------------------------------------------------------
// RE9: the owner's monthly statement
// -----------------------------------------------------------------------------

/// The parts of one paid rent (RE9 2.2), rounded to the currency.
class ReStatementLine {
  final ReLeaseRent rent;
  final bool throughSpideli;
  final num amount;
  final num commission;
  final num fee;
  final num repairs;
  final num net;

  const ReStatementLine({required this.rent, required this.throughSpideli, required this.amount, required this.commission, required this.fee, required this.repairs, required this.net});
}

/// The sums of some lines in one currency.
class ReStatementTotals {
  final num amount;
  final num commission;
  final num fee;
  final num repairs;
  final num net;

  const ReStatementTotals({this.amount = 0, this.commission = 0, this.fee = 0, this.repairs = 0, this.net = 0});

  ReStatementTotals plus(ReStatementLine l, String currency) => ReStatementTotals(
        amount: ReStatementRules.round(amount + l.amount, currency),
        commission: ReStatementRules.round(commission + l.commission, currency),
        fee: ReStatementRules.round(fee + l.fee, currency),
        repairs: ReStatementRules.round(repairs + l.repairs, currency),
        net: ReStatementRules.round(net + l.net, currency),
      );
}

/// One property's paid rents of the month and their totals (per currency).
class ReStatementProperty {
  final String propertyId;
  final String title;
  final List<ReStatementLine> lines;
  final Map<String, ReStatementTotals> totals;

  const ReStatementProperty({required this.propertyId, required this.title, required this.lines, required this.totals});
}

/// The owner's statement of one month (RE9 2).
class ReStatement {
  /// "2026-12".
  final String month;
  final List<ReStatementProperty> properties;

  /// Every property, per currency.
  final Map<String, ReStatementTotals> grandTotals;

  /// The rents still unpaid (period up to the month), oldest first.
  final List<ReLeaseRent> unpaid;

  /// The repairs the owner paid that month.
  final List<ReRepair> ownerRepairs;

  const ReStatement({required this.month, this.properties = const [], this.grandTotals = const {}, this.unpaid = const [], this.ownerRepairs = const []});

  bool get isEmpty => properties.isEmpty && unpaid.isEmpty && ownerRepairs.isEmpty;
}

abstract final class ReStatementRules {
  /// The months offered (RE9 3): the current one (in UTC) and the 23 before,
  /// newest first ("2026-12", "2026-11", ...).
  static List<String> months(DateTime now) {
    final DateTime u = now.toUtc();
    return [for (int i = 0; i < 24; i++) monthKey(DateTime.utc(u.year, u.month - i))];
  }

  /// "2026-12".
  static String monthKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

  /// [month]'s first instant and the next month's, in UTC (RE9 2.1, D31).
  static (DateTime, DateTime)? range(String month) {
    final RegExpMatch? m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(month.trim());
    if (m == null) return null;
    final int y = int.parse(m[1]!), mo = int.parse(m[2]!);
    if (mo < 1 || mo > 12) return null;
    return (DateTime.utc(y, mo), DateTime.utc(y, mo + 1));
  }

  /// Whole numbers for XAF, XOF, GNF and RWF, 2 decimals otherwise.
  static num round(num v, String currency) => ReMoney.isWhole(currency) ? v.round() : (v * 100).round() / 100;

  /// The parts of the paid rent [r] (RE9 2.2). [feePercent]: the fee of the
  /// lease's mandate, for a rent paid outside on an agency's management.
  static ReStatementLine line(ReLeaseRent r, {num? feePercent}) {
    final String c = r.currency;
    final num amount = round(r.amount, c);
    final num repairs = round(r.repairsTotal, c);
    if (r.paidVia == ReRentVia.spideli) {
      final ReRentSplit s = r.split ?? const ReRentSplit();
      return ReStatementLine(rent: r, throughSpideli: true, amount: amount, commission: round(s.commission, c), fee: round(s.agencyShare, c), repairs: repairs, net: round(s.ownerShare, c));
    }
    final num commission = round(r.commissionOwed ?? 0, c);
    final num fee = r.agencyId.isEmpty ? 0 : round(amount * (feePercent ?? 0) / 100, c);
    return ReStatementLine(rent: r, throughSpideli: false, amount: amount, commission: commission, fee: fee, repairs: repairs, net: round(max<num>(0, amount - commission - fee - repairs), c));
  }

  /// The statement of [month] for the owner [uid] (RE9 2), rebuilt from the
  /// records each time: [rents], [repairs] the owner's; [leases] and
  /// [mandates] by id, for the fee of a rent paid outside.
  static ReStatement build({
    required String month,
    required String uid,
    required Iterable<ReLeaseRent> rents,
    required Map<String, ReLease> leases,
    required Map<String, ReMandate> mandates,
    required Iterable<ReRepair> repairs,
  }) {
    final (DateTime, DateTime)? r = range(month);
    if (r == null || uid.isEmpty) return ReStatement(month: month);
    final (DateTime start, DateTime end) = r;
    final List<ReLeaseRent> mine = rents.where((x) => x.ownerId == uid).toList();
    final Map<String, List<ReStatementLine>> byProperty = {};
    final Map<String, String> titles = {};
    for (final ReLeaseRent rent in mine) {
      final DateTime? at = rent.paidAt?.toUtc();
      if (rent.status != ReRentStatus.paid || at == null || at.isBefore(start) || !at.isBefore(end)) continue;
      final num? fee = mandates[leases[rent.leaseId]?.mandateId ?? '']?.feePercent;
      byProperty.putIfAbsent(rent.propertyId, () => []).add(line(rent, feePercent: fee));
      titles.putIfAbsent(rent.propertyId, () => rent.propertyTitle);
    }
    final List<ReStatementProperty> properties = [];
    final Map<String, ReStatementTotals> grand = {};
    for (final MapEntry<String, List<ReStatementLine>> e in byProperty.entries) {
      final List<ReStatementLine> lines = e.value..sort((a, b) => a.rent.period.compareTo(b.rent.period) != 0 ? a.rent.period.compareTo(b.rent.period) : a.rent.id.compareTo(b.rent.id));
      final Map<String, ReStatementTotals> totals = {};
      for (final ReStatementLine l in lines) {
        final String c = l.rent.currency;
        totals[c] = (totals[c] ?? const ReStatementTotals()).plus(l, c);
        grand[c] = (grand[c] ?? const ReStatementTotals()).plus(l, c);
      }
      properties.add(ReStatementProperty(propertyId: e.key, title: titles[e.key] ?? '', lines: lines, totals: totals));
    }
    properties.sort((a, b) {
      final int byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      if (byTitle != 0) return byTitle;
      return a.propertyId.compareTo(b.propertyId);
    });
    final List<ReLeaseRent> unpaid = mine.where((x) => ReRentStatus.unpaid.contains(x.status) && x.period.isNotEmpty && x.period.compareTo(month) <= 0).toList()
      ..sort((a, b) {
        final int byPeriod = a.period.compareTo(b.period);
        if (byPeriod != 0) return byPeriod;
        final int byTitle = a.propertyTitle.toLowerCase().compareTo(b.propertyTitle.toLowerCase());
        return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
      });
    final List<ReRepair> ownerRepairs = repairs.where((x) => x.ownerId == uid && x.paidBy == 'owner' && x.doneOn.startsWith('$month-')).toList()
      ..sort((a, b) => a.doneOn.compareTo(b.doneOn) != 0 ? a.doneOn.compareTo(b.doneOn) : a.id.compareTo(b.id));
    return ReStatement(month: month, properties: properties, grandTotals: grand, unpaid: unpaid, ownerRepairs: ownerRepairs);
  }
}
