import 'real_estate_model.dart';

// Spideli Real Estate, phase 2 (10 Dec 2026): the records the Store panel,
// the website and the admin write, and the apps read (and a few they write):
// RE4 the mandates an owner gives an agency, RE5 the leases and each month's
// rent, RE5b the tenants' reports and the repairs, RE6 the construction
// projects, their units offered before completion and the clients'
// reservations. Read tolerantly, as real_estate_model.dart: a missing field
// takes its default, a number may arrive as text, a date as a Timestamp, a
// DateTime, milliseconds or ISO text. Amounts are in the main unit of the
// region's currency.
//
// This file is the same in the Customer and the Driver app (copy it; md5
// checked), with lib/utils/real_estate_records_rules.dart. Unit tested in
// test/real_estate_records_test.dart.

/// A date written "YYYY-MM-DD" (a repair's `doneOn`, a stage's `plannedEnd`),
/// as a local day; null when it is not one.
DateTime? reDayOf(String text) {
  final RegExpMatch? d = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(text.trim());
  if (d == null) return null;
  final int y = int.parse(d[1]!), m = int.parse(d[2]!), day = int.parse(d[3]!);
  if (m < 1 || m > 12 || day < 1 || day > 31) return null;
  final DateTime out = DateTime(y, m, day);
  return out.month == m && out.day == day ? out : null;
}

// -----------------------------------------------------------------------------
// RE4: re_mandates
// -----------------------------------------------------------------------------

/// A mandate's `status` (RE4 2.1).
abstract final class ReMandateStatus {
  /// Waiting for the agency.
  static const String requested = 'requested';

  /// Managed by the agency.
  static const String active = 'active';

  /// The agency said no.
  static const String refused = 'refused';

  /// The owner withdrew it before an answer.
  static const String cancelled = 'cancelled';

  /// Notice given: the agency manages it until `endsAt`.
  static const String ending = 'ending';

  /// Back with the owner.
  static const String ended = 'ended';

  /// One open mandate per property at most.
  static const Set<String> open = {requested, active, ending};
}

/// A line of a mandate's `history` (RE4 2.1).
class ReMandateEvent {
  final DateTime? at;

  /// `owner`, `agency`, `system`, `admin:<email>`.
  final String by;

  /// `requested`, `cancelled`, `accepted`, `refused`, `notice`, `ended`,
  /// `fee_corrected`.
  final String action;
  final String note;

  const ReMandateEvent({this.at, this.by = '', this.action = '', this.note = ''});

  static ReMandateEvent? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = reMapOf(value);
    return ReMandateEvent(at: reDate(m['at']), by: reText(m['by']), action: reText(m['action']), note: reText(m['note']));
  }
}

/// `re_mandates/{rem_...}` (RE4 2.1): an owner hands a property to an agency.
class ReMandate {
  final String id;
  final String propertyId;
  final String propertyTitle;
  final String ownerId;
  final String agencyId;
  final String agencyName;
  final String sectionId;
  final String regionId;

  /// The agency's fee when the owner asked (the admin may correct it).
  final num? feePercent;
  final String status;
  final DateTime? requestedAt;
  final DateTime? answeredAt;
  final DateTime? startedAt;
  final String refuseReason;

  /// `owner` | `agency`.
  final String noticeBy;
  final DateTime? noticeAt;
  final DateTime? endsAt;
  final String endReason;
  final DateTime? endedAt;
  final String endedBy;

  /// As stored (raw maps), for a write that appends one line.
  final List<Map<String, dynamic>> historyRaw;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ReMandate({
    required this.id,
    this.propertyId = '',
    this.propertyTitle = '',
    this.ownerId = '',
    this.agencyId = '',
    this.agencyName = '',
    this.sectionId = '',
    this.regionId = '',
    this.feePercent,
    this.status = ReMandateStatus.requested,
    this.requestedAt,
    this.answeredAt,
    this.startedAt,
    this.refuseReason = '',
    this.noticeBy = '',
    this.noticeAt,
    this.endsAt,
    this.endReason = '',
    this.endedAt,
    this.endedBy = '',
    this.historyRaw = const [],
    this.createdAt,
    this.updatedAt,
  });

  factory ReMandate.fromJson(Map<String, dynamic> json, {String? id}) {
    final Object? h = json['history'];
    return ReMandate(
      id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
      propertyId: reText(json['propertyId']),
      propertyTitle: reText(json['propertyTitle']),
      ownerId: reText(json['ownerId']),
      agencyId: reText(json['agencyId']),
      agencyName: reText(json['agencyName']),
      sectionId: reText(json['sectionId']),
      regionId: reText(json['regionId']),
      feePercent: reNumOrNull(json['feePercent']),
      status: reText(json['status']).toLowerCase(),
      requestedAt: reDate(json['requestedAt']),
      answeredAt: reDate(json['answeredAt']),
      startedAt: reDate(json['startedAt']),
      refuseReason: reText(json['refuseReason']),
      noticeBy: reText(json['noticeBy']).toLowerCase(),
      noticeAt: reDate(json['noticeAt']),
      endsAt: reDate(json['endsAt']),
      endReason: reText(json['endReason']),
      endedAt: reDate(json['endedAt']),
      endedBy: reText(json['endedBy']),
      historyRaw: h is List ? [for (final Object? e in h) if (e is Map) Map<String, dynamic>.from(e)] : const [],
      createdAt: reDate(json['createdAt']),
      updatedAt: reDate(json['updatedAt']),
    );
  }

  bool get isOpen => ReMandateStatus.open.contains(status);

  /// The history, oldest first as stored.
  List<ReMandateEvent> get history => historyRaw.map(ReMandateEvent.parse).whereType<ReMandateEvent>().toList();
}

// -----------------------------------------------------------------------------
// RE5: re_leases and re_rents
// -----------------------------------------------------------------------------

/// A lease's `status` (RE5 2.1).
abstract final class ReLeaseStatus {
  /// Waiting for the tenant.
  static const String pending = 'pending';
  static const String active = 'active';

  /// By the tenant.
  static const String refused = 'refused';

  /// By the agency / owner / admin before an answer.
  static const String cancelled = 'cancelled';
  static const String ended = 'ended';
}

/// `re_leases/{rel_...}` (RE5 2.1), written by the Store panel; the tenant's
/// answer by the website's server.
class ReLease {
  final String id;
  final String propertyId;
  final String propertyTitle;

  /// "" for an agency's own property.
  final String ownerId;

  /// "" when the owner manages.
  final String agencyId;

  /// The RE4 mandate when the agency manages an owner's property.
  final String mandateId;

  /// `agency` | `owner`.
  final String managedBy;
  final String tenantId;
  final String tenantName;
  final String sectionId;
  final String regionId;
  final String currency;

  /// Monthly: the tenant pays [rent] + [charges].
  final num rent;
  final num charges;

  /// Recorded only (D22): paid directly to the agency or the landlord.
  final num deposit;

  /// 1-28.
  final int dueDay;
  final DateTime? startDate;

  /// null: no end date.
  final DateTime? endDate;

  /// The signed lease (`document.url`), '' when none.
  final String documentUrl;
  final String status;
  final DateTime? acceptedAt;
  final DateTime? refusedAt;
  final DateTime? endedAt;
  final String endedBy;
  final String endReason;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ReLease({
    required this.id,
    this.propertyId = '',
    this.propertyTitle = '',
    this.ownerId = '',
    this.agencyId = '',
    this.mandateId = '',
    this.managedBy = '',
    this.tenantId = '',
    this.tenantName = '',
    this.sectionId = '',
    this.regionId = '',
    this.currency = '',
    this.rent = 0,
    this.charges = 0,
    this.deposit = 0,
    this.dueDay = 1,
    this.startDate,
    this.endDate,
    this.documentUrl = '',
    this.status = ReLeaseStatus.pending,
    this.acceptedAt,
    this.refusedAt,
    this.endedAt,
    this.endedBy = '',
    this.endReason = '',
    this.createdAt,
    this.updatedAt,
  });

  factory ReLease.fromJson(Map<String, dynamic> json, {String? id}) {
    final int day = reIntOrNull(json['dueDay']) ?? 1;
    return ReLease(
      id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
      propertyId: reText(json['propertyId']),
      propertyTitle: reText(json['propertyTitle']),
      ownerId: reText(json['ownerId']),
      agencyId: reText(json['agencyId']),
      mandateId: reText(json['mandateId']),
      managedBy: reText(json['managedBy']).toLowerCase(),
      tenantId: reText(json['tenantId']),
      tenantName: reText(json['tenantName']),
      sectionId: reText(json['sectionId']),
      regionId: reText(json['regionId']),
      currency: reText(json['currency']).toUpperCase(),
      rent: reNumOrNull(json['rent']) ?? 0,
      charges: reNumOrNull(json['charges']) ?? 0,
      deposit: reNumOrNull(json['deposit']) ?? 0,
      dueDay: day < 1 ? 1 : (day > 28 ? 28 : day),
      startDate: reDate(json['startDate']),
      endDate: reDate(json['endDate']),
      documentUrl: reText(reMapOf(json['document'])['url']),
      status: reText(json['status']).toLowerCase(),
      acceptedAt: reDate(json['acceptedAt']),
      refusedAt: reDate(json['refusedAt']),
      endedAt: reDate(json['endedAt']),
      endedBy: reText(json['endedBy']),
      endReason: reText(json['endReason']),
      createdAt: reDate(json['createdAt']),
      updatedAt: reDate(json['updatedAt']),
    );
  }

  /// What the tenant pays each month.
  num get monthly => rent + charges;
}

/// A rent's `status` (RE5 2.2).
abstract final class ReRentStatus {
  static const String due = 'due';
  static const String late = 'late';

  /// The tenant says it was paid outside Spideli: the agency or the owner
  /// confirms it.
  static const String declared = 'declared';
  static const String paid = 'paid';

  /// To pay (Pay is offered).
  static const Set<String> toPay = {due, late};

  /// Not paid yet (RE9 2.3).
  static const Set<String> unpaid = {due, late, declared};
}

/// How a rent was paid (`paidVia`).
abstract final class ReRentVia {
  static const String spideli = 'spideli';
  static const String outside = 'outside';
}

/// A rent paid through Spideli is split at once (RE5 2.2, D21; RE5b 2.3).
class ReRentSplit {
  final num commission;
  final num agencyShare;

  /// After the repairs taken from it.
  final num ownerShare;
  final num? feePercent;

  /// The repairs taken from this rent.
  final num repairs;

  const ReRentSplit({this.commission = 0, this.agencyShare = 0, this.ownerShare = 0, this.feePercent, this.repairs = 0});

  static ReRentSplit? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = reMapOf(value);
    return ReRentSplit(
      commission: reNumOrNull(m['commission']) ?? 0,
      agencyShare: reNumOrNull(m['agencyShare']) ?? 0,
      ownerShare: reNumOrNull(m['ownerShare']) ?? 0,
      feePercent: reNumOrNull(m['feePercent']),
      repairs: reNumOrNull(m['repairs']) ?? 0,
    );
  }
}

/// A repair taken from a rent (`repairs[]`, RE5b 2.3). Never shown to the
/// tenant.
class ReRentRepair {
  final String repairId;
  final String title;
  final num amount;

  /// `spideli` | `outside`.
  final String via;

  const ReRentRepair({this.repairId = '', this.title = '', this.amount = 0, this.via = ''});

  static ReRentRepair? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = reMapOf(value);
    return ReRentRepair(repairId: reText(m['repairId']), title: reText(m['title']), amount: reNumOrNull(m['amount']) ?? 0, via: reText(m['via']).toLowerCase());
  }
}

/// `re_rents/{leaseId}_{yyyy-mm}` (RE5 2.2): one month's rent, created by
/// the admin's daily job.
class ReLeaseRent {
  final String id;
  final String leaseId;

  /// "2027-01".
  final String period;
  final String propertyId;
  final String propertyTitle;
  final String ownerId;
  final String agencyId;
  final String tenantId;
  final String sectionId;
  final String regionId;

  /// Rent + charges.
  final num amount;
  final String currency;

  /// Midnight of the due day in the admin panel's time zone: show the day
  /// from [period] and the lease's `dueDay` instead.
  final DateTime? dueDate;
  final String status;

  /// `spideli` | `outside` when paid.
  final String paidVia;
  final DateTime? paidAt;
  final String paymentMethod;
  final String paymentReference;
  final ReRentSplit? split;

  /// The tenant's declaration.
  final String paidOn;
  final String declarationNote;
  final String proofUrl;
  final DateTime? declaredAt;
  final String declaredBy;

  /// Why the agency or the owner rejected a declaration (shown while unpaid).
  final String rejectReason;
  final String confirmedBy;
  final String recordedBy;

  /// A rent paid outside: Spideli's commission owed by the manager (D25).
  /// Never shown to the tenant.
  final num? commissionOwed;

  /// The repairs taken from it (RE5b 2.3). Never shown to the tenant.
  final List<ReRentRepair> repairs;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ReLeaseRent({
    required this.id,
    this.leaseId = '',
    this.period = '',
    this.propertyId = '',
    this.propertyTitle = '',
    this.ownerId = '',
    this.agencyId = '',
    this.tenantId = '',
    this.sectionId = '',
    this.regionId = '',
    this.amount = 0,
    this.currency = '',
    this.dueDate,
    this.status = ReRentStatus.due,
    this.paidVia = '',
    this.paidAt,
    this.paymentMethod = '',
    this.paymentReference = '',
    this.split,
    this.paidOn = '',
    this.declarationNote = '',
    this.proofUrl = '',
    this.declaredAt,
    this.declaredBy = '',
    this.rejectReason = '',
    this.confirmedBy = '',
    this.recordedBy = '',
    this.commissionOwed,
    this.repairs = const [],
    this.createdAt,
    this.updatedAt,
  });

  factory ReLeaseRent.fromJson(Map<String, dynamic> json, {String? id}) {
    final Object? r = json['repairs'];
    return ReLeaseRent(
      id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
      leaseId: reText(json['leaseId']),
      period: reText(json['period']),
      propertyId: reText(json['propertyId']),
      propertyTitle: reText(json['propertyTitle']),
      ownerId: reText(json['ownerId']),
      agencyId: reText(json['agencyId']),
      tenantId: reText(json['tenantId']),
      sectionId: reText(json['sectionId']),
      regionId: reText(json['regionId']),
      amount: reNumOrNull(json['amount']) ?? 0,
      currency: reText(json['currency']).toUpperCase(),
      dueDate: reDate(json['dueDate']),
      status: reText(json['status']).toLowerCase(),
      paidVia: reText(json['paidVia']).toLowerCase(),
      paidAt: reDate(json['paidAt']),
      paymentMethod: reText(json['paymentMethod']),
      paymentReference: reText(json['paymentReference']),
      split: ReRentSplit.parse(json['split']),
      paidOn: reText(json['paidOn']),
      declarationNote: reText(json['declarationNote']),
      proofUrl: reText(reMapOf(json['proof'])['url']),
      declaredAt: reDate(json['declaredAt']),
      declaredBy: reText(json['declaredBy']),
      rejectReason: reText(json['rejectReason']),
      confirmedBy: reText(json['confirmedBy']),
      recordedBy: reText(json['recordedBy']),
      commissionOwed: reNumOrNull(json['commissionOwed']),
      repairs: r is List ? r.map(ReRentRepair.parse).whereType<ReRentRepair>().toList() : const [],
      createdAt: reDate(json['createdAt']),
      updatedAt: reDate(json['updatedAt']),
    );
  }

  bool get toPay => ReRentStatus.toPay.contains(status);
  bool get isPaid => status == ReRentStatus.paid;

  /// The repairs taken from it, in all.
  num get repairsTotal => repairs.fold<num>(0, (total, r) => total + r.amount);
}

// -----------------------------------------------------------------------------
// RE5b: re_tickets and re_repairs
// -----------------------------------------------------------------------------

/// A report's `kind` (RE5b 2.1).
abstract final class ReTicketKind {
  static const String repair = 'repair';
  static const String complaint = 'complaint';
  static const List<String> all = [repair, complaint];
}

/// A report's `status` (RE5b 2.1).
abstract final class ReTicketStatus {
  static const String open = 'open';
  static const String inProgress = 'in_progress';
  static const String solved = 'solved';
  static const String closed = 'closed';
}

/// A message of a report's thread (`messages[]`, RE5b 2.1).
class ReTicketMessage {
  final DateTime? at;

  /// `tenant` | `agency` | `owner` | `admin`.
  final String by;
  final String name;
  final String text;
  final List<String> photos;

  const ReTicketMessage({this.at, this.by = '', this.name = '', this.text = '', this.photos = const []});

  static ReTicketMessage? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = reMapOf(value);
    return ReTicketMessage(at: reDate(m['at']), by: reText(m['by']).toLowerCase(), name: reText(m['name']), text: reText(m['text']), photos: reTextList(m['photos']));
  }

  bool get byTenant => by == 'tenant';
}

/// `re_tickets/{rtk_...}` (RE5b 2.1): a tenant's report on their lease.
class ReTicket {
  final String id;
  final String kind;
  final String title;
  final String description;
  final List<String> photos;

  /// `normal` | `urgent`.
  final String urgency;
  final String status;

  /// As stored (raw maps, oldest first), for a write that appends one.
  final List<Map<String, dynamic>> messagesRaw;
  final String leaseId;
  final String propertyId;
  final String propertyTitle;
  final String tenantId;
  final String tenantName;
  final String ownerId;
  final String agencyId;
  final String sectionId;
  final String regionId;
  final String repairId;
  final DateTime? closedAt;
  final String closedBy;
  final String source;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ReTicket({
    required this.id,
    this.kind = ReTicketKind.repair,
    this.title = '',
    this.description = '',
    this.photos = const [],
    this.urgency = 'normal',
    this.status = ReTicketStatus.open,
    this.messagesRaw = const [],
    this.leaseId = '',
    this.propertyId = '',
    this.propertyTitle = '',
    this.tenantId = '',
    this.tenantName = '',
    this.ownerId = '',
    this.agencyId = '',
    this.sectionId = '',
    this.regionId = '',
    this.repairId = '',
    this.closedAt,
    this.closedBy = '',
    this.source = '',
    this.createdAt,
    this.updatedAt,
  });

  factory ReTicket.fromJson(Map<String, dynamic> json, {String? id}) {
    final Object? m = json['messages'];
    return ReTicket(
      id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
      kind: reText(json['kind']).toLowerCase(),
      title: reText(json['title']),
      description: reText(json['description']),
      photos: reTextList(json['photos']),
      urgency: reText(json['urgency']).toLowerCase(),
      status: reText(json['status']).toLowerCase(),
      messagesRaw: m is List ? [for (final Object? e in m) if (e is Map) Map<String, dynamic>.from(e)] : const [],
      leaseId: reText(json['leaseId']),
      propertyId: reText(json['propertyId']),
      propertyTitle: reText(json['propertyTitle']),
      tenantId: reText(json['tenantId']),
      tenantName: reText(json['tenantName']),
      ownerId: reText(json['ownerId']),
      agencyId: reText(json['agencyId']),
      sectionId: reText(json['sectionId']),
      regionId: reText(json['regionId']),
      repairId: reText(json['repairId']),
      closedAt: reDate(json['closedAt']),
      closedBy: reText(json['closedBy']),
      source: reText(json['source']),
      createdAt: reDate(json['createdAt']),
      updatedAt: reDate(json['updatedAt']),
    );
  }

  bool get urgent => urgency == 'urgent';
  bool get isClosed => status == ReTicketStatus.closed;

  /// The messages, oldest first.
  List<ReTicketMessage> get messages => messagesRaw.map(ReTicketMessage.parse).whereType<ReTicketMessage>().toList();
}

/// A repair's `status` (RE5b 2.2).
abstract final class ReRepairStatus {
  /// The agency paid it on an owner's property: the owner approves it.
  static const String waitingOwner = 'waiting_owner';
  static const String approved = 'approved';
  static const String refused = 'refused';

  /// Fully repaid to the agency.
  static const String settled = 'settled';

  /// Only recorded (D28).
  static const String recorded = 'recorded';
}

/// What was taken from a rent for a repair (`deductions[]`).
class ReRepairDeduction {
  final String rentId;
  final String period;
  final num amount;

  /// `spideli` | `outside`.
  final String via;
  final DateTime? at;

  const ReRepairDeduction({this.rentId = '', this.period = '', this.amount = 0, this.via = '', this.at});

  static ReRepairDeduction? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = reMapOf(value);
    return ReRepairDeduction(rentId: reText(m['rentId']), period: reText(m['period']), amount: reNumOrNull(m['amount']) ?? 0, via: reText(m['via']).toLowerCase(), at: reDate(m['at']));
  }
}

/// `re_repairs/{rrp_...}` (RE5b 2.2), written by the Store panel; the owner
/// approves or refuses it. The tenant never sees it.
class ReRepair {
  final String id;
  final String title;
  final String description;
  final num cost;
  final String currency;

  /// "2026-12-20".
  final String doneOn;
  final String invoiceUrl;

  /// `agency` | `owner` | `tenant`.
  final String paidBy;
  final String status;

  /// Approved: what is still to take from the rents.
  final num? remaining;
  final List<ReRepairDeduction> deductions;
  final DateTime? ownerAnswerAt;
  final String ownerAnswerNote;
  final String propertyId;
  final String propertyTitle;
  final String leaseId;
  final String ticketId;
  final String ownerId;
  final String agencyId;
  final String sectionId;
  final String regionId;
  final DateTime? approvedAt;
  final DateTime? settledAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ReRepair({
    required this.id,
    this.title = '',
    this.description = '',
    this.cost = 0,
    this.currency = '',
    this.doneOn = '',
    this.invoiceUrl = '',
    this.paidBy = '',
    this.status = ReRepairStatus.recorded,
    this.remaining,
    this.deductions = const [],
    this.ownerAnswerAt,
    this.ownerAnswerNote = '',
    this.propertyId = '',
    this.propertyTitle = '',
    this.leaseId = '',
    this.ticketId = '',
    this.ownerId = '',
    this.agencyId = '',
    this.sectionId = '',
    this.regionId = '',
    this.approvedAt,
    this.settledAt,
    this.createdAt,
    this.updatedAt,
  });

  factory ReRepair.fromJson(Map<String, dynamic> json, {String? id}) {
    final Object? d = json['deductions'];
    final Map<String, dynamic> answer = reMapOf(json['ownerAnswer']);
    return ReRepair(
      id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
      title: reText(json['title']),
      description: reText(json['description']),
      cost: reNumOrNull(json['cost']) ?? 0,
      currency: reText(json['currency']).toUpperCase(),
      doneOn: reText(json['doneOn']),
      invoiceUrl: reText(reMapOf(json['invoice'])['url']),
      paidBy: reText(json['paidBy']).toLowerCase(),
      status: reText(json['status']).toLowerCase(),
      remaining: reNumOrNull(json['remaining']),
      deductions: d is List ? d.map(ReRepairDeduction.parse).whereType<ReRepairDeduction>().toList() : const [],
      ownerAnswerAt: reDate(answer['at']),
      ownerAnswerNote: reText(answer['note']),
      propertyId: reText(json['propertyId']),
      propertyTitle: reText(json['propertyTitle']),
      leaseId: reText(json['leaseId']),
      ticketId: reText(json['ticketId']),
      ownerId: reText(json['ownerId']),
      agencyId: reText(json['agencyId']),
      sectionId: reText(json['sectionId']),
      regionId: reText(json['regionId']),
      approvedAt: reDate(json['approvedAt']),
      settledAt: reDate(json['settledAt']),
      createdAt: reDate(json['createdAt']),
      updatedAt: reDate(json['updatedAt']),
    );
  }

  bool get waitingForOwner => status == ReRepairStatus.waitingOwner;
}

// -----------------------------------------------------------------------------
// RE6: re_projects, re_project_updates, re_project_expenses,
// re_presale_units, re_reservations
// -----------------------------------------------------------------------------

/// A project's `status` (RE6 2.1).
abstract final class ReProjectStatus {
  /// Under construction.
  static const String active = 'active';
  static const String completed = 'completed';
  static const String cancelled = 'cancelled';
}

/// The owner's answer to an agency's project for them (`ownerStatus`, D36).
abstract final class ReOwnerStatus {
  static const String pending = 'pending';
  static const String accepted = 'accepted';
  static const String refused = 'refused';
}

/// A stage of a project (`stages[]`). [note] is private.
class ReProjectStage {
  final String id;
  final String title;

  /// "Y-m-d" or "".
  final String plannedEnd;
  final String doneOn;

  /// 0-100.
  final int progress;
  final String note;

  const ReProjectStage({this.id = '', this.title = '', this.plannedEnd = '', this.doneOn = '', this.progress = 0, this.note = ''});

  static ReProjectStage? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = reMapOf(value);
    final int p = reIntOrNull(m['progress']) ?? 0;
    return ReProjectStage(id: reText(m['id']), title: reText(m['title']), plannedEnd: reText(m['plannedEnd']), doneOn: reText(m['doneOn']), progress: p.clamp(0, 100), note: reText(m['note']));
  }
}

/// `re_projects/{rpj_...}` (RE6 2.1).
class ReProject {
  final String id;
  final String title;
  final String city;
  final String address;
  final String description;
  final List<String> photos;

  /// "" = the owner manages it.
  final String agencyId;

  /// "" = an agency's own project.
  final String ownerId;
  final String ownerStatus;
  final DateTime? ownerAnsweredAt;
  final List<ReProjectStage> stages;

  /// 0-100.
  final int progress;

  /// "Y-m-d" or "".
  final String expectedEnd;

  /// Private.
  final num? budget;
  final String currency;
  final String sectionId;
  final String regionId;
  final String status;
  final String cancelReason;

  /// Hidden by the admin (not public while set).
  final bool hidden;
  final String createdBy;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const ReProject({
    required this.id,
    this.title = '',
    this.city = '',
    this.address = '',
    this.description = '',
    this.photos = const [],
    this.agencyId = '',
    this.ownerId = '',
    this.ownerStatus = ReOwnerStatus.accepted,
    this.ownerAnsweredAt,
    this.stages = const [],
    this.progress = 0,
    this.expectedEnd = '',
    this.budget,
    this.currency = '',
    this.sectionId = '',
    this.regionId = '',
    this.status = ReProjectStatus.active,
    this.cancelReason = '',
    this.hidden = false,
    this.createdBy = '',
    this.createdAt,
    this.updatedAt,
  });

  factory ReProject.fromJson(Map<String, dynamic> json, {String? id}) {
    final Object? s = json['stages'];
    final Object? h = json['hidden'];
    final int p = reIntOrNull(json['progress']) ?? 0;
    return ReProject(
      id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
      title: reText(json['title']),
      city: reText(json['city']),
      address: reText(json['address']),
      description: reText(json['description']),
      photos: reTextList(json['photos']),
      agencyId: reText(json['agencyId']),
      ownerId: reText(json['ownerId']),
      ownerStatus: reText(json['ownerStatus']).toLowerCase(),
      ownerAnsweredAt: reDate(json['ownerAnsweredAt']),
      stages: s is List ? s.map(ReProjectStage.parse).whereType<ReProjectStage>().toList() : const [],
      progress: p.clamp(0, 100),
      expectedEnd: reText(json['expectedEnd']),
      budget: reNumOrNull(json['budget']),
      currency: reText(json['currency']).toUpperCase(),
      sectionId: reText(json['sectionId']),
      regionId: reText(json['regionId']),
      status: reText(json['status']).toLowerCase(),
      cancelReason: reText(json['cancelReason']),
      hidden: h is Map ? h.isNotEmpty : reFlag(h),
      createdBy: reText(json['createdBy']),
      createdAt: reDate(json['createdAt']),
      updatedAt: reDate(json['updatedAt']),
    );
  }

  String get cover => photos.isEmpty ? '' : photos.first;

  /// An agency's project for an owner (D36: the owner accepts it).
  bool get forOwnerByAgency => agencyId.isNotEmpty && ownerId.isNotEmpty;
}

/// `re_project_updates/{rpu_...}` (RE6 2.2): the private timeline.
class ReProjectUpdate {
  final String id;
  final String projectId;

  /// "" = the whole project.
  final String stageId;
  final int? progress;
  final String text;
  final List<String> photos;
  final String by;
  final DateTime? at;

  const ReProjectUpdate({required this.id, this.projectId = '', this.stageId = '', this.progress, this.text = '', this.photos = const [], this.by = '', this.at});

  factory ReProjectUpdate.fromJson(Map<String, dynamic> json, {String? id}) => ReProjectUpdate(
        id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
        projectId: reText(json['projectId']),
        stageId: reText(json['stageId']),
        progress: reIntOrNull(json['progress']),
        text: reText(json['text']),
        photos: reTextList(json['photos']),
        by: reText(json['by']),
        at: reDate(json['at']),
      );
}

/// `re_project_expenses/{rpx_...}` (RE6 2.3): private, recorded only.
class ReProjectExpense {
  final String id;
  final String projectId;
  final String title;
  final num amount;
  final String currency;

  /// "Y-m-d".
  final String date;
  final String invoiceUrl;
  final String stageId;
  final String by;
  final DateTime? createdAt;

  const ReProjectExpense({required this.id, this.projectId = '', this.title = '', this.amount = 0, this.currency = '', this.date = '', this.invoiceUrl = '', this.stageId = '', this.by = '', this.createdAt});

  factory ReProjectExpense.fromJson(Map<String, dynamic> json, {String? id}) => ReProjectExpense(
        id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
        projectId: reText(json['projectId']),
        title: reText(json['title']),
        amount: reNumOrNull(json['amount']) ?? 0,
        currency: reText(json['currency']).toUpperCase(),
        date: reText(json['date']),
        invoiceUrl: reText(reMapOf(json['invoice'])['url']),
        stageId: reText(json['stageId']),
        by: reText(json['by']),
        createdAt: reDate(json['createdAt']),
      );
}

/// A unit's `status` (RE6 2.4).
abstract final class ReUnitStatus {
  static const String available = 'available';
  static const String reserved = 'reserved';
  static const String sold = 'sold';
}

/// `re_presale_units/{rpn_...}` (RE6 2.4): public.
class RePresaleUnit {
  final String id;
  final String projectId;
  final String projectTitle;
  final String agencyId;
  final String ownerId;
  final String sectionId;
  final String regionId;
  final String typeId;
  final String title;

  /// m², optional.
  final num? area;
  final int? bedrooms;
  final num price;
  final String currency;
  final String status;
  final String reservationId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const RePresaleUnit({
    required this.id,
    this.projectId = '',
    this.projectTitle = '',
    this.agencyId = '',
    this.ownerId = '',
    this.sectionId = '',
    this.regionId = '',
    this.typeId = '',
    this.title = '',
    this.area,
    this.bedrooms,
    this.price = 0,
    this.currency = '',
    this.status = ReUnitStatus.available,
    this.reservationId = '',
    this.createdAt,
    this.updatedAt,
  });

  factory RePresaleUnit.fromJson(Map<String, dynamic> json, {String? id}) => RePresaleUnit(
        id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
        projectId: reText(json['projectId']),
        projectTitle: reText(json['projectTitle']),
        agencyId: reText(json['agencyId']),
        ownerId: reText(json['ownerId']),
        sectionId: reText(json['sectionId']),
        regionId: reText(json['regionId']),
        typeId: reText(json['typeId']),
        title: reText(json['title']),
        area: reNumOrNull(json['area']),
        bedrooms: reIntOrNull(json['bedrooms']),
        price: reNumOrNull(json['price']) ?? 0,
        currency: reText(json['currency']).toUpperCase(),
        status: reText(json['status']).toLowerCase(),
        reservationId: reText(json['reservationId']),
        createdAt: reDate(json['createdAt']),
        updatedAt: reDate(json['updatedAt']),
      );

  bool get available => status == ReUnitStatus.available;
}

/// A reservation's `status` (RE6 2.5).
abstract final class ReReservationStatus {
  static const String requested = 'requested';
  static const String confirmed = 'confirmed';
  static const String refused = 'refused';
  static const String cancelled = 'cancelled';
}

/// A confirmed reservation's deposit (paid outside Spideli, D19).
class ReDeposit {
  /// 0 = none yet.
  final num amount;

  /// "Y-m-d".
  final String paidOn;
  final String method;
  final String reference;

  const ReDeposit({this.amount = 0, this.paidOn = '', this.method = '', this.reference = ''});

  static ReDeposit? parse(Object? value) {
    if (value is! Map) return null;
    final Map<String, dynamic> m = reMapOf(value);
    return ReDeposit(amount: reNumOrNull(m['amount']) ?? 0, paidOn: reText(m['paidOn']), method: reText(m['method']), reference: reText(m['reference']));
  }
}

/// `re_reservations/{rsv_...}` (RE6 2.5): a client asks to reserve a unit.
class ReReservation {
  final String id;
  final String unitId;
  final String unitTitle;
  final String projectId;
  final String projectTitle;
  final String agencyId;
  final String ownerId;
  final String sectionId;
  final String regionId;
  final num price;
  final String currency;
  final String clientId;
  final String clientName;
  final String message;
  final String status;
  final ReDeposit? deposit;

  /// The manager's note or reason.
  final String answer;
  final String answeredBy;
  final DateTime? answeredAt;

  /// `client` when the client cancelled it.
  final String cancelledBy;
  final String source;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? cancelledAt;

  const ReReservation({
    required this.id,
    this.unitId = '',
    this.unitTitle = '',
    this.projectId = '',
    this.projectTitle = '',
    this.agencyId = '',
    this.ownerId = '',
    this.sectionId = '',
    this.regionId = '',
    this.price = 0,
    this.currency = '',
    this.clientId = '',
    this.clientName = '',
    this.message = '',
    this.status = ReReservationStatus.requested,
    this.deposit,
    this.answer = '',
    this.answeredBy = '',
    this.answeredAt,
    this.cancelledBy = '',
    this.source = '',
    this.createdAt,
    this.updatedAt,
    this.cancelledAt,
  });

  factory ReReservation.fromJson(Map<String, dynamic> json, {String? id}) => ReReservation(
        id: (id ?? '').isNotEmpty ? id! : reText(json['id']),
        unitId: reText(json['unitId']),
        unitTitle: reText(json['unitTitle']),
        projectId: reText(json['projectId']),
        projectTitle: reText(json['projectTitle']),
        agencyId: reText(json['agencyId']),
        ownerId: reText(json['ownerId']),
        sectionId: reText(json['sectionId']),
        regionId: reText(json['regionId']),
        price: reNumOrNull(json['price']) ?? 0,
        currency: reText(json['currency']).toUpperCase(),
        clientId: reText(json['clientId']),
        clientName: reText(json['clientName']),
        message: reText(json['message']),
        status: reText(json['status']).toLowerCase(),
        deposit: ReDeposit.parse(json['deposit']),
        answer: reText(json['answer']),
        answeredBy: reText(json['answeredBy']),
        answeredAt: reDate(json['answeredAt']),
        cancelledBy: reText(json['cancelledBy']),
        source: reText(json['source']),
        createdAt: reDate(json['createdAt']),
        updatedAt: reDate(json['updatedAt']),
        cancelledAt: reDate(json['cancelledAt']),
      );
}
