/// Spideli Finance per region (the admin panel's
/// APP-SPEC-FINANCE-REGION-SETTINGS, 15 Oct 2026), as data: which region's
/// settings the customer uses, where they are, and which documents carry the
/// region. Unit tested in test/finance_region_test.dart; Firestore is read by
/// FinanceRegion (lib/service/finance_region_service.dart).
///
/// * A region offers Finance only when `regions/{id}.financeEnabled == true`.
/// * Its settings are `finance_settings/{regionId}_{module}`, with exactly the
///   fields `platform_settings/{module}` had, plus `regionId`, `module`,
///   `currencies` (the region's currency; the wallet adds its convertible
///   ones) and the admin's timestamps. A missing document means "not
///   available yet": the app never falls back to `platform_settings`.
/// * Every Finance request the customer creates carries the `regionId` it was
///   made in, and so do the postings that pay it.
library;

import 'package:customer/service/finance_ledger.dart';

/// The modules of `finance_settings/{regionId}_{module}`.
abstract final class FinanceModules {
  static const String wallet = 'wallet';
  static const String kyc = 'kyc';
  static const String transfers = 'transfers';
  static const String bills = 'bills';
  static const String cards = 'cards';
  static const String savings = 'savings';
  static const String tontines = 'tontines';
  static const String lending = 'lending';
  static const String investments = 'investments';
  static const String insurance = 'insurance';
  static const String financing = 'financing';
  static const String intelligence = 'intelligence';

  static const List<String> all = [wallet, kyc, transfers, bills, cards, savings, tontines, lending, investments, insurance, financing, intelligence];
}

/// Whether Finance is offered where the customer is.
enum FinanceRegionStatus {
  /// A region offering Finance: its settings apply.
  ready,

  /// The customer's region is known, but none of its regions offers Finance.
  notOffered,

  /// The app cannot tell which region the customer is in.
  unresolved,
}

/// The customer's Finance region: [regionId] when [status] is ready, and the
/// regions offering Finance the customer may switch between ([choices], more
/// than one only where several regions serve the same place).
class FinanceRegionPick {
  final FinanceRegionStatus status;
  final String? regionId;
  final List<String> choices;

  const FinanceRegionPick._(this.status, this.regionId, this.choices);

  const FinanceRegionPick.ready(String id, List<String> choices) : this._(FinanceRegionStatus.ready, id, choices);
  const FinanceRegionPick.notOffered() : this._(FinanceRegionStatus.notOffered, null, const []);
  const FinanceRegionPick.unresolved() : this._(FinanceRegionStatus.unresolved, null, const []);

  bool get isReady => status == FinanceRegionStatus.ready;

  @override
  bool operator ==(Object other) =>
      other is FinanceRegionPick && other.status == status && other.regionId == regionId && other.choices.length == choices.length && other.choices.every(choices.contains);

  @override
  int get hashCode => Object.hash(status, regionId, choices.length);

  @override
  String toString() => 'FinanceRegionPick($status, $regionId, $choices)';
}

abstract final class FinanceRegionRules {
  static const String settingsCollection = 'finance_settings';

  /// `finance_settings/{regionId}_{module}`.
  static String settingsId(String regionId, String module) => '${regionId}_$module';

  /// The documents the customer creates that carry `regionId` (spec 3.4),
  /// the postings that pay them (3.5, so the admin filters the ledger by
  /// region), and the financing project an application belongs to (its
  /// sectors and stages are the region's settings).
  static const Set<String> regionCollections = {
    'wallet_operations',
    'money_transfers',
    'utility_payment_requests',
    'virtual_cards',
    'card_funding_requests',
    'savings_goals',
    'tontines',
    'loan_applications',
    'investment_subscriptions',
    // F8: a redemption names its region, whose commission rate it carries.
    'investment_redemptions',
    'insurance_quotes',
    'financing_projects',
    'financing_applications',
    'kyc_applications',
    'ledger_transactions',
  };

  static String _collectionOf(String path) {
    final int slash = path.indexOf('/');
    return slash < 0 ? path : path.substring(0, slash);
  }

  /// [writes] with `regionId` added to every document of
  /// [regionCollections] they create. A document that already names its
  /// region keeps it; nothing changes without a region.
  static List<FinanceWrite> stamp(Iterable<FinanceWrite> writes, String? regionId) {
    if (regionId == null || regionId.isEmpty) return writes.toList();
    return [
      for (final w in writes)
        w.op == 'create' && regionCollections.contains(_collectionOf(w.path)) && (w.data['regionId'] ?? '').toString().isEmpty
            ? FinanceWrite(w.path, w.op, {...w.data, 'regionId': regionId})
            : w,
    ];
  }

  /// The region of a stored record (`regionId`), else [fallback]: a record
  /// keeps the settings of the region it was made in.
  static String? regionOf(Map<String, dynamic>? record, String? fallback) {
    final String own = (record?['regionId'] ?? '').toString();
    return own.isNotEmpty ? own : fallback;
  }

  /// The customer's Finance region among [candidates] (the regions the app
  /// resolved for the customer, most precise rung first, never widened to the
  /// rest of the country): those offering Finance ([offersFinance]); a
  /// remembered choice among them ([remembered]); else the most specific,
  /// i.e. the one the fewest delivery zones serve ([zoneCount], a region in
  /// no zone last), then by [name].
  static FinanceRegionPick pick({
    required List<String> candidates,
    required bool Function(String id) offersFinance,
    int Function(String id)? zoneCount,
    String Function(String id)? name,
    String? remembered,
  }) {
    if (candidates.isEmpty) return const FinanceRegionPick.unresolved();
    final offering = candidates.toSet().where(offersFinance).toList();
    if (offering.isEmpty) return const FinanceRegionPick.notOffered();
    int zones(String id) {
      final int n = zoneCount?.call(id) ?? 0;
      return n > 0 ? n : 1 << 30;
    }

    offering.sort((a, b) {
      final int z = zones(a).compareTo(zones(b));
      if (z != 0) return z;
      final String na = (name?.call(a) ?? a).toLowerCase();
      final String nb = (name?.call(b) ?? b).toLowerCase();
      return na.compareTo(nb);
    });
    final String chosen = remembered != null && offering.contains(remembered) ? remembered : offering.first;
    return FinanceRegionPick.ready(chosen, offering);
  }

  /// The settings document [data] of [module] for [regionId], as the
  /// parsers read it; null when there is none, or it names another region or
  /// module (never used for the wrong place).
  static Map<String, dynamic>? settingsOf(Map<String, dynamic>? data, String regionId, String module) {
    if (data == null) return null;
    final String region = (data['regionId'] ?? '').toString();
    final String mod = (data['module'] ?? '').toString();
    if (region.isNotEmpty && region != regionId) return null;
    if (mod.isNotEmpty && mod != module) return null;
    return data;
  }

  /// The wallet the balance card shows: the one in the region's currency
  /// ([regionCurrency]), and never a wallet in another one (client point 97):
  /// with none yet, null, so the card reads 0 in that currency until the first
  /// deposit opens the wallet. The other wallets keep their balances. Only
  /// when the region's currency is not known: the one in [fallbackCurrency]
  /// (the summary's), else the first. Null when the customer holds none.
  static Map<String, dynamic>? walletShown(List<Map<String, dynamic>> wallets, {String? regionCurrency, String? fallbackCurrency}) {
    final bool known = regionCurrency != null && regionCurrency.isNotEmpty;
    final String? wanted = known ? regionCurrency : fallbackCurrency;
    if (wanted != null && wanted.isNotEmpty) {
      for (final w in wallets) {
        if (w['currency'] == wanted) return w;
      }
    }
    return known || wallets.isEmpty ? null : wallets.first;
  }

  /// The line under the balance: that the wallet opens with the first deposit
  /// when the region has none yet, and the customer's other wallets ([also]),
  /// which keep their money.
  static String walletCaption({required bool opensWithDeposit, required String opens, required String wallet, String? also}) => [
        if (opensWithDeposit) opens,
        if (also != null) also,
        if (!opensWithDeposit && also == null) wallet,
      ].join(' ');

  /// The currency an empty balance reads in: the region's, else [fallback].
  static String emptyCurrency({String? regionCurrency, String? fallback}) =>
      (regionCurrency ?? '').isNotEmpty ? regionCurrency! : ((fallback ?? '').isNotEmpty ? fallback! : 'XAF');

  /// The currency a new request starts in, among those a module's settings
  /// offer ([offered], never empty): the region's own, else the first. The
  /// admin decides the list's order, not the customer's currency.
  static String defaultCurrency(List<String> offered, String? regionCurrency) =>
      regionCurrency != null && offered.contains(regionCurrency) ? regionCurrency : offered.first;

  /// Whether two reads of a settings document hold the same values (maps
  /// and lists compared by content): an unchanged document never reloads
  /// the screens.
  static bool same(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length && a.keys.every((k) => b.containsKey(k) && same(a[k], b[k]));
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!same(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }
}

/// F36 (APP-SPEC-F36-SERVICES-ON-OFF): whether the admin switched a module
/// off in a region, from its `finance_settings/{regionId}_{module}` document.
/// Off ONLY when `enabled` is the boolean `false`, exactly as the security
/// rules read it (`get('enabled', true) != false`): a missing field, any
/// other value or no document at all is on. Off closes the module to NEW
/// use; what is already running carries on and history stays visible.
class FinanceServiceState {
  /// The admin switched the module off.
  final bool off;

  /// The admin's own words (`disabledMessage`), shown as written and never
  /// translated; null: the standard text.
  final String? message;

  const FinanceServiceState._(this.off, this.message);

  /// Switched off, with the admin's [message] (null: the standard text).
  const FinanceServiceState.switchedOff([this.message]) : off = true;

  /// Open to new use.
  static const FinanceServiceState on = FinanceServiceState._(false, null);

  /// The longest `disabledMessage` shown (the admin panel's limit).
  static const int messageMax = 300;

  /// The state of a module from its settings document [settings] (null:
  /// none, which is on).
  static FinanceServiceState of(Map<String, dynamic>? settings) =>
      settings != null && settings['enabled'] == false ? FinanceServiceState.switchedOff(messageOf(settings['disabledMessage'])) : on;

  /// The admin's text [raw] as shown: trimmed, at most [messageMax]
  /// characters (never half a character); null when blank or not text.
  static String? messageOf(Object? raw) {
    if (raw is! String) return null;
    final String text = raw.trim();
    if (text.isEmpty) return null;
    final List<int> runes = text.runes.toList();
    return runes.length <= messageMax ? text : String.fromCharCodes(runes.take(messageMax)).trimRight();
  }

  @override
  bool operator ==(Object other) => other is FinanceServiceState && other.off == off && other.message == message;

  @override
  int get hashCode => Object.hash(off, message);

  @override
  String toString() => off ? 'FinanceServiceState.off(${message ?? 'standard'})' : 'FinanceServiceState.on';
}
