// ignore_for_file: subtype_of_sealed_class
// F36 (APP-SPEC-F36-SERVICES-ON-OFF): the admin switches each Finance service
// on or off, per region (`finance_settings/{regionId}_{module}.enabled`). A
// service that is off refuses its NEW requests before anything is written,
// with the admin's words as written or the standard text; what keeps running
// (repaying, paying a guarantor back, contributions, withdrawals, money going
// back to the wallet, redeeming) never is, and a gateway payment already
// taken ends in the customer's wallet.
import 'dart:io' show File;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart' show FinancePaySheet;
import 'package:customer/service/finance_card_service.dart';
import 'package:customer/service/finance_direct.dart';
import 'package:customer/service/finance_financing_service.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_insurance_service.dart';
import 'package:customer/service/finance_intel_service.dart';
import 'package:customer/service/finance_investment_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_main_wallet_service.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_pocket_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_topup_service.dart';
import 'package:customer/service/finance_transfer_service.dart';
import 'package:customer/service/finance_wallet_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_insurance_rules.dart';
import 'package:customer/utils/finance_investment_rules.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_main_wallet_rules.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_pocket_rules.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_topup_rules.dart';
import 'package:customer/utils/finance_transfer_rules.dart';
import 'package:customer/utils/finance_wallet_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' show Get, LocalesIntl;
import 'package:shared_preferences/shared_preferences.dart';

/// [real], whose transactions answer once their writes are in (the fake's
/// own answer comes before).
class _Db extends Fake implements FirebaseFirestore {
  _Db(this.real);

  final FakeFirebaseFirestore real;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);

  @override
  WriteBatch batch() => real.batch();

  @override
  Query<Map<String, dynamic>> collectionGroup(String collectionPath) => real.collectionGroup(collectionPath);

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    final T r = await real.runTransaction(transactionHandler);
    await pumpEventQueue();
    return r;
  }
}

/// [real], where the Finance settings cannot be read (offline).
class _NoSettings extends Fake implements FirebaseFirestore {
  _NoSettings(this.real);

  final FakeFirebaseFirestore real;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => path == FinanceRegionRules.settingsCollection ? _OfflineCollection() : real.collection(path);
}

class _OfflineCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _OfflineDoc();
}

class _OfflineDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) => Future.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
}

/// [real], whose next transaction the security rules refuse, after
/// [meanwhile] (another phone, or the admin, just before).
class _RefusedOnce extends Fake implements FirebaseFirestore {
  _RefusedOnce(this.real);

  final FakeFirebaseFirestore real;
  Future<void> Function()? meanwhile;
  int refused = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    await meanwhile?.call();
    meanwhile = null;
    refused++;
    throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
  }
}

/// [real], where the listener of the settings document [docId] answers
/// first with the device's copy ([copy], as it was before the admin's last
/// change), while the server's answer ([real]'s document) is on its way.
class _StaleCopy extends Fake implements FirebaseFirestore {
  _StaleCopy(this.real, this.docId, this.copy);

  final FakeFirebaseFirestore real;
  final String docId;
  final Map<String, dynamic> copy;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => path == FinanceRegionRules.settingsCollection ? _StaleCollection(this) : real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);
}

class _StaleCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  _StaleCollection(this.db);

  final _StaleCopy db;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) {
    final ref = db.real.collection(FinanceRegionRules.settingsCollection).doc(path);
    return path == db.docId ? _StaleDoc(ref, db.copy) : ref;
  }
}

class _StaleDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  _StaleDoc(this.ref, this.copy);

  final DocumentReference<Map<String, dynamic>> ref;
  final Map<String, dynamic> copy;

  @override
  String get id => ref.id;

  /// The server's answer, after the listener's first one.
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    await pumpEventQueue();
    return ref.get();
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({bool includeMetadataChanges = false, ListenSource source = ListenSource.defaultSource}) =>
      Stream.value(_CopySnapshot(ref.id, copy));
}

/// A document as the device kept it (from the cache).
class _CopySnapshot extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _CopySnapshot(this.id, this.copy);

  @override
  final String id;
  final Map<String, dynamic> copy;

  @override
  bool get exists => true;

  @override
  Map<String, dynamic>? data() => copy;

  @override
  SnapshotMetadata get metadata => _FromCache();
}

class _FromCache extends Fake implements SnapshotMetadata {
  @override
  bool get isFromCache => true;

  @override
  bool get hasPendingWrites => false;
}

DateTime? _d(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

const String _me = 'me';
const String _home = 'yaounde';
const String _other = 'douala';
String _otherThan(String region) => region == _home ? _other : _home;

/// The standard text (spec section 3.2) and its translations.
const String _standard = 'This service is not available at the moment.';
const String _fr = 'Ce service n\'est pas disponible pour le moment.';
const String _ar = 'هذه الخدمة غير متاحة حاليًا.';

/// What an admin wrote, in the region's language: shown exactly so.
const String _admin = 'Tontines reviennent le 15 janvier. Back on 15 January.';

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

/// `service_off` of [module], with the admin's [message] (null: the standard text).
Matcher _off(String module, {String? message}) => throwsA(isA<FinanceException>()
    .having((e) => e.reason, 'reason', 'service_off')
    .having((e) => e.details['module'], 'module', module)
    .having((e) => e.adminMessage, 'message', message));

/// [run]'s error, or null when it went through.
Future<Object?> _failure(Future<Object?> Function() run) async {
  try {
    await run();
    return null;
  } catch (e) {
    return e;
  }
}

/// [body] with the app in [language] ('fr', 'ar'; 'en' as written).
void _inLanguage(String language, void Function() body) {
  final Locale? before = Get.locale;
  Get.clearTranslations();
  Get.addTranslations({
    'fr': {_standard: _fr},
    'ar': {_standard: _ar},
  });
  Get.locale = Locale(language);
  try {
    body();
  } finally {
    Get.locale = before;
    Get.clearTranslations();
  }
}

// The settings of each module (as the admin saves them); switching a
// module off keeps them.
const Map<String, dynamic> _walletCfg = {
  'currencies': ['XAF'],
  'deposit': {'enabled': true},
  'withdraw': {
    'enabled': true,
    'methods': ['mobile_money'],
  },
  'pockets': {'enabled': true},
  'mainWallet': {
    'toFinance': {'enabled': true},
    'toMain': {'enabled': true},
  },
};
const Map<String, dynamic> _kycCfg = {
  'documentTypes': {
    'national_id': {
      'sides': ['front'],
    },
  },
  'levels': {
    'basic': {
      'accountTypes': ['individual'],
      'requiredDocuments': [
        {
          'anyOf': ['national_id'],
        },
      ],
    },
  },
  'allowedContentTypes': ['image/jpeg'],
  'maxFileBytes': 5000000,
};
const Map<String, dynamic> _transfersCfg = {
  'currencies': ['XAF'],
  'sourceMethods': ['wallet', 'mobile_money'],
  'channels': {
    'mobile_money': {
      'enabled': true,
      'operators': ['MTN Mobile Money'],
      'feePercent': 1,
      'feeFixed': {'XAF': 50},
      'feeMax': {'XAF': 2000},
    },
  },
};
const Map<String, dynamic> _billsCfg = {
  'currencies': ['XAF'],
  'categories': ['electricity'],
  'paymentMethods': ['wallet'],
};
const Map<String, dynamic> _cardsCfg = {
  'currencies': ['XAF'],
  'fundingMethods': ['wallet', 'card'],
  'termsVersion': 1,
  'terms': 'The card terms.',
};
const Map<String, dynamic> _savingsCfg = {
  'purposes': ['education'],
  'currencies': ['XAF'],
  'paymentMethods': ['wallet'],
  'groupGoals': true,
  'maxMembers': 5,
};
const Map<String, dynamic> _tontinesCfg = {
  'currencies': ['XAF'],
  'frequencies': ['monthly'],
  'paymentMethods': ['wallet'],
  'payoutOrderMethods': ['fixed', 'random'],
  'minMembers': 2,
  'maxMembers': 30,
  'commissionPercent': 5,
  'pot': {'enabled': true, 'maxCycles': 24},
};
const Map<String, dynamic> _lendingCfg = {
  'currencies': ['XAF'],
  'durationsMonths': [3, 6],
  'repaymentFrequencies': ['monthly'],
  'purposes': ['business'],
  'interest': {'method': 'flat', 'annualPercent': 12},
  'feePercent': 0,
  'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
  'paymentMethods': ['wallet'],
  'loanCentre': {'guarantorRequired': false},
};
const Map<String, dynamic> _investmentsCfg = {
  'currencies': ['XAF'],
  'paymentMethods': ['wallet'],
  'riskDisclosure': 'Your capital is at risk.',
};
const Map<String, dynamic> _insuranceCfg = {
  'currencies': ['XAF'],
  'categories': ['health'],
  'paymentMethods': ['wallet'],
};
const Map<String, dynamic> _financingCfg = {
  'currencies': ['XAF'],
};
const Map<String, dynamic> _intelligenceCfg = {
  'markets': {'stocks': true},
};
const Map<String, Map<String, dynamic>> _configs = {
  FinanceModules.wallet: _walletCfg,
  FinanceModules.kyc: _kycCfg,
  FinanceModules.transfers: _transfersCfg,
  FinanceModules.bills: _billsCfg,
  FinanceModules.cards: _cardsCfg,
  FinanceModules.savings: _savingsCfg,
  FinanceModules.tontines: _tontinesCfg,
  FinanceModules.lending: _lendingCfg,
  FinanceModules.investments: _investmentsCfg,
  FinanceModules.insurance: _insuranceCfg,
  FinanceModules.financing: _financingCfg,
  FinanceModules.intelligence: _intelligenceCfg,
};

const Map<String, dynamic> _fundDoc = {
  'id': 'f1',
  'name': 'Money market',
  'assetClass': 'money_market',
  'currency': 'XAF',
  'minInvestment': 5000,
  'fees': {'subscriptionPercent': 2},
  'navPerUnit': 1000,
  'termsVersion': 3,
  'status': 'open',
  'published': true,
};
const Map<String, dynamic> _productDoc = {
  'id': 'p1',
  'name': 'Health',
  'partnerName': 'Insurer',
  'category': 'health',
  'currency': 'XAF',
  'termMonths': 12,
  'termsVersion': 1,
  'status': 'open',
  'published': true,
};

/// A NEW request of [module] and how to see that it was made.
class _Gate {
  const _Gate(this.module, this.what, {this.region = _home, this.seed, required this.run, required this.made});

  final String module;
  final String what;

  /// Where the switch is read: the customer's region for a new request, the
  /// record's own for an action on one.
  final String region;
  final Future<void> Function()? seed;
  final Future<Object?> Function() run;
  final Future<bool> Function() made;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(FakeFirebaseFirestore.new);

  late FakeFirebaseFirestore real;
  late _Db db;

  Future<Map<String, dynamic>> read(String path) async {
    await pumpEventQueue();
    return (await real.doc(path).get()).data() ?? const {};
  }

  Future<bool> exists(String path) async => (await read(path)).isNotEmpty;
  Future<int> count(String collection) async => (await real.collection(collection).get()).docs.length;
  Future<int> balance(String account) async => FinanceSummary.intOf((await read('financial_accounts/$account'))['balance']);

  Future<void> account(String id, int balance, [Map<String, dynamic> extra = const {}]) =>
      real.doc('financial_accounts/$id').set({'id': id, 'currency': 'XAF', 'status': 'active', 'balance': balance, ...extra});
  Future<void> wallet(String uid, int balance) => account('wallet_${uid}_XAF', balance, {'userId': uid, 'kind': 'wallet'});

  /// The module's settings in [region], as the admin saved them.
  Future<void> configure(String region, String module, [Map<String, dynamic>? config]) =>
      real.doc('finance_settings/${region}_$module').set({...?config ?? _configs[module], 'regionId': region, 'module': module});

  /// The admin switches [module] off in [region] (Admin > Spideli Finance >
  /// Settings > Modules by region), with [message] or none.
  Future<void> switchOff(String region, String module, {String? message}) => real.doc('finance_settings/${region}_$module').set({
        'enabled': false,
        'disabledMessage': message ?? '',
        'serviceChangedAt': Timestamp.now(),
        'serviceChangedBy': 'admin:1',
      }, SetOptions(merge: true));

  Future<void> switchOn(String region, String module) =>
      real.doc('finance_settings/${region}_$module').set({'enabled': true, 'serviceChangedAt': Timestamp.now(), 'serviceChangedBy': 'admin:1'}, SetOptions(merge: true));

  /// Every module off, in every region.
  Future<void> allOff() async {
    for (final region in [_home, _other]) {
      for (final m in FinanceModules.all) {
        await switchOff(region, m);
      }
    }
  }

  /// The Loan Centre loan l1 as the admin published it, with its copy.
  Future<void> publish(String status, {String region = _home}) async {
    await real.doc('loan_applications/l1').set(_centreLoan(status, region: region));
    final Timestamp at = Timestamp.fromDate(DateTime(2026, 12, 1));
    await real.doc('loan_offers/l1').set({
      'loanId': 'l1', 'visibility': 'public', 'groupId': '', 'status': status, 'scoreBand': 'good', 'votingEndsAt': null, 'amount': 100000, //
      'currency': 'XAF', 'durationMonths': 3, 'repaymentFrequency': 'monthly', 'interestPercent': 0, 'purpose': 'business', 'fundedAmount': 0,
      'createdAt': Timestamp.fromDate(DateTime(2026, 11, 20)), 'publishedAt': at, 'updatedAt': at, 'regionId': region,
    });
  }

  /// [uid] signed in, for every service.
  void signIn(String uid) {
    FinanceService.debugUid = uid;
    FinanceGroupService.debugUid = uid;
    FinanceLendingService.debugUid = uid;
    TransactionGuard.uid = () => uid;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    real = FakeFirebaseFirestore();
    db = _Db(real);
    FireStoreUtils.fireStore = real;
    FinanceRegion.uidSource = () => _me;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    signIn(_me);
    FinanceService.debugDb = db;
    FinancePaymentService.debugDb = db;
    FinancePaymentService.onScreen.clear();
    FinanceDirect.debugDb = db;
    FinanceGroupService.debugDb = db;
    FinancePeople.debugDb = db;
    FinancePeople.reset();
    FinanceLendingService.debugDb = db;
    FinanceLendingService.debugPushed = (type, to, values) {};
    FinanceLendingService.resetKept();
    FinancePocketService.debugDb = db;
    FinanceMainWalletService.debugDb = db;
    FinanceTopupService.debugDb = db;
    FinanceTransferService.debugDb = db;
    FinanceCardService.debugDb = db;
    FinanceInvestmentService.debugDb = db;
    FinanceInsuranceService.debugDb = db;
    FinanceFinancingService.debugDb = db;
    FinanceIntelService.debugDb = db;
    await real.doc('users/$_me').set({'id': _me, 'firstName': 'Awa', 'lastName': 'Ndiaye', 'email': 'awa@example.com', 'regionIds': [_home], 'wallet_amount': 5000});
    Constant.userModel = UserModel(id: _me, regionIds: [_home]);
    await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
    for (final (id, name) in [(_home, 'Yaounde'), (_other, 'Douala')]) {
      await real.doc('regions/$id').set({'id': id, 'name': name, 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
    }
    await RegionService.ensureLoaded(force: true);
    await FinanceRegion.choose(_home);
    for (final region in [_home, _other]) {
      for (final m in FinanceModules.all) {
        await configure(region, m);
      }
    }
    await account('platform_XAF', 0, {'kind': 'platform'});
  });

  tearDown(() {
    FinanceService.debugUid = null;
    FinanceService.debugDb = null;
    FinancePaymentService.debugDb = null;
    FinanceDirect.debugDb = null;
    FinanceGroupService.debugDb = null;
    FinanceGroupService.debugUid = null;
    FinancePeople.debugDb = null;
    FinancePeople.reset();
    FinanceLendingService.debugDb = null;
    FinanceLendingService.debugUid = null;
    FinanceLendingService.debugPushed = null;
    FinanceLendingService.resetKept();
    FinancePocketService.debugDb = null;
    FinanceMainWalletService.debugDb = null;
    FinanceTopupService.debugDb = null;
    FinanceTransferService.debugDb = null;
    FinanceCardService.debugDb = null;
    FinanceInvestmentService.debugDb = null;
    FinanceInsuranceService.debugDb = null;
    FinanceFinancingService.debugDb = null;
    FinanceIntelService.debugDb = null;
    TransactionGuard.reset();
    Constant.userModel = null;
  });

  group('the state of a module (pure)', () {
    test('off only when `enabled` is false; missing, true or anything else is on', () {
      expect(FinanceServiceState.of(null), FinanceServiceState.on);
      expect(FinanceServiceState.of(const {}), FinanceServiceState.on);
      expect(FinanceServiceState.of(const {'enabled': true}), FinanceServiceState.on);
      expect(FinanceServiceState.of(const {'enabled': 'false'}), FinanceServiceState.on);
      expect(FinanceServiceState.of(const {'enabled': 0}), FinanceServiceState.on);
      expect(FinanceServiceState.of(const {'enabled': null, 'disabledMessage': 'Closed'}), FinanceServiceState.on);
      final s = FinanceServiceState.of(const {'enabled': false});
      expect((s.off, s.message), (true, null));
    });

    test("the admin's text as written (trimmed); blank or not text: the standard one; 300 characters at most", () {
      expect(FinanceServiceState.of(const {'enabled': false, 'disabledMessage': '  Back on 15 January  '}).message, 'Back on 15 January');
      expect(FinanceServiceState.of(const {'enabled': false, 'disabledMessage': '   '}).message, isNull);
      expect(FinanceServiceState.of(const {'enabled': false, 'disabledMessage': 42}).message, isNull);
      expect(FinanceServiceState.of(const {'enabled': false, 'disabledMessage': '<b>Fermé</b> & bientôt'}).message, '<b>Fermé</b> & bientôt', reason: 'plain text, never read as markup');
      final String long = 'é' * 299 + '😀😀';
      final String? kept = FinanceServiceState.of({'enabled': false, 'disabledMessage': long}).message;
      expect(kept!.runes.length, FinanceServiceState.messageMax);
      expect(kept, 'é' * 299 + '😀', reason: 'cut between characters, never inside one');
      expect(FinanceServiceState.of(const {'enabled': false, 'disabledMessage': 'A'}), const FinanceServiceState.switchedOff('A'));
    });

    test('the refusal says the standard text, translated; the admin text never is', () {
      expect(FinanceErrors.messageKey('service_off'), _standard);
      const standard = FinanceException('service_off', {'module': FinanceModules.tontines});
      const own = FinanceException('service_off', {'module': FinanceModules.tontines, 'message': _admin});
      expect((standard.serviceOffText, standard.adminMessage), (_standard, null));
      expect((own.serviceOffText, own.adminMessage), (_admin, _admin));
      _inLanguage('fr', () {
        expect(standard.serviceOffText, _fr);
        expect(own.serviceOffText, _admin);
      });
      _inLanguage('ar', () {
        expect(standard.serviceOffText, _ar);
        expect(own.serviceOffText, _admin);
      });
      expect(const FinanceException('state_changed', {'message': 'x'}).serviceOffText, isNull);
      expect(FinanceException.serviceOffOf(StateError('x')), isNull);
    });

    test('KYC: only what the reviewer asked for stays open (as the rules let it through)', () {
      expect(KycStatus.reviewerAsked(KycStatus.additionalInfo), isTrue);
      for (final s in [KycStatus.draft, KycStatus.rejected, KycStatus.submitted, KycStatus.underReview, KycStatus.approved, null]) {
        expect(KycStatus.reviewerAsked(s), isFalse, reason: '$s');
      }
    });
  });

  group('reading the switch', () {
    test("the customer's region, or a record's own; another region's switch changes nothing", () async {
      expect(await FinanceRegion.serviceState(FinanceModules.tontines), FinanceServiceState.on, reason: 'no field: on');
      await switchOff(_other, FinanceModules.tontines, message: _admin);
      expect(await FinanceRegion.serviceState(FinanceModules.tontines), FinanceServiceState.on);
      expect(await FinanceRegion.serviceState(FinanceModules.tontines, regionId: _other), const FinanceServiceState.switchedOff(_admin));
      await FinanceRegion.requireOn(FinanceModules.tontines);
      await expectLater(FinanceRegion.requireOn(FinanceModules.tontines, regionId: _other), _off(FinanceModules.tontines, message: _admin));
      await switchOn(_other, FinanceModules.tontines);
      await FinanceRegion.requireOn(FinanceModules.tontines, regionId: _other);
    });

    test('no settings document: on (the module says "not available yet" itself)', () async {
      await real.doc('finance_settings/${_home}_${FinanceModules.cards}').delete();
      expect(await FinanceRegion.serviceState(FinanceModules.cards), FinanceServiceState.on);
      await FinanceRegion.requireOn(FinanceModules.cards);
    });

    test('a request paid by a gateway into the wallet first needs the wallet on too, and says its words', () async {
      await switchOff(_home, FinanceModules.wallet, message: 'Wallet closed today');
      await FinanceRegion.requireOn(FinanceModules.transfers);
      await expectLater(FinanceRegion.requireOn(FinanceModules.transfers, viaWallet: true), _off(FinanceModules.wallet, message: 'Wallet closed today'));
      await switchOff(_home, FinanceModules.transfers);
      await expectLater(FinanceRegion.requireOn(FinanceModules.transfers, viaWallet: true), _off(FinanceModules.transfers), reason: 'its own switch first');
    });

    test('a settings document that cannot be read: the usual error, never "off"; the screens say nothing', () async {
      FireStoreUtils.fireStore = _NoSettings(real);
      await expectLater(FinanceRegion.requireOn(FinanceModules.tontines), throwsA(isA<FirebaseException>()));
      expect(await FinanceRegion.service(FinanceModules.tontines).first, FinanceServiceState.on);
    });

    test('live while a dashboard is open: the next read shows the change, and only to the app session', () async {
      FinanceRegion.retain();
      addTearDown(FinanceRegion.release);
      final seen = <FinanceServiceState>[];
      final every = <Map<String, FinanceServiceState>>[];
      final a = FinanceRegion.service(FinanceModules.tontines).listen(seen.add);
      final b = FinanceRegion.services().listen(every.add);
      addTearDown(a.cancel);
      addTearDown(b.cancel);
      await pumpEventQueue();
      expect(seen.last, FinanceServiceState.on);
      expect(every.last.keys, unorderedEquals(FinanceModules.all));
      expect(every.last.values.every((s) => !s.off), isTrue);

      await switchOff(_home, FinanceModules.tontines, message: _admin);
      await pumpEventQueue();
      expect(seen.last, const FinanceServiceState.switchedOff(_admin));
      expect(every.last[FinanceModules.tontines], const FinanceServiceState.switchedOff(_admin));
      expect(every.last[FinanceModules.savings], FinanceServiceState.on);

      await switchOn(_home, FinanceModules.tontines);
      await pumpEventQueue();
      expect(seen.last, FinanceServiceState.on, reason: 'back on: nothing to do');
    });

    test("a dashboard open: the device's older copy never hides what the server just said (switched off since)", () async {
      final String docId = FinanceRegionRules.settingsId(_home, FinanceModules.tontines);
      await switchOff(_home, FinanceModules.tontines, message: _admin);
      // The device still holds the settings as they were: on.
      FireStoreUtils.fireStore = _StaleCopy(real, docId, {..._configs[FinanceModules.tontines]!, 'regionId': _home, 'module': FinanceModules.tontines, 'enabled': true});
      FinanceRegion.retain();
      addTearDown(FinanceRegion.release);
      int told = 0;
      final sub = FinanceRegion.changes.listen((_) => told++);
      addTearDown(sub.cancel);

      await expectLater(FinanceRegion.requireOn(FinanceModules.tontines), _off(FinanceModules.tontines, message: _admin));
      await pumpEventQueue();
      expect(told, 1, reason: 'whoever read the older copy meanwhile reads again');
      expect(await FinanceRegion.serviceState(FinanceModules.tontines), const FinanceServiceState.switchedOff(_admin), reason: 'kept: the next read does not go back to the copy');
    });
  });

  // F36 review: the invitee cannot read the tontine, whose region the rules
  // ask; the invitation names it.
  group("joining a tontine: the switch of the tontine's region, as the invitation names it", () {
    Map<String, dynamic> tontine({String? region}) => {
          'id': 't1', 'name': 'Family', 'currency': 'XAF', 'contributionAmount': 1000, 'frequency': 'monthly', 'membersLimit': 4, //
          'payoutOrderMethod': 'fixed', 'status': 'forming', 'type': 'group', 'adminIds': ['a'], 'memberIds': ['a'], 'currentCycle': 0,
          'createdBy': 'a', 'regionId': ?region, 'startDate': Timestamp.fromDate(DateTime(2027, 1, 10)),
        };

    /// My invitation to t1 (the tontine itself is not readable: not stored here).
    Future<void> invited({String? region}) => real.doc('tontine_members/t1_$_me').set({
          'id': 't1_$_me', 'tontineId': 't1', 'userId': _me, 'status': 'invited', 'role': 'member', 'contributionAmount': 1000, 'regionId': ?region, //
        });

    test('an invitation carries the tontine\'s region (also when sent again); a tontine without one gives none', () {
      final Tontine t = Tontine.fromMap(tontine(region: _other), _d);
      for (final again in [false, true]) {
        final w = TontineWrites.invite(t: t, inviterUid: 'a', inviterName: 'Awa', inviteeUid: _me, inviteeName: 'Me', inviteeEmail: 'me@example.com', again: again).single;
        expect(w.data['regionId'], _other, reason: again ? 'invited again' : 'invited');
      }
      expect(TontineWrites.inviteTerms(t)['regionId'], _other, reason: 'and every renewal of the terms (F32)');
      final Tontine none = Tontine.fromMap(tontine(), _d);
      expect(TontineWrites.invite(t: none, inviterUid: 'a', inviterName: 'Awa', inviteeUid: _me, inviteeName: 'Me', inviteeEmail: 'me@example.com').single.data.containsKey('regionId'), isFalse);
    });

    test("refused before anything is written while tontines are off in the tontine's region, though on in mine", () async {
      await invited(region: _other);
      await switchOff(_other, FinanceModules.tontines, message: _admin);
      await expectLater(FinanceGroupService.respondToInvite('t1', true), _off(FinanceModules.tontines, message: _admin));
      expect((await read('tontine_members/t1_$_me'))['status'], 'invited');
    });

    test("never refused for my own region's switch when the tontine's is on", () async {
      await invited(region: _other);
      await switchOff(_home, FinanceModules.tontines);
      expect(await FinanceGroupService.requireJoinOn('t1', await read('tontine_members/t1_$_me')), isTrue);
    });

    test('a refusal by the rules while the switch is on: the tontine is full or has started', () async {
      await invited(region: _other);
      await switchOff(_home, FinanceModules.tontines, message: 'mine');
      final refusing = _RefusedOnce(real);
      FinanceGroupService.debugDb = refusing;
      await expectLater(FinanceGroupService.respondToInvite('t1', true), _reason('invitation_closed'));
      expect(refusing.refused, 1);
    });

    test("switched off in the tontine's region between the check and the join: said so", () async {
      await invited(region: _other);
      final refusing = _RefusedOnce(real)..meanwhile = () => switchOff(_other, FinanceModules.tontines, message: _admin);
      FinanceGroupService.debugDb = refusing;
      await expectLater(FinanceGroupService.respondToInvite('t1', true), _off(FinanceModules.tontines, message: _admin));
    });

    test('an invitation sent before F36 (no region): nothing refused by my own region; a refusal cannot say why', () async {
      await invited();
      await switchOff(_home, FinanceModules.tontines);
      expect(await FinanceGroupService.requireJoinOn('t1', await read('tontine_members/t1_$_me')), isFalse);
      final refusing = _RefusedOnce(real);
      FinanceGroupService.debugDb = refusing;
      await expectLater(FinanceGroupService.respondToInvite('t1', true), _reason('invitation_unavailable'));
      expect(refusing.refused, 1, reason: 'the request was sent: the rules decide');
      expect(FinanceErrors.messageKey('invitation_unavailable'), isNot(FinanceErrors.messageKey('invitation_closed')));
    });

    test('a tontine I may read without a region: no switch applies (as in the rules)', () async {
      await real.doc('tontines/t1').set(tontine());
      await invited();
      await switchOff(_home, FinanceModules.tontines);
      expect(await FinanceGroupService.requireJoinOn('t1', await read('tontine_members/t1_$_me')), isTrue);
      await FinanceGroupService.respondToInvite('t1', true);
      expect((await read('tontine_members/t1_$_me'))['status'], 'active');
    });
  });

  // Every NEW request of the spec's table (section 3.1), as each service makes it.
  final gates = <_Gate>[
    _Gate(
      FinanceModules.wallet,
      'a top-up on the website (F14)',
      run: () => FinanceTopupService.create(id: 'top1', gateway: FinanceGateways.myCoolPay, amount: 5000, currency: 'XAF'),
      made: () => exists('${FinanceTopups.collection}/top1'),
    ),
    _Gate(
      FinanceModules.wallet,
      'a new pocket',
      run: () => FinancePocketService.create(name: 'Rent', currency: 'XAF'),
      made: () async => await count(PocketRules.collection) > 0,
    ),
    _Gate(
      FinanceModules.wallet,
      'money into a pocket',
      seed: () async {
        await wallet(_me, 5000);
        await real.doc('${PocketRules.collection}/p1').set({'id': 'p1', 'userId': _me, 'regionId': _home, 'name': 'Rent', 'status': 'active'});
        await account('pocket_p1', 2000, {'kind': 'pocket', 'userId': _me});
      },
      run: () => FinancePocketService.move(
        pocket: const WalletPocket(id: 'p1', name: 'Rent', regionId: _home, status: 'active', currency: 'XAF', balance: 2000, accountStatus: 'active'),
        direction: PocketDirection.toPocket,
        amount: 1000,
      ),
      made: () async => await count('ledger_transactions') > 0,
    ),
    _Gate(
      FinanceModules.wallet,
      'main wallet to Finance wallet',
      seed: () async {
        await RegionService.setSelectedRegion(_home);
        await wallet(_me, 0);
      },
      run: () => FinanceMainWalletService.move(
        offer: MainWalletOffer(regionId: _home, currency: 'XAF', config: MainWalletConfig.parse(_walletCfg)),
        direction: MainWalletDirection.toFinance,
        amount: 1000,
      ),
      made: () async => await count(MainWalletRules.collection) > 0,
    ),
    _Gate(
      FinanceModules.kyc,
      'a new verification',
      run: () => FinanceService.createApplication(level: 'basic', accountType: 'individual'),
      made: () async => await count('kyc_applications') > 0,
    ),
    _Gate(
      FinanceModules.transfers,
      'a new transfer',
      seed: () => wallet(_me, 50000),
      run: () => FinanceTransferService.send(
        TransferConfig.parse(_transfersCfg)!,
        const TransferDraft(
          channel: 'mobile_money',
          currency: 'XAF',
          amount: 10000,
          fee: 150,
          recipient: {'operator': 'MTN Mobile Money', 'number': '+237699123456'},
          recipientName: 'Binta Fall',
        ),
        const FinanceFunding.wallet(),
      ),
      made: () async => await count('money_transfers') > 0,
    ),
    _Gate(
      FinanceModules.bills,
      'a new bill payment',
      seed: () => wallet(_me, 50000),
      run: () => FinanceTransferService.payBill(
        BillsConfig.parse(_billsCfg)!,
        BillDraft(
          biller: Biller.fromMap(const {'id': 'eneo', 'name': 'ENEO', 'category': 'electricity', 'country': 'CM', 'currency': 'XAF', 'regionId': _home, 'amountType': 'open'})!,
          account: '123456789',
          amount: 5000,
        ),
        const FinanceFunding.wallet(),
      ),
      made: () async => await count('utility_payment_requests') > 0,
    ),
    _Gate(
      FinanceModules.cards,
      'a new card',
      run: () => FinanceCardService.create(label: 'Travel', currency: 'XAF', termsVersion: 1, funding: const FinanceFunding.wallet(), requestKey: 'c1'),
      made: () => exists('virtual_cards/c1'),
    ),
    _Gate(
      FinanceModules.savings,
      'a new goal',
      run: () => FinanceGroupService.createGoal(name: 'School', purpose: 'education', description: '', targetAmount: 100000, currency: 'XAF'),
      made: () async => await count('savings_goals') > 0,
    ),
    _Gate(
      FinanceModules.savings,
      "joining a goal (the goal's region)",
      region: _other,
      seed: () => real.doc('savings_goals/g1').set({
        'id': 'g1', 'ownerId': 'b', 'name': 'Trip', 'purpose': 'education', 'currency': 'XAF', 'targetAmount': 100000, 'savedAmount': 0, //
        'status': 'active', 'memberIds': ['b'], 'invitedIds': [_me], 'regionId': _other,
      }),
      run: () => FinanceGroupService.respondToGoalInvite('g1', true),
      made: () async => List<String>.from((await read('savings_goals/g1'))['memberIds'] as List).contains(_me),
    ),
    _Gate(
      FinanceModules.tontines,
      'a new tontine',
      run: () => FinanceGroupService.createTontine(
        name: 'Family',
        description: '',
        rules: '',
        contributionAmount: 5000,
        currency: 'XAF',
        frequency: 'monthly',
        membersLimit: 3,
        payoutOrderMethod: 'fixed',
        startDate: DateTime(2027, 1, 10),
      ),
      made: () async => await count('tontines') > 0,
    ),
    _Gate(
      FinanceModules.tontines,
      "joining a tontine (the tontine's region)",
      region: _other,
      seed: () async {
        await real.doc('tontines/t1').set({
          'id': 't1', 'name': 'Family', 'currency': 'XAF', 'contributionAmount': 1000, 'frequency': 'monthly', 'membersLimit': 4, 'payoutOrderMethod': 'fixed', //
          'status': 'forming', 'type': 'group', 'adminIds': ['a'], 'memberIds': ['a'], 'currentCycle': 0, 'createdBy': 'a', 'regionId': _other,
          'startDate': Timestamp.fromDate(DateTime(2027, 1, 10)),
        });
        await real.doc('tontine_members/t1_$_me').set({'id': 't1_$_me', 'tontineId': 't1', 'userId': _me, 'status': 'invited', 'role': 'member', 'contributionAmount': 1000});
      },
      run: () => FinanceGroupService.respondToInvite('t1', true),
      made: () async => (await read('tontine_members/t1_$_me'))['status'] == 'active',
    ),
    _Gate(
      FinanceModules.lending,
      'a new loan request',
      run: () => FinanceLendingService.apply(
        loanId: 'n1',
        config: LendingConfig.parse(_lendingCfg)!,
        amount: 50000,
        currency: 'XAF',
        purpose: 'business',
        durationMonths: 3,
        repaymentFrequency: 'monthly',
        description: 'Stock',
        visibility: 'public',
        // F41: the Loan Centre always asks for a guarantor.
        guarantorUserId: 'g',
      ),
      made: () => exists('loan_applications/n1'),
    ),
    _Gate(
      FinanceModules.lending,
      "lending in a loan (the loan's region)",
      region: _other,
      seed: () async {
        await publish('funding', region: _other);
        await wallet(_me, 200000);
      },
      run: () => FinanceLendingService.fund('l1', 40000, const FinanceFunding.wallet(), 'k1', currency: 'XAF', regionId: _other),
      made: () async => await count('loan_fundings') > 0,
    ),
    _Gate(
      FinanceModules.investments,
      'a new subscription',
      seed: () async {
        await real.doc('investment_funds/f1').set(_fundDoc);
        await wallet(_me, 50000);
      },
      run: () => FinanceInvestmentService.subscribe(
        fund: Fund.fromMap(_fundDoc, _d),
        amount: 10000,
        termsVersion: 3,
        signatureName: 'Awa Ndiaye',
        funding: const FinanceFunding.wallet(),
        requestKey: 's1',
      ),
      made: () => exists('investment_subscriptions/s1'),
    ),
    _Gate(
      FinanceModules.insurance,
      'a new quote',
      seed: () => real.doc('insurance_products/p1').set(_productDoc),
      run: () => FinanceInsuranceService.requestQuote(
        product: InsuranceProduct.fromMap(_productDoc),
        answers: const {},
        frequency: 'annual',
        coverStart: DateTime(2027, 1, 1),
        requestKey: 'q1',
      ),
      made: () => exists('insurance_quotes/q1'),
    ),
    _Gate(
      FinanceModules.financing,
      'a new application',
      seed: () => real.doc('financing_projects/p1').set({'id': 'p1', 'ownerId': _me, 'name': 'Agro CM'}),
      run: () => FinanceFinancingService.createApplication('a1', {
        'projectId': 'p1',
        'financingType': 'loan',
        'amount': 5000000,
        'currency': 'XAF',
        'durationMonths': 24,
        'useOfFunds': 'A second press line.',
      }),
      made: () => exists('financing_applications/a1'),
    ),
    _Gate(
      FinanceModules.intelligence,
      'watching a security (the whole service)',
      run: () => FinanceIntelService.setWatched('sec1', true),
      made: () => exists('investor_watchlists/$_me'),
    ),
  ];

  for (final g in gates) {
    group('${g.module}: ${g.what}', () {
      test('refused while off, with the standard text; nothing written', () async {
        await g.seed?.call();
        await switchOff(g.region, g.module);
        await expectLater(g.run(), _off(g.module));
        expect(await g.made(), isFalse);
      });

      test("refused with the admin's text as written, whatever the app's language", () async {
        await g.seed?.call();
        await switchOff(g.region, g.module, message: '  $_admin ');
        final Object? e = await _failure(g.run);
        expect(e, isA<FinanceException>().having((e) => e.reason, 'reason', 'service_off'));
        for (final language in ['en', 'fr', 'ar']) {
          _inLanguage(language, () => expect(FinanceException.serviceOffOf(e), _admin));
        }
        expect(await g.made(), isFalse);
      });

      for (final (String state, Future<void> Function() setSwitch) in [
        ('switched on', () => switchOn(g.region, g.module)),
        ('the switch never set (no field)', () async {}),
        ('off in another region only', () => switchOff(_otherThan(g.region), g.module, message: _admin)),
      ]) {
        test('goes through when $state', () async {
          await g.seed?.call();
          await setSwitch();
          expect(await _failure(g.run), isNull);
          expect(await g.made(), isTrue);
        });
      }
    });
  }

  group('what keeps running is never refused, every module off everywhere', () {
    test('withdrawing the Finance wallet', () async {
      await wallet(_me, 5000);
      await allOff();
      final r = await FinanceWalletService.withdraw(
        config: WalletConfig.parse(_walletCfg)!,
        currency: 'XAF',
        amount: 1000,
        destination: const {'method': 'mobile_money', 'operator': 'MTN Mobile Money', 'number': '+237699000000'},
      );
      expect(r['status'], 'pending');
      expect(await balance('wallet_${_me}_XAF'), 4000);
    });

    test("money out of a pocket, back to the wallet (in the pocket's region too)", () async {
      await wallet(_me, 0);
      await real.doc('${PocketRules.collection}/p1').set({'id': 'p1', 'userId': _me, 'regionId': _home, 'name': 'Rent', 'status': 'active'});
      await account('pocket_p1', 2000, {'kind': 'pocket', 'userId': _me});
      await allOff();
      final r = await FinancePocketService.move(
        pocket: const WalletPocket(id: 'p1', name: 'Rent', regionId: _home, status: 'active', currency: 'XAF', balance: 2000, accountStatus: 'active'),
        direction: PocketDirection.toWallet,
        amount: 500,
      );
      expect(r['status'], 'succeeded');
      expect((await balance('pocket_p1'), await balance('wallet_${_me}_XAF')), (1500, 500));
    });

    test('a gateway payment already taken goes to the wallet (the fallback never asks the switch)', () async {
      await allOff();
      await FinanceWalletService.depositGateway(funding: const FinanceFunding.gateway('stripe', 'pi_7'), currency: 'XAF', amount: 700, regionId: _home);
      expect(await balance('wallet_${_me}_XAF'), 700);
    });

    test('repaying a loan; lending in it is refused meanwhile', () async {
      for (final u in ['b', 'x', 'y']) {
        await real.doc('users/$u').set({'id': u, 'firstName': u});
        await wallet(u, 200000);
      }
      await publish('funding');
      signIn('x');
      await FinanceLendingService.fund('l1', 100000, const FinanceFunding.wallet(), 'k1', currency: 'XAF', regionId: _home);
      signIn('b');
      await FinanceLendingService.acceptAgreement('l1', 1);
      expect((await read('loan_applications/l1'))['status'], 'active');

      await allOff();
      final int owed = (await read('loan_applications/l1'))['outstandingAmount'] as int;
      await FinanceLendingService.repay('l1', owed, const FinanceFunding.wallet(), 'r1');
      expect((await read('loan_applications/l1'))['status'], 'repaid');
    });

    test('paying a guarantor back (F35)', () async {
      signIn('b');
      await real.doc('users/b').set({'id': 'b', 'firstName': 'Awa', 'lastName': 'Ndiaye'});
      await real.doc('loan_guarantor_debts/l1').set({
        'id': 'l1', 'loanId': 'l1', 'borrowerId': 'b', 'guarantorId': 'g', 'regionId': _home, 'currency': 'XAF', 'amount': 1100, 'repaidAmount': 0, //
        'status': 'owed', 'lastTxId': 'tx_admin_1', 'lastChargedAt': Timestamp.fromDate(DateTime(2026, 11, 27, 6)),
        'createdAt': Timestamp.fromDate(DateTime(2026, 11, 27, 6)), 'updatedAt': Timestamp.fromDate(DateTime(2026, 11, 27, 6)),
      });
      await wallet('b', 5000);
      await wallet('g', 100);
      await allOff();
      final r = await FinanceLendingService.reimburseGuarantor('l1', 600);
      expect(r['status'], 'succeeded');
      expect((await balance('wallet_b_XAF'), await balance('wallet_g_XAF')), (4400, 700));
    });

    test('paying a tontine contribution', () async {
      signIn('e');
      addTearDown(() => FinanceRequestKeys.done('tontine.contribute:e/t1_2'));
      await real.doc('tontines/t1').set({
        'id': 't1', 'name': 'Family', 'currency': 'XAF', 'contributionAmount': 3000, 'potAmount': 9000, 'durationCycles': 3, 'frequency': 'monthly', //
        'membersLimit': 6, 'payoutOrderMethod': 'fixed', 'status': 'active', 'currentCycle': 2, 'adminIds': ['a'], 'memberIds': ['a', 'b', 'c', 'd', 'e'],
        'createdBy': 'a', 'regionId': _home, 'commissionPercent': 5, 'startDate': Timestamp.fromDate(DateTime(2026, 12, 10)),
      });
      for (final (i, uid) in ['a', 'b', 'c', 'd', 'e'].indexed) {
        await real.doc('tontine_members/t1_$uid').set({'id': 't1_$uid', 'tontineId': 't1', 'userId': uid, 'status': 'active', 'payoutPosition': i + 1});
      }
      await account('tontine_t1', 0, {'kind': 'tontine_pot', 'refId': 't1'});
      await real.doc('tontine_cycles/t1_2').set({
        'id': 't1_2', 'tontineId': 't1', 'number': 2, 'beneficiaryUserId': 'b', 'beneficiaryUserIds': ['b', 'c'], //
        'expectedAmount': 15000, 'collectedAmount': 12000, 'currency': 'XAF', 'status': 'collecting',
      });
      await wallet('e', 5000);
      await allOff();
      expect((await FinanceGroupService.contributeToTontine('t1', 't1_2', const FinanceFunding.wallet()))['status'], 'succeeded');
      expect(await balance('wallet_e_XAF'), lessThan(5000));
      expect((await read('tontine_cycles/t1_2'))['status'], 'payout_pending');
    });

    test('declining a tontine invitation', () async {
      await real.doc('tontines/t1').set({'id': 't1', 'name': 'Family', 'status': 'forming', 'regionId': _home, 'memberIds': ['a'], 'adminIds': ['a'], 'createdBy': 'a'});
      await real.doc('tontine_members/t1_$_me').set({'id': 't1_$_me', 'tontineId': 't1', 'userId': _me, 'status': 'invited', 'role': 'member'});
      await allOff();
      await FinanceGroupService.respondToInvite('t1', false);
      expect((await read('tontine_members/t1_$_me'))['status'], 'declined');
    });

    test('withdrawing an interest shared with a project, and hiding a project (sharing one is refused)', () async {
      // The same customer (their chosen region stays on the model), named.
      Constant.userModel!
        ..firstName = 'Awa'
        ..lastName = 'Ndiaye'
        ..email = 'awa@example.com';
      for (final id in ['o1', 'o2']) {
        await real.doc('investment_opportunities/$id').set({'id': id, 'title': 'Agro CM', 'currency': 'XAF', 'status': 'open', 'published': true});
      }
      await FinanceIntelService.respond('o1', true, message: 'Call me');
      final shared = await read('opportunity_interests/o1_$_me');
      expect((shared['interested'], shared['name'], shared['email']), (true, 'Awa Ndiaye', 'awa@example.com'));

      await allOff();
      await expectLater(FinanceIntelService.respond('o2', true), _off(FinanceModules.intelligence));
      expect(await exists('opportunity_interests/o2_$_me'), isFalse);
      // What the customer gave is theirs to take back: the name and email go.
      await FinanceIntelService.respond('o1', false);
      final withdrawn = await read('opportunity_interests/o1_$_me');
      expect(withdrawn['interested'], isFalse);
      expect(withdrawn.keys, isNot(anyOf(contains('name'), contains('email'))));
      await FinanceIntelService.respond('o2', false);
      expect((await read('opportunity_interests/o2_$_me'))['interested'], isFalse);
    });

    test('declining an invitation that names the tontine\'s region (F36)', () async {
      await real.doc('tontine_members/t1_$_me').set({'id': 't1_$_me', 'tontineId': 't1', 'userId': _me, 'status': 'invited', 'role': 'member', 'regionId': _other});
      await allOff();
      await FinanceGroupService.respondToInvite('t1', false);
      expect((await read('tontine_members/t1_$_me'))['status'], 'declined');
    });

    test('redeeming investment units', () async {
      await allOff();
      final r = await FinanceInvestmentService.redeem(
        holding: Holding.fromMap(const {'fundId': 'f1', 'fundName': 'Money market', 'currency': 'XAF', 'units': 10, 'redeemableUnits': 10, 'redeemableValue': 10000}, _d),
        fund: Fund.fromMap(_fundDoc, _d),
        full: true,
        destination: const {'method': 'wallet'},
        requestKey: 'r1',
      );
      expect(r['status'], 'submitted');
      expect(await exists('investment_redemptions/r1'), isTrue);
    });

    // Neither the spec's table nor the security rules list these: the app
    // lets them through too (§6.2 of the report).
    test('inviting someone to a savings goal (joining it is refused)', () async {
      await real.doc('savings_goals/g2').set({
        'id': 'g2', 'ownerId': _me, 'name': 'Trip', 'purpose': 'education', 'currency': 'XAF', 'targetAmount': 100000, 'savedAmount': 0, //
        'status': 'active', 'memberIds': [_me], 'invitedIds': <String>[], 'regionId': _home,
      });
      await real.doc('users/friend').set({'id': 'friend', 'firstName': 'Binta', 'lastName': 'Fall', 'email': 'friend@example.com', 'role': 'customer'});
      await allOff();
      await FinanceGroupService.inviteToGoal('g2', 'friend@example.com');
      expect((await read('savings_goals/g2'))['invitedIds'], contains('friend'));
    });

    test('a financing project, new or edited (a new application is refused)', () async {
      const fields = {'name': 'Agro CM', 'sector': 'agriculture', 'stage': 'growth', 'country': 'Cameroon', 'city': 'Douala', 'description': 'Cassava.', 'employees': 12};
      await allOff();
      await FinanceFinancingService.saveProject('p9', fields, isNew: true);
      expect((await read('financing_projects/p9'))['ownerId'], _me);
      await FinanceFinancingService.saveProject('p9', {...fields, 'employees': 14}, isNew: false);
      expect((await read('financing_projects/p9'))['employees'], 14);
    });
  });

  group('a gateway payment taken when the switch went off ends in the wallet', () {
    const card = FinanceFunding.gateway('stripe', 'pi_1');

    test("someone who left during the spinner is told so too, in the admin's words, never \"Money sent\"", () {
      const kept = {'status': 'succeeded', 'kept': true, 'reference': 'stripe_pi_1', 'instructions': '$_admin\nThe money is now in your Spideli Finance wallet.'};
      expect(FinancePaySheet.doneWords(kept, payout: false, doneTitle: 'Money sent'), ('$_admin\nThe money is now in your Spideli Finance wallet.', true), reason: 'as written: never through .tr');
      // Kept with nothing to say: the payment was received, the operation was not done.
      expect(FinancePaySheet.doneWords(const {'status': 'succeeded', 'kept': true}, payout: false, doneTitle: 'Money sent'), ('Payment received', false));
      // Nothing kept: as before.
      expect(FinancePaySheet.doneWords(const {'status': 'succeeded'}, payout: false, doneTitle: 'Money sent'), ('Money sent', false));
      expect(FinancePaySheet.doneWords(const {'status': 'succeeded', 'instructions': 'Dial *126#'}, payout: false), ('Payment received', false));
      expect(FinancePaySheet.doneWords(const {'status': 'pending'}, payout: true), ('Request sent', false));
    });

    test("the pay sheet's record: kept in the wallet, said with the service's words", () async {
      await wallet(_me, 1000);
      await switchOff(_home, FinanceModules.transfers, message: _admin);
      await switchOff(_home, FinanceModules.wallet);
      final r = await FinancePaymentService.recordCharged(
        funding: card,
        amount: 500,
        currency: 'XAF',
        before: (regionId: _home, walletId: 'wallet_${_me}_XAF', walletExists: true),
        // The operation refuses: the admin switched transfers off meanwhile.
        submit: () async {
          await FinanceRegion.requireOn(FinanceModules.transfers);
          return {'status': 'processing'};
        },
      );
      expect((r['status'], r['kept']), ('succeeded', true));
      expect(r['instructions'], '$_admin\nThe money is now in your Spideli Finance wallet.');
      expect(await balance('wallet_${_me}_XAF'), 1500);
      final op = await read('wallet_operations/stripe_pi_1');
      expect((op['userId'], op['amount'], op['regionId']), (_me, 500, _home));
      expect(TransactionGuard.pending, isEmpty);
    });

    test('a card whose fee a gateway paid: refused, the fee is in the wallet, no card', () async {
      await configure(_home, FinanceModules.cards, {..._cardsCfg, 'issuanceFee': {'XAF': 1000}});
      await switchOff(_home, FinanceModules.cards);
      await expectLater(
        FinanceCardService.create(label: 'Travel', currency: 'XAF', termsVersion: 1, funding: const FinanceFunding.gateway('stripe', 'pi_9'), requestKey: 'c9'),
        _off(FinanceModules.cards),
      );
      expect(await balance('wallet_${_me}_XAF'), 1000);
      expect(await exists('wallet_operations/stripe_pi_9'), isTrue);
      expect(await exists('virtual_cards/c9'), isFalse);
    });

    test("lending paid by a gateway: kept in the lender's wallet, no funding", () async {
      await publish('funding');
      await switchOff(_home, FinanceModules.lending, message: _admin);
      final r = await FinanceLendingService.fund('l1', 40000, const FinanceFunding.gateway('stripe', 'pi_5'), 'k5', currency: 'XAF', regionId: _home);
      expect((r['status'], r['kept']), ('succeeded', true));
      expect(r['instructions'], startsWith(_admin));
      expect(await balance('wallet_${_me}_XAF'), 40000);
      expect(await count('loan_fundings'), 0);
    });

    test('a wallet top-up already made goes on: no new one while off', () async {
      await switchOff(_home, FinanceModules.wallet);
      await expectLater(FinanceTopupService.create(id: 'top2', gateway: FinanceGateways.myCoolPay, amount: 5000, currency: 'XAF'), _off(FinanceModules.wallet));
      expect(await count(FinanceTopups.collection), 0);
    });
  });

  group('KYC: documents and sending, in the application\'s region', () {
    Future<void> draft(String region) => real.doc('kyc_applications/k1').set({
          'id': 'k1', 'userId': _me, 'level': 'basic', 'accountType': 'individual', 'status': 'draft', 'regionId': region, 'revision': 1, //
        });

    test('a new document and sending it are refused while KYC is off there, before any upload', () async {
      await draft(_other);
      await switchOff(_other, FinanceModules.kyc);
      // The file is never read nor uploaded: the refusal comes first.
      await expectLater(
        FinanceService.uploadDocument(applicationId: 'k1', type: 'national_id', side: 'front', file: File('/no/such/photo.jpg')),
        _off(FinanceModules.kyc),
      );
      expect(await count('kyc_documents'), 0);
      await expectLater(FinanceService.submit('k1'), _off(FinanceModules.kyc));
      expect((await read('kyc_applications/k1'))['status'], 'draft');
      expect(await count('kyc_reviews'), 0);
    });

    test("KYC off in the customer's region only: the application's own goes on", () async {
      await draft(_other);
      await switchOff(_home, FinanceModules.kyc);
      // Past the switch: refused only because a document is missing.
      await expectLater(FinanceService.submit('k1'), throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', isNot('service_off'))));
    });

    test('an application already sent goes on to its end', () async {
      await real.doc('kyc_applications/k1').set({'id': 'k1', 'userId': _me, 'status': 'submitted', 'regionId': _home});
      await switchOff(_home, FinanceModules.kyc);
      await FinanceService.submit('k1');
    });

    test('the documents the reviewer asked for, and sending them back, stay open while KYC is off', () async {
      await real.doc('kyc_applications/k1').set({
        'id': 'k1', 'userId': _me, 'level': 'basic', 'accountType': 'individual', 'status': KycStatus.additionalInfo, 'regionId': _other, 'revision': 2, //
      });
      await allOff();
      // Past the switch: the photo itself is what is missing here.
      Object? e = await _failure(() => FinanceService.uploadDocument(applicationId: 'k1', type: 'national_id', side: 'front', file: File('/no/such/photo.jpg')));
      expect(e, isNotNull);
      expect(FinanceException.serviceOffOf(e), isNull, reason: '$e');
      // Past the switch: refused only because the documents are not there yet.
      e = await _failure(() => FinanceService.submit('k1'));
      expect(e, isA<FinanceException>().having((e) => e.reason, 'reason', isNot('service_off')));
    });
  });

  test('an unrelated refusal is unchanged (no service is off)', () async {
    await expectLater(FinanceCardService.create(label: 'Travel', currency: 'EUR', termsVersion: 1, funding: const FinanceFunding.wallet(), requestKey: 'c2'), _reason('not_supported'));
  });

  // APP-SPEC-F11-PHASE3-PARTNER-FUNDS §3: Spideli's commission on a finance
  // partner's fund is the fund's own commission.{subscription,redemption}Percent;
  // without one, the region's (F8).
  group("F11 phase 3: a finance partner's fund carries its own commission", () {
    final Map<String, dynamic> partnerFund = {
      ..._fundDoc,
      'id': 'fp',
      'name': 'Partner growth',
      'manager': 'Fedhen Capital',
      'partnerId': 'fedhen',
      'partnerName': 'Fedhen Capital',
      'redemption': {'allowed': true, 'partial': true},
      'commission': {'subscriptionPercent': 5, 'redemptionPercent': 3},
    };
    Holding holding(String fundId) => Holding.fromMap({'fundId': fundId, 'fundName': 'Partner growth', 'currency': 'XAF', 'units': 10, 'redeemableUnits': 10, 'redeemableValue': 10000}, _d);

    setUp(() async {
      // The region takes 2 % in and out.
      await configure(_home, FinanceModules.investments, {..._investmentsCfg, 'commission': {'subscriptionPercent': 2, 'redemptionPercent': 2}});
      await wallet(_me, 50000);
    });

    Future<Map<String, dynamic>> subscribe(Map<String, dynamic> doc, String key) async {
      await real.doc('investment_funds/${doc['id']}').set(doc);
      await FinanceInvestmentService.subscribe(
        fund: Fund.fromMap(doc, _d),
        amount: 10000,
        termsVersion: 3,
        signatureName: 'Awa Ndiaye',
        funding: const FinanceFunding.wallet(),
        requestKey: key,
      );
      return read('investment_subscriptions/$key');
    }

    test('a subscription carries the fund\'s 5 %, and its commission posting matches it', () async {
      final s = await subscribe(partnerFund, 's1');
      // 10,000 at the fund's 2 % fee: 200; 5 % of the 9,800 left: 490.
      expect([s['commissionPercent'], s['fee'], s['commission']], [5.0, 200, 490]);
      final commissionTx = await read('ledger_transactions/${s['commissionTxId']}');
      expect(commissionTx['type'], 'investment_commission');
      expect((commissionTx['lines'] as List).first['amount'], 490);
    });

    test("the partner's percentage blanked (no commission on the fund): the region's 2 %", () async {
      final Map<String, dynamic> blanked = {...partnerFund}..remove('commission');
      expect((await subscribe(blanked, 's2'))['commissionPercent'], 2.0);
      expect((await subscribe({...partnerFund, 'id': 'fe', 'commission': <String, dynamic>{}}, 's3'))['commissionPercent'], 2.0, reason: 'an empty commission map');
      expect((await subscribe({...partnerFund, 'id': 'fs', 'commission': {'subscriptionPercent': '5'}}, 's4'))['commissionPercent'], 2.0, reason: 'only a number counts, as in the rules');
    });

    test("a redemption carries the fund's 3 % as it is now, even when the screen's copy has none", () async {
      await real.doc('investment_funds/fp').set(partnerFund);
      final Map<String, dynamic> stale = {...partnerFund}..remove('commission');
      await FinanceInvestmentService.redeem(holding: holding('fp'), fund: Fund.fromMap(stale, _d), full: true, destination: const {'method': 'wallet'}, requestKey: 'r1');
      expect((await read('investment_redemptions/r1'))['commissionPercent'], 3.0);
      // Blanked again: the region's.
      await real.doc('investment_funds/fp').set(stale);
      await FinanceInvestmentService.redeem(holding: holding('fp'), fund: Fund.fromMap(partnerFund, _d), full: true, destination: const {'method': 'wallet'}, requestKey: 'r2');
      expect((await read('investment_redemptions/r2'))['commissionPercent'], 2.0);
    });
  });
}

/// A Loan Centre loan of b (guarantor g) in [region], with [status].
Map<String, dynamic> _centreLoan(String status, {String region = _home}) => {
      'id': 'l1',
      'borrowerId': 'b',
      'groupId': '',
      'groupName': 'Loan Centre',
      'visibility': 'public',
      'anonymous': true,
      'status': status,
      'regionId': region,
      'currency': 'XAF',
      'amount': 100000,
      'fundedAmount': 0,
      'outstandingAmount': 0,
      'repaidAmount': 0,
      'durationMonths': 3,
      'repaymentFrequency': 'monthly',
      'purpose': 'business',
      'description': 'Stock',
      'eligibleVoterIds': <String>[],
      'lenderIds': <String>[],
      'votes': {'yes': 0, 'no': 0},
      'guarantor': {'userId': 'g', 'status': 'accepted'},
      'approvedBy': 'admin:1',
      'createdAt': Timestamp.fromDate(DateTime(2026, 11, 20)),
      'publishedAt': Timestamp.fromDate(DateTime(2026, 12, 1)),
    };
