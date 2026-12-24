/// F22 (client point 74, 22 Dec 2026): paid account statements. Recent
/// history is free for the number of days the admin sets; older history is
/// paid, a price per calendar month and currency, from the Finance wallet,
/// and a month bought stays open for good (`statement_unlocks`).
///
/// The admin's settings: `finance_settings/{regionId}_wallet.statements`
/// `{enabled, freeDays, pricePerMonth}`. Pure rules (no Firebase reads):
/// unit tested in test/finance_statements_test.dart.
library;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/finance_ledger.dart';

/// `finance_settings/{regionId}_wallet.statements`. The paywall is on only
/// for the exact shapes the security rules accept (fStatementUnlockOk):
/// `enabled` the boolean true, `freeDays` a whole number (below 1 counts as
/// 1) and the currency's price a whole number above 0, from a `{CUR: n}` map
/// or a plain number for the region's currency. Any other shape is free, as
/// before: history that cannot be bought is never hidden.
class StatementsConfig {
  final bool enabled;

  /// Days free, today included (1 = today since midnight). Null: not set.
  final int? freeDays;

  /// Price of one month per currency (minor units, above 0).
  final Map<String, int> pricePerMonth;

  const StatementsConfig({this.enabled = false, this.freeDays, this.pricePerMonth = const {}});

  /// Free, as before F22.
  static const StatementsConfig off = StatementsConfig();

  /// The largest amount the rules take (fPos).
  static const int _maxAmount = 1000000000000;

  static bool _price(Object? v) => v is int && v > 0 && v <= _maxAmount;

  /// [walletSettings]: the `finance_settings/{regionId}_wallet` document
  /// (null: none). [regionCurrency]: the region's currency, which a plain
  /// number prices.
  static StatementsConfig parse(Map<String, dynamic>? walletSettings, {String? regionCurrency}) {
    final Object? s = walletSettings?['statements'];
    if (s is! Map) return off;
    final Object? days = s['freeDays'];
    final Object? p = s['pricePerMonth'];
    final Map<String, int> prices = {};
    if (p is Map) {
      for (final e in p.entries) {
        final String cur = '${e.key}';
        if (RegExp(r'^[A-Z]{3}$').hasMatch(cur) && _price(e.value)) prices[cur] = e.value as int;
      }
    } else if (_price(p) && RegExp(r'^[A-Z]{3}$').hasMatch(regionCurrency ?? '')) {
      prices[regionCurrency!] = p as int;
    }
    return StatementsConfig(
      enabled: s['enabled'] == true,
      freeDays: days is int ? (days < 1 ? 1 : days) : null,
      pricePerMonth: prices,
    );
  }

  /// Older history is paid (in at least one currency).
  bool get paywall => enabled && freeDays != null && pricePerMonth.isNotEmpty;

  /// The price of one month in [currency]; 0 when it is free.
  int priceOf(String currency) => paywall ? (pricePerMonth[currency] ?? 0) : 0;
}

/// One calendar month of one currency to buy.
class StatementMonth {
  final String currency;

  /// 'YYYY-MM'.
  final String month;
  final int price;

  const StatementMonth(this.currency, this.month, this.price);

  /// '{CUR}_{YYYY-MM}', as [StatementAccess.unlocked] holds it.
  String get key => StatementAccess.keyOf(currency, month);

  /// The first day of the month (local time).
  DateTime get start => DateTime(int.parse(month.substring(0, 4)), int.parse(month.substring(5, 7)));

  @override
  bool operator ==(Object other) => other is StatementMonth && other.currency == currency && other.month == month && other.price == price;

  @override
  int get hashCode => Object.hash(currency, month, price);

  @override
  String toString() => '$currency $month $price';
}

/// What the customer may see now: the settings, the months they bought and
/// the time (the free window is counted from it).
class StatementAccess {
  final StatementsConfig config;

  /// '{CUR}_{YYYY-MM}' of the months bought.
  final Set<String> unlocked;
  final DateTime now;

  const StatementAccess({required this.config, this.unlocked = const {}, required this.now});

  static String keyOf(String currency, String month) => '${currency}_$month';

  /// The local calendar month of [at]: 'YYYY-MM'.
  static String monthKey(DateTime at) {
    final DateTime d = at.toLocal();
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
  }

  /// The start of the free window: midnight, [StatementsConfig.freeDays] - 1
  /// days before today (local time).
  DateTime get freeFrom => DateTime(now.year, now.month, now.day - ((config.freeDays ?? 1) - 1));

  /// Whether a posting of [currency] made at [at] is shown. [at] null: not
  /// stamped by the server yet (just made), so in the free window.
  bool visibleAt(DateTime? at, String currency) {
    if (!config.paywall || at == null || !at.isBefore(freeFrom)) return true;
    if (config.priceOf(currency) <= 0) return true;
    return unlocked.contains(keyOf(currency, monthKey(at)));
  }

  /// Whether the posting [tx] (a `ledger_transactions` document) is shown.
  /// The customer's own statement fees, and their reversals, always are.
  bool visible(Map<String, dynamic> tx) {
    if (isStatementFee(tx)) return true;
    return visibleAt(_date(tx['createdAt']), '${tx['currency'] ?? ''}');
  }

  /// A statement fee, or the admin's reversal of one.
  static bool isStatementFee(Map<String, dynamic> tx) {
    if (tx['type'] == StatementWrites.feeType) return true;
    final Object? source = tx['source'];
    return tx['type'] == 'reversal' && source is Map && source['kind'] == StatementWrites.collection;
  }

  static DateTime? _date(Object? v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

  /// The months to buy for [transactions] to be all shown: one per
  /// (currency, month) that holds a hidden one (a month without postings is
  /// never charged), oldest first.
  List<StatementMonth> lockedMonths(Iterable<Map<String, dynamic>> transactions) => [for (final m in lockedMonthEntries(transactions)) m.month];

  /// F74: [lockedMonths], each with how many of [transactions] it hides.
  List<LockedMonth> lockedMonthEntries(Iterable<Map<String, dynamic>> transactions) {
    if (!config.paywall) return const [];
    final Map<String, StatementMonth> months = {};
    final Map<String, int> counts = {};
    for (final t in transactions) {
      if (visible(t)) continue;
      final String cur = '${t['currency'] ?? ''}';
      final String month = monthKey(_date(t['createdAt'])!);
      final String key = keyOf(cur, month);
      months.putIfAbsent(key, () => StatementMonth(cur, month, config.priceOf(cur)));
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final List<LockedMonth> list = [for (final e in months.entries) (month: e.value, entries: counts[e.key]!)];
    list.sort((a, b) => a.month.month != b.month.month ? a.month.month.compareTo(b.month.month) : a.month.currency.compareTo(b.month.currency));
    return list;
  }

  /// What [months] cost, per currency.
  static Map<String, int> totals(Iterable<StatementMonth> months) {
    final Map<String, int> t = {};
    for (final m in months) {
      t[m.currency] = (t[m.currency] ?? 0) + m.price;
    }
    return t;
  }

  /// The same, with [months] bought too.
  StatementAccess withUnlocked(Iterable<StatementMonth> months) =>
      StatementAccess(config: config, unlocked: {...unlocked, for (final m in months) m.key}, now: now);
}

/// F74: an older month to unlock and how many of the customer's postings it
/// holds (never 0: an empty month is never offered).
typedef LockedMonth = ({StatementMonth month, int entries});

/// F74 (client point 74, 23 Dec 2026): the days the "Select range" picker
/// lets the customer choose while older history is paid. A day of the free
/// window, or of a month they bought, is open; every other day is locked: it
/// can neither start nor end a range, and a range cannot cross it.
class StatementDays {
  final StatementAccess access;

  /// The currency whose price the picker shows: the first of the customer's
  /// currencies (the region's, then their accounts') that has a price. Null:
  /// nothing is locked (the paywall is off, or none of their currencies can
  /// be bought, and what cannot be bought is never hidden).
  final String? currency;

  /// The months bought ('YYYY-MM', in any currency): open for good.
  final Set<String> openMonths;

  StatementDays(StatementAccess access, {required Iterable<String> currencies})
      : this._(access, access.config.paywall ? currencies.where((c) => access.config.priceOf(c) > 0).firstOrNull : null);

  StatementDays._(this.access, this.currency) : openMonths = {for (final k in access.unlocked) k.substring(k.indexOf('_') + 1)};

  /// Some days are locked.
  bool get locks => currency != null;

  /// The price of one month in [currency] (0 when nothing is locked).
  int get price => currency == null ? 0 : access.config.priceOf(currency!);

  /// [day] may start or end a range: in the free window or in a month bought.
  bool open(DateTime day) {
    if (!locks) return true;
    final DateTime d = DateTime(day.year, day.month, day.day);
    return !d.isBefore(access.freeFrom) || openMonths.contains(StatementAccess.monthKey(d));
  }

  /// Every day from [start] to [end] is open.
  bool rangeOpen(DateTime start, DateTime end) {
    if (!locks) return true;
    DateTime d = DateTime(start.year, start.month, start.day);
    final DateTime last = DateTime(end.year, end.month, end.day);
    while (!d.isAfter(last)) {
      if (!open(d)) return false;
      // From the free window on, every day is open.
      if (!d.isBefore(access.freeFrom)) return true;
      // Before it, a month is open or locked as a whole.
      d = DateTime(d.year, d.month + 1);
    }
    return true;
  }

  /// The picker's rule for [day] (as showDateRangePicker's
  /// selectableDayPredicate): open and, once a start is chosen and no end
  /// yet, a later day only when the range up to it crosses no locked day.
  bool selectable(DateTime day, DateTime? start, DateTime? end) {
    if (!open(day)) return false;
    if (start != null && end == null && day.isAfter(start)) return rangeOpen(start, day);
    return true;
  }

  /// The same, with [months] bought too: open at once.
  StatementDays withUnlocked(Iterable<StatementMonth> months) => StatementDays._(access.withUnlocked(months), currency);
}

/// The writes of buying one month (one batch): the `statement_fee` posting
/// from the wallet to `platform_{CUR}` and its `statement_unlocks` record.
abstract final class StatementWrites {
  static const String collection = 'statement_unlocks';
  static const String feeType = 'statement_fee';

  /// Stored in English (data): the history shows the month instead.
  static const String descriptionPrefix = 'Account statement:';

  /// `statement_unlocks/{uid}_{CUR}_{YYYY-MM}`: one per month, for good.
  static String unlockId(String uid, String currency, String month) => '${uid}_${currency}_$month';

  static String description(String month) => '$descriptionPrefix $month';

  /// The month a statement fee's stored description names ('YYYY-MM'), or null.
  static String? monthOf(String description) {
    final m = RegExp(r'^Account statement:\s*(\d{4}-(0[1-9]|1[0-2]))$').firstMatch(description.trim());
    return m?.group(1);
  }

  static List<FinanceWrite> unlock({
    required String uid,
    required String regionId,
    required String currency,
    required String month,
    required int amount,
    required FinancePosting posting,
  }) {
    final String id = unlockId(uid, currency, month);
    return [
      ...posting.writes,
      FinanceWrite('$collection/$id', 'create', {
        'id': id,
        'userId': uid,
        'regionId': regionId,
        'currency': currency,
        'month': month,
        'amount': amount,
        'txId': posting.txId,
        'reference': posting.reference,
        'createdAt': FieldValue.serverTimestamp(),
      }),
    ];
  }
}
