/// Spideli Finance, customer side: the pure rules the screens show
/// (`finance/README.md`). Unit tested in test/finance_rules_test.dart.
///
/// The SERVER decides every status, balance and requirement; these helpers
/// only present what it stored, and mirror its checks so the app can say what
/// is missing before calling it.
library;

import 'package:customer/models/service_group_model.dart' show ServiceGroupModel;
import 'package:customer/utils/finance_statement_rules.dart' show StatementWrites;
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/verified_rules.dart';
import 'package:intl/intl.dart' show DateFormat;

/// [s] as a left-to-right isolate (U+2066 ... U+2069): dates, amounts and
/// references keep their order inside right-to-left (Arabic) text.
String ltr(String s) => '\u2066$s\u2069';

/// A reference ("SPL-DEMO-0005") kept on one line and in order,
/// left-to-right. Each hyphen stays a plain hyphen followed by a word joiner
/// (U+2060, invisible, no break around it): the non-breaking hyphen U+2011 is
/// missing from the app font on some Android versions, which then drew an
/// underscore ("SPL_DEMO_0005").
String ltrRef(Object? s) => ltr('${s ?? ''}'.replaceAll('-', '-\u2060'));

/// The reason an admin or a rule recorded, as a sentence to show the
/// customer. Reasons are normally written as sentences; a few are codes
/// (`vote`, `cancelled_by_sender`): known codes read as their sentence (an
/// English key, translated by the caller), other codes as words.
String financeReasonText(String reason) {
  final String r = reason.trim();
  const known = {
    'vote': 'The members of your group did not approve the request.',
    'guarantor_declined': 'Your guarantor declined this request.',
    'cancelled_by_sender': 'Cancelled at your request.',
  };
  if (known.containsKey(r)) return known[r]!;
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(r)) return r;
  final String words = r.replaceAll('_', ' ');
  return '${words[0].toUpperCase()}${words.substring(1)}.';
}

/// Money as the ledger stores it: integer minor units + ISO code.
abstract final class FinanceMoney {
  /// ISO 4217 exponents (a standard, not a business value), as on the server.
  static const Map<String, int> _exponents = {
    'XAF': 0, 'XOF': 0, 'GNF': 0, 'RWF': 0, 'USD': 2, 'EUR': 2, 'GBP': 2, 'NGN': 2, 'GHS': 2, 'KES': 2,
  };

  static int exponent(String currency) => _exponents[currency] ?? 2;

  /// The amount as a left-to-right isolate (U+2066 ... U+2069), so it reads
  /// "245 000 XAF" inside right-to-left (Arabic) text instead of having its
  /// digit groups reordered. Invisible in left-to-right text.
  static String format(num minor, String currency) => ltr(plain(minor, currency));

  /// "+1 500 XAF" / "-1 500 XAF": the sign stays with the amount in right-to-left text.
  static String signed(num minor, String currency) => ltr('${minor > 0 ? '+' : ''}${plain(minor, currency)}');

  /// "1 500 000 XAF", "12.50 USD", "-0.05 EUR" (no direction marks: PDFs, tests).
  static String plain(num minor, String currency) {
    final int e = exponent(currency);
    final int value = minor.round();
    final bool negative = value < 0;
    final int abs = value.abs();
    int unit = 1;
    for (int i = 0; i < e; i++) {
      unit *= 10;
    }
    final String major = (abs ~/ unit).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ');
    final String fraction = e == 0 ? '' : '.${(abs % unit).toString().padLeft(e, '0')}';
    return '${negative ? '-' : ''}$major$fraction $currency';
  }
}

/// KYC application statuses (server `kyc/states.ts`).
abstract final class KycStatus {
  static const String draft = 'draft';
  static const String submitted = 'submitted';
  static const String underReview = 'under_review';
  static const String additionalInfo = 'additional_info_required';
  static const String approved = 'approved';
  static const String rejected = 'rejected';

  /// Translation key of a status label.
  static String label(String? status) {
    switch (status) {
      case draft:
        return 'Not submitted';
      case submitted:
        return 'Submitted';
      case underReview:
        return 'Under review';
      case additionalInfo:
        return 'More information needed';
      case approved:
        return 'Verified';
      case rejected:
        return 'Not approved';
    }
    return 'Not verified';
  }

  /// The tone of a status: success / warning / danger / info / neutral.
  static String tone(String? status) {
    switch (status) {
      case approved:
        return 'success';
      case submitted:
      case underReview:
        return 'info';
      case additionalInfo:
        return 'warning';
      case rejected:
        return 'danger';
    }
    return 'neutral';
  }

  /// The owner may edit details and documents (draft, or a reviewer asked for more).
  static bool ownerMayEdit(String? status) => status == draft || status == additionalInfo;

  /// Still in progress (only one open application per level).
  static bool isOpen(String? status) => status != approved && status != rejected;

  /// F36: the reviewer asked for more ([additionalInfo]): the documents
  /// asked for, and sending them back, stay open while KYC is switched off
  /// (the security rules let them through too); anything else new is refused.
  static bool reviewerAsked(String? status) => status == additionalInfo;
}

/// KYC requirements from `finance_settings/{regionId}_kyc` (server `parseKycConfig`).
/// The verification levels in order (client point 99): basic < full = business,
/// the order the admin's approval keeps (`users/{uid}.kycLevel` never goes
/// down). Never `isDocumentVerify`, which is false on every customer.
abstract final class KycLevels {
  static const Map<String, int> _ranks = {'basic': 1, 'full': 2, 'business': 2};

  /// The customer is verified: a level on the profile other than "none", or
  /// their latest application approved (compared trimmed, lower-case). The
  /// same rule as the green "Verified" badge (client point 111,
  /// [VerifiedRules.customer]); never `isDocumentVerify`.
  static bool verified(Map<String, dynamic>? profile) => VerifiedRules.customer(kycStatus: profile?['kycStatus'], kycLevel: profile?['kycLevel']);

  /// The highest of [kycLevel] and the levels of the [approved] applications.
  static String highest(String? kycLevel, Iterable<String> approved) {
    String best = (kycLevel ?? '').trim();
    for (final level in approved) {
      if (best.isEmpty || (_ranks[level] ?? 0) > (_ranks[best] ?? 0)) best = level;
    }
    return best;
  }

  /// [level] ranks above [current]. Anything is above no level; nothing is
  /// above a level this order does not know (the customer is verified).
  static bool isUpgrade(String level, String? current) {
    final String now = (current ?? '').trim();
    if (now.isEmpty) return true;
    final int? have = _ranks[now];
    return have != null && (_ranks[level] ?? 0) > have;
  }

  /// A draft the customer can still edit, at or below the level they now
  /// hold: left behind, so neither shown nor in the way of an upgrade. One a
  /// reviewer already has stays open.
  static bool leftBehind(Map<String, dynamic> application, String? current) =>
      KycStatus.ownerMayEdit(application['status']?.toString()) && !isUpgrade(application['level']?.toString() ?? '', current);

  /// The levels to offer [accountType]: above [current], not approved yet, nor
  /// proved by an approved one.
  static List<KycLevel> offered(KycSettings settings, String accountType, String? current, Set<String> approved) {
    final held = [for (final id in approved) ?settings.levels[id]];
    return settings.levelsFor(accountType).where((l) => isUpgrade(l.id, current) && !approved.contains(l.id) && !held.any((a) => l.coveredBy(a))).toList();
  }
}

class KycSettings {
  /// The document types the region's admin set up (F34: any code, not a
  /// fixed list), with the sides each one asks for.
  final Map<String, List<String>> documentSides;

  /// F34: each type's name per language (`documentTypes.{code}.names`), as
  /// the admin typed it. Read through [documentName].
  final Map<String, Map<String, String>> documentNames;
  final Map<String, KycLevel> levels;
  final List<String> allowedContentTypes;
  final int maxFileBytes;

  const KycSettings({required this.documentSides, this.documentNames = const {}, required this.levels, required this.allowedContentTypes, required this.maxFileBytes});

  /// Null when the configuration is missing or malformed (the server refuses too).
  static KycSettings? parse(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final types = raw['documentTypes'];
    final levels = raw['levels'];
    if (types is! Map || levels is! Map) return null;
    final Map<String, List<String>> sides = {};
    final Map<String, Map<String, String>> names = {};
    for (final e in types.entries) {
      final s = (e.value is Map) ? (e.value as Map)['sides'] : null;
      if (s is! List || s.isEmpty) return null;
      sides[e.key.toString()] = s.map((x) => x.toString()).toList();
      // A name missing or not text is left out: the next one in
      // [documentName]'s order is shown instead.
      final n = (e.value as Map)['names'];
      if (n is Map) {
        final Map<String, String> byLanguage = {
          for (final l in n.entries)
            if (l.value is String && (l.value as String).trim().isNotEmpty) l.key.toString(): ServiceGroupModel.decodeHtmlEntities((l.value as String).trim()),
        };
        if (byLanguage.isNotEmpty) names[e.key.toString()] = byLanguage;
      }
    }
    final Map<String, KycLevel> parsed = {};
    for (final e in levels.entries) {
      final v = e.value;
      if (v is! Map || v['accountTypes'] is! List || v['requiredDocuments'] is! List) return null;
      final groups = <List<String>>[];
      for (final g in v['requiredDocuments'] as List) {
        final any = g is Map ? g['anyOf'] : null;
        if (any is! List || any.isEmpty || any.any((t) => !sides.containsKey(t.toString()))) return null;
        groups.add(any.map((t) => t.toString()).toList());
      }
      parsed[e.key.toString()] = KycLevel(
        id: e.key.toString(),
        accountTypes: (v['accountTypes'] as List).map((t) => t.toString()).toList(),
        requiredDocuments: groups,
      );
    }
    final ct = raw['allowedContentTypes'];
    final max = raw['maxFileBytes'];
    if (ct is! List || ct.isEmpty || max is! num || max <= 0) return null;
    return KycSettings(documentSides: sides, documentNames: names, levels: parsed, allowedContentTypes: ct.map((x) => x.toString()).toList(), maxFileBytes: max.toInt());
  }

  /// F34: what the customer reads for the document type [code], in
  /// [language] ("fr"): see [KycDocumentNames.of]. The code itself is what
  /// the application stores.
  String documentName(String? code, String language) => KycDocumentNames.of(code, language, documentNames[code]);

  /// The levels offered to an account type, in configuration order.
  List<KycLevel> levelsFor(String accountType) => levels.values.where((l) => l.accountTypes.contains(accountType)).toList();

  /// The any-of groups not yet met (server `missingDocuments`): a group is met
  /// when one of its types has every side uploaded or accepted.
  List<List<String>> missingGroups(String level, List<KycDocumentRef> docs) {
    final lvl = levels[level];
    if (lvl == null) return const [];
    final live = docs.where((d) => d.status == 'uploaded' || d.status == 'accepted').toList();
    bool complete(String type) => (documentSides[type] ?? const []).every((side) => live.any((d) => d.type == type && d.side == side));
    return lvl.requiredDocuments.where((g) => !g.any(complete)).toList();
  }

  /// Every requirement of [level] is met by documents the reviewer accepted
  /// (what the panel's review screen says). The application is still not
  /// approved: only the reviewer's approval sets `users/{uid}.kycLevel`.
  bool allAccepted(String level, List<KycDocumentRef> docs) {
    final lvl = levels[level];
    if (lvl == null || lvl.requiredDocuments.isEmpty) return false;
    final accepted = docs.where((d) => d.status == 'accepted').toList();
    bool complete(String type) => (documentSides[type] ?? const []).every((side) => accepted.any((d) => d.type == type && d.side == side));
    return lvl.requiredDocuments.every((g) => g.any(complete));
  }
}

/// F34: the names of the KYC document types customers read.
abstract final class KycDocumentNames {
  /// The names of the five first types, the admin panel's defaults: shown
  /// when the region has none for a type (not saved since F34).
  static const Map<String, Map<String, String>> builtIn = {
    'national_id': {'en': 'National ID card', 'fr': "Carte nationale d'identité", 'ar': 'بطاقة الهوية الوطنية'},
    'passport': {'en': 'Passport', 'fr': 'Passeport', 'ar': 'جواز السفر'},
    'selfie': {'en': 'Selfie', 'fr': 'Selfie', 'ar': 'صورة شخصية'},
    'proof_of_address': {'en': 'Proof of address', 'fr': 'Justificatif de domicile', 'ar': 'إثبات العنوان'},
    'business_registration': {'en': 'Business registration', 'fr': 'Registre du commerce', 'ar': 'السجل التجاري'},
  };

  /// The type [code]'s name in [language]: the admin's name in that
  /// language ([names]), else their English one, else the built-in name of a
  /// known type, else the code as words ("utility_bill" -> "Utility bill").
  static String of(String? code, String language, Map<String, String>? names) {
    final String? named = names?[language] ?? names?['en'];
    if (named != null) return named;
    final String id = (code ?? '').trim();
    final Map<String, String>? known = builtIn[id];
    if (known != null) return known[language] ?? known['en']!;
    final String words = id.replaceAll('_', ' ').trim();
    return words.isEmpty ? '-' : words[0].toUpperCase() + words.substring(1);
  }
}

class KycLevel {
  final String id;
  final List<String> accountTypes;
  final List<List<String>> requiredDocuments;

  const KycLevel({required this.id, required this.accountTypes, required this.requiredDocuments});

  /// True when an approved [other] level already proves everything this one
  /// asks for (each of its document groups is met by one of [other]'s), so
  /// there is no point offering it ("basic" once "full" is approved).
  bool coveredBy(KycLevel other) =>
      requiredDocuments.every((group) => other.requiredDocuments.any((o) => o.isNotEmpty && o.every(group.contains)));
}

class KycDocumentRef {
  final String type;
  final String side;
  final String status;

  const KycDocumentRef(this.type, this.side, this.status);
}

/// Translation keys of the server's error reasons (`details.reason`).
abstract final class FinanceErrors {
  static const Map<String, String> _messages = {
    'kyc_not_configured': 'Identity verification is not available yet. Please try again later.',
    'kyc_application_open': 'You already have a verification in progress.',
    'kyc_level_approved': 'This verification level is already approved.',
    'kyc_not_editable': 'Your verification is being reviewed and cannot be changed now.',
    'kyc_documents_missing': 'Please add every required document before submitting.',
    'kyc_personal_details_missing': 'Please enter your full name before submitting.',
    'kyc_business_details_missing': 'Please enter the company name and registration number before submitting.',
    'kyc_file_type': 'This file type is not accepted. Please use a photo.',
    'kyc_file_size': 'This file is too large.',
    'kyc_file_missing': 'The upload did not finish. Please try again.',
    'kyc_invalid_transition': 'This action is no longer possible. Please refresh.',
    'insufficient_funds': 'Insufficient balance.',
    // A write the security rules refused (not allowed, or no longer possible).
    'permission_denied': 'This action is not allowed, or is no longer possible. Refresh and try again.',
    'finance_restricted': 'Your Spideli Finance account is restricted for this service. Contact support.',
    'state_changed': 'This changed in the meantime. Check the latest details and try again.',
    'loan_no_voters': 'Your group has no other member to vote on your request.',
    'agreement_outdated': 'The agreement changed. Please read the new version.',
    'nothing_to_collect': 'There is nothing to collect yet.',
    'watchlist_full': 'Your watchlist is full. Remove a security first.',
    'invalid_state': 'This action is no longer possible. Please refresh.',
    'invite_self': 'You cannot invite yourself.',
    'already_member': 'This person is already a member or invited.',
    'group_full': 'The group is full: nobody else can be invited.',
    'withdrawal_not_allowed': 'This goal does not allow withdrawals before its target is reached.',
    // F84: a goal whose commission depends on its deadline.
    'deadline_fixed': "This goal's deadline cannot be changed: Spideli's commission depends on it.",
    'payout_self_approval': 'You cannot approve your own payout: another administrator, or Spideli, approves it.',
    'invitation_closed': 'This invitation is no longer open: the tontine is full or has started.',
    // F36: refused, for an invitation that does not name the tontine's region.
    'invitation_unavailable': 'This invitation cannot be accepted now: the tontine may be full or may have started, or tontines may be unavailable in its region.',
    'professional_tontine_company_only': 'Only a verified company can create a professional tontine.',
    // F23: the late contribution penalty and the administrators of a tontine.
    'penalty_unavailable': 'A late contribution penalty is not offered in this region.',
    'penalty_above_max': 'This penalty is above the largest allowed.',
    'penalty_paid': 'This penalty is already paid.',
    'penalty_cancelled': 'This penalty was cancelled.',
    // F35: the guarantor paid for the borrower, who pays them back.
    'guarantor_debt_repaid': 'Your guarantor is already paid back.',
    'guarantor_debt_owed': 'Pay your guarantor back first.',
    // The guarantor's wallet is frozen or closed: it cannot be credited.
    'guarantor_wallet_inactive': 'Your guarantor\'s wallet cannot receive money now. Contact support.',
    'tontine_creator_only': 'Only the creator of the tontine can change its administrators.',
    'tontine_creator_admin': 'The creator of the tontine always stays an administrator.',
    'tontine_member_inactive': 'Only an active member can be an administrator.',
    'message_invalid': 'Write a message of 1 to 1000 characters.',
    'payment_not_completed': 'The payment was not completed.',
    'gateway_unavailable': 'This payment method cannot be used right now. Choose another one.',
    // F27: no answer (it may have gone through), or nothing was sent.
    'network': TransactionGuard.unconfirmedMessage,
    'offline': TransactionGuard.offlineMessage,
    'service_unavailable': 'This service is not available right now.',
    // F36: the admin switched the module off in the region (with no words of their own).
    'service_off': 'This service is not available at the moment.',
    'finance_region_unavailable': 'Spideli Finance is not available in this region.',
    'biller_not_in_region': 'This biller is not available in your region.',
    'rate_unavailable': 'Conversion is not available right now. Please try again later.',
    'recipient_ambiguous': 'Several accounts use this number. Enter it with the country code.',
    'not_cancellable': 'This transfer can no longer be cancelled.',
    'fund_closed': 'This fund does not accept new investments at the moment.',
    'terms_outdated': 'The fund terms changed. Please read and accept the new version.',
    'below_minimum': 'The amount is below the minimum.',
    'not_eligible': 'You are not eligible for this fund.',
    'locked_up': 'Part of this investment is still in its lock-up period.',
    'redemption_not_allowed': 'This fund does not accept redemptions at the moment.',
    'insufficient_units': 'You do not hold enough units for this redemption.',
    'quote_expired': 'This quote is no longer valid. Request a new one.',
    'product_closed': 'This insurance is not offered at the moment.',
    'policy_not_active': 'This policy is not active.',
    'claim_not_editable': 'This claim can no longer be changed.',
    'insurer_unavailable': 'The insurer cannot be reached right now. Please try again later.',
    'reauth_required': 'For your security, confirm your identity and try again.',
    'card_limit_reached': 'You already have the maximum number of cards.',
    'card_not_active': 'This card cannot be used for this action right now.',
    'issuer_unavailable': 'The card issuer cannot be reached right now. Please try again later.',
    'amount_out_of_range': 'This amount is outside the allowed range.',
    'not_supported': 'The card issuer does not support this action.',
    'recipient_not_found': 'We could not find a Spideli account with these details.',
    'recipient_invalid': 'The recipient\'s account could not be verified. Check the details.',
    'self_transfer': 'You cannot send money to yourself.',
    // F33: the person's account was deleted (read again before sending or inviting).
    'account_deleted': 'This account was deleted',
    'daily_limit_exceeded': 'This amount is above your limit for today.',
    'request_expired': 'This request expired. Please start again.',
    'biller_unavailable': 'The biller cannot be reached right now. Please try again later.',
    'account_not_found': 'This account number was not found by the biller.',
    'provider_unavailable': 'The payment service cannot be reached right now. Please try again later.',
    'financing_documents_missing': 'Please add every required document before submitting.',
    'financing_not_editable': 'This application can no longer be changed.',
    'business_kyc_required': 'A business verification is needed to apply for financing.',
    'coach_consent_required': 'Please accept the coach terms first.',
    'coach_limit_reached': 'You have reached today\'s limit of questions. Please come back tomorrow.',
    'coach_unavailable': 'The coach is not available right now. Please try again later.',
    'opportunity_closed': 'This opportunity is closed.',
    'sign_in_required': 'Please sign in again.',
    'unauthenticated': 'Please sign in again.',
  };

  static String messageKey(String? reason) => _messages[reason] ?? 'Something went wrong. Please try again.';
}

/// A ledger transaction from the user's side: how it moved THEIR money.
abstract final class LedgerView {
  /// The signed amount for the user's accounts in [accountSides]
  /// (accountId -> normal side): positive = money in, negative = money out.
  ///
  /// With [uid], the user's standard wallets (`wallet_{uid}_{CUR}`, credit
  /// side) count even when [accountSides] does not list them yet: a posting
  /// that opens a wallet (a conversion's other currency) can arrive before
  /// the list of accounts does, and its amount must not read 0.
  static int signedAmount(List<Map<String, dynamic>> lines, Map<String, String> accountSides, {String? uid}) {
    int total = 0;
    for (final l in lines) {
      final String id = l['accountId']?.toString() ?? '';
      final String? side = accountSides[id] ?? (uid != null && uid.isNotEmpty && id.startsWith('wallet_${uid}_') ? 'credit' : null);
      if (side == null) continue;
      final int amount = (l['amount'] as num?)?.toInt() ?? 0;
      total += l['direction'] == side ? amount : -amount;
    }
    return total;
  }

  /// What a ledger transaction says to the customer: its `description`,
  /// but none for an admin's adjustment, whose description is the admin's
  /// internal reason (client point 93).
  /// Spideli's fees on a loan (F18): posted from the loan account, in the
  /// name of who bears them (the borrower for the pay-out fees, the lender for
  /// what is withheld from their share), so each shows on its own line.
  static const Set<String> loanChargeTypes = {
    'loan_origination_fee',
    'loan_insurance_premium',
    'loan_insurance_brokerage',
    'loan_interest_commission',
    'loan_late_fee_share',
  };

  /// A tontine payout reads "{name} #{cycle}" (F21).
  /// A tontine penalty (F23) reads "{name} #{cycle}" too.
  /// A loan fee (F18) reads as its translated type.
  /// The insurer's share of a premium (F8) reads as its translated type.
  /// A move to or from a pocket (F17) reads as the pocket's name (the stored
  /// description is the admin's English).
  /// F35: a guarantor's payment and a payment back read as [guarantorLine]
  /// says (their stored descriptions are the admin's and the app's English).
  static String descriptionFor(Map<String, dynamic> tx) {
    if (tx['type'] == 'manual_adjustment' || loanChargeTypes.contains(tx['type']) || infoTypes.contains(tx['type'])) return '';
    if (isGuarantorPayment(tx) || tx['type'] == 'guarantor_reimbursement') return '';
    if (internalTypes.contains(tx['type'])) return pocketNameOf(tx);
    final String d = (tx['description'] ?? '').toString();
    // F23: "Tontine penalty: Family #3" reads "Family #3" under its translated type.
    if (tx['type'] == 'tontine_penalty') return d.startsWith(_penaltyPrefix) ? d.substring(_penaltyPrefix.length).trim() : d;
    // F22: "Account statement: 2026-08" reads "Aug 2026" under "Statement fee".
    if (tx['type'] == StatementWrites.feeType) {
      final String? month = StatementWrites.monthOf(d);
      return month == null ? d : statementMonthLabel(month);
    }
    final int? cycle = tx['type'] == 'tontine_payout' ? tontinePayout(tx)?.cycle : null;
    return cycle == null || d.isEmpty ? d : '$d #$cycle';
  }

  static const String _penaltyPrefix = 'Tontine penalty:';

  /// F22: a statement month ('YYYY-MM') as the customer reads it: "Aug 2026"
  /// (in the app's language).
  static String statementMonthLabel(String month) {
    final int? y = int.tryParse(month.length >= 4 ? month.substring(0, 4) : '');
    final int? m = int.tryParse(month.length >= 7 ? month.substring(5, 7) : '');
    if (y == null || m == null) return month;
    return DateFormat('MMM yyyy').format(DateTime(y, m));
  }

  /// Postings in a user's history that move none of their money, shown for
  /// information, without a sign, so the list adds up to the balance: the
  /// insurer's share of a premium they paid, set aside by Spideli (F8), and
  /// Spideli's fees on a loan ([loanChargeTypes], F18: taken from the loan
  /// account before the pay-out or the lender's share reached the wallet).
  static const Set<String> infoTypes = {'insurance_insurer_share', ...loanChargeTypes};

  /// Why a loan fee row (F18) moved none of the user's money, for its
  /// details; null for any other row.
  static String? infoNote(String? type) => switch (type) {
        'loan_origination_fee' || 'loan_insurance_premium' || 'loan_insurance_brokerage' => 'Taken from the loan before it was paid out: not from your wallet.',
        'loan_interest_commission' || 'loan_late_fee_share' => 'Withheld from your share of the repayments: not from your wallet.',
        _ => null,
      };

  /// Moves between the customer's wallet and one of its pockets (F17):
  /// their money stays theirs, so a list of all their accounts shows the
  /// amount without a sign (the move adds 0 to what they hold).
  static const Set<String> internalTypes = {'pocket_in', 'pocket_out'};

  /// The amount a move row shows ([internalTypes]), else null.
  static int? internalAmount(Map<String, dynamic> tx) {
    if (!internalTypes.contains(tx['type'])) return null;
    final lines = (tx['lines'] as List?) ?? const [];
    final first = lines.isEmpty ? null : lines.first;
    return first is Map ? (first['amount'] as num?)?.toInt() ?? 0 : 0;
  }

  /// The pocket's name a move's description carries ("Transfer to pocket:
  /// Rent" -> "Rent"), or ''.
  static String pocketNameOf(Map<String, dynamic> tx) {
    if (!internalTypes.contains(tx['type'])) return '';
    final String d = (tx['description'] ?? '').toString();
    final int i = d.indexOf(': ');
    return i < 0 ? '' : d.substring(i + 2).trim();
  }

  /// The amount an information row shows ([infoTypes]), else null.
  static int? infoAmount(Map<String, dynamic> tx) => infoTypes.contains(tx['type']) ? _firstAmount(tx) : null;

  static int _firstAmount(Map<String, dynamic> tx) {
    final lines = (tx['lines'] as List?) ?? const [];
    final first = lines.isEmpty ? null : lines.first;
    return first is Map ? (first['amount'] as num?)?.toInt() ?? 0 : 0;
  }

  /// The amount a row shows for information from the viewer's side
  /// ([signed]: what the posting moved of their money): [infoAmount], or
  /// F35 a guarantor's payment seen by the borrower, which moved none of
  /// their money (it is not counted against them). Else null.
  static int? infoAmountFor(Map<String, dynamic> tx, int signed) => infoAmount(tx) ?? (isGuarantorPayment(tx) && signed == 0 ? _firstAmount(tx) : null);

  /// Why an information row moved none of the viewer's money, for its
  /// details ([infoNote], F35 a guarantor's payment seen by the borrower).
  static String? infoNoteFor(Map<String, dynamic> tx, int signed) =>
      infoNote(tx['type']?.toString()) ?? (isGuarantorPayment(tx) && signed == 0 ? "Paid from your guarantor's Finance wallet: not from yours." : null);

  /// F35: a late instalment the admin took from the guarantor's Finance
  /// wallet (a `loan_repayment` whose source is the debt it makes,
  /// `loan_guarantor_debts`).
  static bool isGuarantorPayment(Map<String, dynamic> tx) {
    final Object? source = tx['source'];
    return tx['type'] == 'loan_repayment' && source is Map && source['kind'] == 'loan_guarantor_debts';
  }

  /// F35, from the side of the viewer [uid] ([signed]: what the posting moved
  /// of their money): a guarantor's payment of a late instalment ("Guarantee
  /// paid for {borrower}" for the guarantor; "Paid by your guarantor" for
  /// the borrower, for information) and the borrower paying their guarantor
  /// back ("Paid back to {guarantor}" / "Paid back by {borrower}"). [named]
  /// and [unnamed] are translation keys (@name: the other person, [otherUid];
  /// [unnamed] while no name can be shown). Null for any other posting.
  static ({String named, String unnamed, String otherUid, bool info})? guarantorLine(Map<String, dynamic> tx, int signed, String uid) {
    final bool payment = isGuarantorPayment(tx);
    if (!payment && tx['type'] != 'guarantor_reimbursement') return null;
    final String other = ((tx['userIds'] as List?) ?? const []).map((e) => '${e ?? ''}').firstWhere((e) => e.isNotEmpty && e != uid, orElse: () => '');
    if (payment) {
      if (signed < 0) return (named: 'Guarantee paid for @name', unnamed: 'Guarantee paid', otherUid: other, info: false);
      if (signed == 0) return (named: 'Paid by your guarantor', unnamed: 'Paid by your guarantor', otherUid: '', info: true);
      return null;
    }
    if (signed < 0) return (named: 'Paid back to @name', unnamed: 'Paid back to your guarantor', otherUid: other, info: false);
    if (signed > 0) return (named: 'Paid back by @name', unnamed: 'Paid back by the borrower', otherUid: other, info: false);
    return null;
  }

  /// A payout with Spideli's commission as its third line (F21 tontine
  /// payout, F8 savings withdrawal): what left the pool, the commission and
  /// what the member received. Null for any other transaction.
  static ({int gross, int commission, int received})? commissionSplit(Map<String, dynamic> tx) {
    if (tx['type'] != 'tontine_payout' && tx['type'] != 'savings_withdrawal') return null;
    final lines = ((tx['lines'] as List?) ?? const []).whereType<Map>().toList();
    if (lines.length < 2) return null;
    int amountOf(Map l) => (l['amount'] as num?)?.toInt() ?? 0;
    final int commission = lines.length > 2 && lines[2]['direction'] == 'credit' ? amountOf(lines[2]) : 0;
    return (gross: amountOf(lines[0]), commission: commission, received: amountOf(lines[1]));
  }

  /// A tontine payout's split, from its lines (F21): the pot's debit is what
  /// the cycle collected, the wallet's credit what the member received, and
  /// a third line Spideli's commission. Null for any other transaction.
  static ({int collected, int commission, int received, int? cycle})? tontinePayout(Map<String, dynamic> tx) {
    if (tx['type'] != 'tontine_payout') return null;
    final lines = ((tx['lines'] as List?) ?? const []).whereType<Map>().toList();
    if (lines.length < 2) return null;
    int amountOf(Map l) => (l['amount'] as num?)?.toInt() ?? 0;
    final int commission = lines.length > 2 && lines[2]['direction'] == 'credit' ? amountOf(lines[2]) : 0;
    final source = tx['source'];
    final String id = source is Map ? (source['id'] ?? '').toString() : '';
    final m = RegExp(r'_(\d+)$').firstMatch(id);
    return (collected: amountOf(lines[0]), commission: commission, received: amountOf(lines[1]), cycle: m == null ? null : int.tryParse(m.group(1)!));
  }

  /// Translation key of a ledger transaction type.
  static String typeLabel(String? type) => switch (type) {
        'deposit' => 'Deposit',
        'withdrawal' => 'Withdrawal',
        'transfer' || 'transfer_out' => 'Transfer',
        // An admin's credit to the wallet (client point 93).
        'manual_adjustment' => 'Added by Spideli',
        'reversal' => 'Reversal',
        'bill_payment' => 'Bill payment',
        'card_funding' => 'Card top-up',
        'card_fee' => 'Card fee',
        'card_withdrawal' => 'Card withdrawal',
        'savings_contribution' => 'Savings contribution',
        'savings_withdrawal' => 'Savings withdrawal',
        'tontine_contribution' => 'Tontine contribution',
        'tontine_payout' => 'Tontine payout',
        // F23: money out of the late member's wallet, into the beneficiary's.
        'tontine_penalty' => 'Tontine penalty',
        // F22: a month of older history bought for the statement and the history.
        'statement_fee' => 'Statement fee',
        'loan_funding' => 'Loan funding',
        'loan_disbursement' => 'Loan disbursement',
        'loan_repayment' => 'Loan repayment',
        'loan_lender_payout' => 'Loan repayment received',
        'loan_origination_fee' => 'Loan origination fee',
        'loan_insurance_premium' => 'Loan insurance premium',
        'loan_insurance_brokerage' => 'Loan insurance brokerage',
        'loan_interest_commission' => 'Spideli commission on interest',
        'loan_late_fee_share' => 'Spideli share of late fees',
        // F35: the borrower pays back the guarantor who paid for them.
        'guarantor_reimbursement' => 'Guarantor reimbursement',
        // F8: Spideli's commission on an investment, and the insurer's share
        // of an insurance premium set aside (Spideli keeps its brokerage).
        'investment_commission' => 'Spideli commission',
        'insurance_insurer_share' => "Insurer's share of the premium",
        'investment_subscription' => 'Investment',
        'investment_redemption' => 'Investment redemption',
        'insurance_premium' => 'Insurance premium',
        'insurance_claim_payout' => 'Insurance claim payment',
        'conversion' => 'Currency conversion',
        // F6: between the customer's main wallet and their Finance wallet.
        'main_wallet_in' => 'From main wallet',
        'main_wallet_out' => 'To main wallet',
        // F17: between the wallet and one of its pockets.
        'pocket_in' => 'To a pocket',
        'pocket_out' => 'From a pocket',
        'fee' => 'Fee',
        _ => 'Transaction',
      };
}

/// The words of a tontine payout (F21): "Tontine payout: {name} #{cycle} —
/// 10,000 collected, 500 commission, 9,500 received".
abstract final class TontinePayoutText {
  /// The `tontine_payout_paid` push's placeholders. `amount` stays what the
  /// member received, so the existing template still reads right.
  static Map<String, String> placeholders(String name, int cycle, ({int gross, int commission, int paid}) split, String currency) {
    final String collected = FinanceMoney.format(split.gross, currency);
    final String commission = FinanceMoney.format(split.commission, currency);
    final String received = FinanceMoney.format(split.paid, currency);
    return {
      'tontineName': name,
      'amount': received,
      'cycle': '$cycle',
      'collected': collected,
      'commission': commission,
      'received': received,
      'summary': summary(name, cycle, split.gross, split.commission, split.paid, currency),
    };
  }

  /// One line, in English like the push templates.
  static String summary(String name, int? cycle, int collected, int commission, int received, String currency) =>
      'Tontine payout: $name${cycle == null ? '' : ' #$cycle'} — ${FinanceMoney.format(collected, currency)} collected, '
      '${FinanceMoney.format(commission, currency)} commission, ${FinanceMoney.format(received, currency)} received';
}

/// `finance_summaries/{uid}`: the dashboard totals, maintained by the SERVER
/// (.claude/FINANCE-APP-CONTRACT.md section 4). The app never adds amounts up
/// itself; a missing section means the user has not used that module yet.
/// Amounts are integer minor units in `currency`.
class FinanceSummary {
  final String currency;
  final DateTime? updatedAt;
  final Map<String, int>? investments;
  final Map<String, dynamic>? tontines;
  final Map<String, dynamic>? savings;
  final Map<String, dynamic>? loans;
  final Map<String, dynamic>? insurance;
  final Map<String, int> last30Days;
  final List<MonthlyFlow> monthly;

  /// The current value per asset class (minor units), for the allocation.
  final Map<String, int> allocation;

  const FinanceSummary({
    required this.currency,
    this.updatedAt,
    this.investments,
    this.tontines,
    this.savings,
    this.loans,
    this.insurance,
    this.last30Days = const {},
    this.monthly = const [],
    this.allocation = const {},
  });

  static int _int(dynamic v) => v is num ? v.round() : int.tryParse('${v ?? ''}') ?? 0;

  static Map<String, dynamic>? _section(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : null;

  /// Null when there is no summary yet (or no currency to read it in).
  static FinanceSummary? parse(Map<String, dynamic>? raw, {DateTime? Function(dynamic)? toDate}) {
    if (raw == null) return null;
    final String currency = raw['currency']?.toString() ?? '';
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) return null;
    final inv = _section(raw['investments']);
    final payments = _section(raw['payments']);
    final last30 = payments == null ? null : _section(payments['last30Days']);
    final List<MonthlyFlow> monthly = [];
    if (raw['monthly'] is List) {
      for (final m in raw['monthly'] as List) {
        if (m is! Map) continue;
        final String month = m['month']?.toString() ?? '';
        if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(month)) continue;
        monthly.add(MonthlyFlow(month, _int(m['moneyIn']), _int(m['moneyOut'])));
      }
      monthly.sort((a, b) => a.month.compareTo(b.month));
    }
    return FinanceSummary(
      currency: currency,
      updatedAt: toDate?.call(raw['updatedAt']),
      investments: inv == null
          ? null
          : {for (final k in const ['investedCapital', 'currentValuation', 'realizedGains', 'unrealizedGains']) k: _int(inv[k])},
      tontines: _section(raw['tontines']),
      savings: _section(raw['savings']),
      loans: _section(raw['loans']),
      insurance: _section(raw['insurance']),
      last30Days: last30 == null ? const {} : {for (final e in last30.entries) e.key: _int(e.value)},
      monthly: monthly.length > 12 ? monthly.sublist(monthly.length - 12) : monthly,
      allocation: inv == null || inv['allocation'] is! Map ? const {} : {for (final e in (inv['allocation'] as Map).entries) e.key.toString(): _int(e.value)},
    );
  }

  /// Savings progress 0..1 (amount actually saved over the target), null without a target.
  double? get savingsProgress {
    final s = savings;
    if (s == null) return null;
    final int target = _int(s['targetAmount']);
    if (target <= 0) return null;
    return (_int(s['savedAmount']) / target).clamp(0, 1).toDouble();
  }

  /// Investment gain (realized + unrealized) in minor units.
  int get totalGains => (investments?['realizedGains'] ?? 0) + (investments?['unrealizedGains'] ?? 0);

  /// The return on the money invested, in percent (gains over invested
  /// capital), or null with nothing invested.
  double? get investmentReturnPercent {
    final int invested = investments?['investedCapital'] ?? 0;
    if (invested <= 0) return null;
    return totalGains * 100 / invested;
  }

  /// The largest monthly flow, to scale the chart (at least 1).
  int get chartMax => monthly.fold<int>(1, (m, f) => [m, f.moneyIn, f.moneyOut].reduce((a, b) => a > b ? a : b));

  static int intOf(dynamic v) => _int(v);
}

class MonthlyFlow {
  final String month;
  final int moneyIn;
  final int moneyOut;

  const MonthlyFlow(this.month, this.moneyIn, this.moneyOut);
}

/// One statement line: a ledger transaction from the user's side.
class StatementRow {
  final DateTime? at;
  final String reference;
  final String type;
  final String status;
  final int signedAmount;
  final String currency;

  /// For a row that moves none of the user's money ([LedgerView.infoTypes]):
  /// the amount shown for information, without a sign; it counts in no total.
  final int? infoAmount;

  const StatementRow({required this.at, required this.reference, required this.type, required this.status, required this.signedAmount, required this.currency, this.infoAmount});
}

abstract final class FinanceStatement {
  /// Rows from `ledger_transactions` documents (oldest first) for the user's
  /// accounts in [accountSides]. [toDate] converts the stored timestamp.
  static List<StatementRow> rows(List<Map<String, dynamic>> transactions, Map<String, String> accountSides, DateTime? Function(dynamic) toDate) {
    final out = transactions.map((t) {
      final lines = ((t['lines'] as List?) ?? const []).whereType<Map>().map((l) => Map<String, dynamic>.from(l)).toList();
      final int signed = LedgerView.signedAmount(lines, accountSides);
      return StatementRow(
        at: toDate(t['createdAt']),
        reference: t['reference']?.toString() ?? '',
        type: t['type']?.toString() ?? '',
        status: t['status']?.toString() ?? '',
        signedAmount: signed,
        currency: t['currency']?.toString() ?? '',
        // F17: a move between the wallet and a pocket prints its amount without a sign.
        // F35: so does a guarantor's payment on the borrower's statement.
        infoAmount: LedgerView.infoAmountFor(t, signed) ?? LedgerView.internalAmount(t),
      );
    }).toList();
    out.sort((a, b) => (a.at ?? DateTime(0)).compareTo(b.at ?? DateTime(0)));
    return out;
  }

  /// Money in and money out per currency (a reversed transaction and its
  /// reversal both appear, and cancel each other out).
  static Map<String, ({int moneyIn, int moneyOut})> totals(List<StatementRow> rows) {
    final Map<String, ({int moneyIn, int moneyOut})> t = {};
    for (final r in rows) {
      final cur = t[r.currency] ?? (moneyIn: 0, moneyOut: 0);
      t[r.currency] = r.signedAmount >= 0 ? (moneyIn: cur.moneyIn + r.signedAmount, moneyOut: cur.moneyOut) : (moneyIn: cur.moneyIn, moneyOut: cur.moneyOut - r.signedAmount);
    }
    return t;
  }
}
