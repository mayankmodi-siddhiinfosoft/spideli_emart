import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/pocket_screens.dart';
import 'package:customer/service/finance_direct.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_insurance_rules.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_pocket_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_summary_builder.dart';
import 'package:customer/utils/finance_transfer_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Spideli Finance F17 (APP-SPEC-F17-WALLET-POCKETS): wallet pockets. The
/// writes are checked as data, field for field against what the rules
/// accept (finance/rules-test/test/pockets.test.js runs them).
void main() {
  FinanceWrite at(List<FinanceWrite> w, String path) => w.singleWhere((x) => x.path == path);
  Map<String, dynamic> posting(List<FinanceWrite> w) => w.singleWhere((x) => x.path.startsWith('ledger_transactions/')).data;
  const String pid = 'pkt_me_1700000000000abc';
  const String pocket = 'pocket_$pid';
  final settings = {
    'currencies': ['XAF', 'EUR'],
    'pockets': {
      'enabled': true,
      'maxPockets': 3,
      'minTransfer': {'XAF': 100},
      'maxTransfer': {'XAF': 500000},
    },
  };

  group('settings (spec section 2)', () {
    test('off when missing or not enabled; the limits per currency', () {
      expect(PocketsConfig.parse(null).enabled, isFalse);
      expect(PocketsConfig.parse({'currencies': ['XAF']}).enabled, isFalse);
      expect(PocketsConfig.parse({'pockets': {'enabled': 'yes'}}).enabled, isFalse);
      final c = PocketsConfig.parse(settings);
      expect(c.enabled, isTrue);
      expect(c.maxPockets, 3);
      expect(c.limits.min, {'XAF': 100});
      expect(c.limits.max, {'XAF': 500000});
    });

    test('maxPockets: 10 when the setting has none, no limit when the admin left it blank', () {
      expect(PocketsConfig.parse({'pockets': {'enabled': true}}).maxPockets, 10);
      expect(PocketsConfig.parse({'pockets': {'enabled': true, 'maxPockets': null}}).maxPockets, isNull);
      final c = PocketsConfig.parse(settings);
      expect(c.allowsAnother(2), isTrue);
      expect(c.allowsAnother(3), isFalse);
      expect(PocketsConfig.parse({'pockets': {'enabled': true, 'maxPockets': null}}).allowsAnother(50), isTrue);
      expect(PocketsConfig.off.allowsAnother(0), isFalse);
    });
  });

  group('the pockets as shown', () {
    final names = [
      {'id': 'p2', 'name': 'Rent', 'purpose': 'Home', 'status': 'active', 'regionId': 'yde', 'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2))},
      {'id': 'p1', 'name': 'Old', 'status': 'closed', 'createdAt': Timestamp.fromDate(DateTime(2026, 11, 1))},
      {'id': 'gone', 'name': 'No account', 'status': 'active'},
    ];
    final accounts = [
      {'id': 'wallet_me_XAF', 'kind': 'wallet', 'currency': 'XAF', 'balance': 90000, 'status': 'active'},
      {'id': 'pocket_p1', 'kind': 'pocket', 'currency': 'XAF', 'balance': 0, 'status': 'closed'},
      {'id': 'pocket_p2', 'kind': 'pocket', 'currency': 'XAF', 'balance': 5000, 'status': 'active'},
      {'id': 'pocket_p3', 'kind': 'pocket', 'currency': 'EUR', 'balance': 700, 'status': 'active'},
    ];

    test('each pocket account with its name; the money never hidden; active first', () {
      final list = WalletPocket.join(names, accounts);
      expect(list.map((p) => p.id), ['p2', 'p3', 'p1']);
      expect(list.first.name, 'Rent');
      expect(list.first.purpose, 'Home');
      expect(list.first.balance, 5000);
      expect(list.first.accountId, 'pocket_p2');
      expect(list[1].name, '', reason: 'an account without its name still shows');
      expect(list.last.isActive, isFalse);
      expect(WalletPocket.activeIn(list, 'XAF').map((p) => p.id), ['p2']);
      expect(WalletPocket.totals(list), {'XAF': 5000, 'EUR': 700});
    });
  });

  group('creating, moving, closing (spec sections 4, 5 and 7)', () {
    test('an id tied to its owner, from the request key (the rules check the pattern)', () {
      final id = PocketRules.newId('me', '1700000000000-abc123def456');
      expect(id, 'pkt_me_1700000000000abc123def456');
      expect(RegExp(r'^pkt_me_[A-Za-z0-9]{8,40}$').hasMatch(id), isTrue);
      expect(PocketRules.cleanName('  School   fees '), 'School fees');
      expect(PocketRules.cleanName('   '), isNull);
      expect(PocketRules.cleanName('x' * 41), isNull);
      expect(PocketRules.cleanPurpose(''), isNull);
    });

    test('create: the name and the empty account together, exactly the fields the rules accept', () {
      final w = PocketRules.create(uid: 'me', regionId: 'yde', pocketId: pid, name: 'Vacation', currency: 'XAF');
      expect(w.map((x) => '${x.op} ${x.path}'), ['create wallet_pockets/$pid', 'create financial_accounts/$pocket']);
      final name = at(w, 'wallet_pockets/$pid').data;
      expect(name.keys.toSet(), {'id', 'userId', 'regionId', 'name', 'purpose', 'status', 'createdAt', 'updatedAt'});
      expect([name['userId'], name['status'], name['purpose']], ['me', 'active', null]);
      final account = at(w, 'financial_accounts/$pocket').data;
      expect(account.keys.toSet(), {'id', 'kind', 'userId', 'currency', 'balance', 'normalSide', 'status', 'lastTxId', 'createdAt', 'updatedAt'});
      expect([account['kind'], account['balance'], account['status'], account['lastTxId']], ['pocket', 0, 'active', null]);
    });

    test('a move: the switch (in only), the limits, then what the side it leaves holds', () {
      final cfg = PocketsConfig.parse(settings);
      ({String key, int? limit})? p(PocketDirection d, int? amount, {PocketsConfig? c, int? wallet, int? pocket}) =>
          PocketRules.moveProblem(d: d, config: c ?? cfg, currency: 'XAF', amount: amount, walletBalance: wallet, pocketBalance: pocket);
      expect(p(PocketDirection.toPocket, 5000, wallet: 9000), isNull);
      expect(p(PocketDirection.toPocket, 99)?.key, 'The smallest amount is');
      expect(p(PocketDirection.toPocket, 99)?.limit, 100);
      expect(p(PocketDirection.toPocket, 500001)?.key, 'The largest amount is');
      expect(p(PocketDirection.toPocket, 5000, wallet: 4000)?.key, 'Not enough money in your Finance wallet');
      expect(p(PocketDirection.toWallet, 5000, pocket: 4000)?.key, 'Not enough money in this pocket');
      expect(p(PocketDirection.toPocket, null)?.key, 'Enter a valid amount.');
      // Pockets switched off: money still comes back, none goes in.
      final off = PocketsConfig.parse({'pockets': {'enabled': false}});
      expect(p(PocketDirection.toPocket, 5000, c: off)?.key, 'This service is not available right now.');
      expect(p(PocketDirection.toWallet, 5000, c: off, pocket: 9000), isNull);
    });

    test('the checks in the transaction', () {
      final account = {'kind': 'pocket', 'userId': 'me', 'status': 'active', 'currency': 'XAF', 'balance': 3000};
      final name = {'userId': 'me', 'status': 'active'};
      final wallet = {'status': 'active', 'balance': 10000};
      String? r(PocketDirection d, int amount, {Map<String, dynamic>? a, Map<String, dynamic>? n, Map<String, dynamic>? w}) =>
          PocketRules.moveRefusal(d: d, amount: amount, uid: 'me', currency: 'XAF', wallet: w ?? wallet, account: a ?? account, name: n ?? name);
      expect(r(PocketDirection.toPocket, 10000), isNull);
      expect(r(PocketDirection.toPocket, 10001), 'finance_wallet_insufficient');
      expect(r(PocketDirection.toWallet, 3000), isNull);
      expect(r(PocketDirection.toWallet, 3001), 'pocket_insufficient');
      expect(r(PocketDirection.toWallet, 100, a: {...account, 'status': 'closed'}), 'pocket_unavailable');
      expect(r(PocketDirection.toWallet, 100, n: {...name, 'userId': 'other'}), 'pocket_unavailable');
      expect(r(PocketDirection.toWallet, 100, a: {...account, 'currency': 'EUR'}), 'pocket_unavailable');
      expect(r(PocketDirection.toPocket, 100, w: {...wallet, 'status': 'frozen'}), 'finance_wallet_inactive');
      expect(PocketRules.moveRefusal(d: PocketDirection.toPocket, amount: 100, uid: 'me', currency: 'XAF', wallet: null, account: account, name: name),
          'finance_wallet_insufficient');
    });

    test('a move in: wallet -> pocket, funding wallet, named by the pocket, in its region', () {
      final m = PocketRules.move(
          uid: 'me', regionId: 'yde', pocketId: pid, pocketName: 'Vacation', d: PocketDirection.toPocket, currency: 'XAF', amount: 5000, walletId: 'wallet_me_XAF', txId: 'tx_1_a', reference: 'SPF-261118-ABC234');
      final t = posting(m.writes);
      expect(t['type'], 'pocket_in');
      expect(t['funding'], 'wallet');
      expect(t['source'], {'kind': 'wallet_pockets', 'id': pid});
      expect(t['regionId'], 'yde');
      expect(t['userIds'], ['me']);
      expect(t['description'], 'Transfer to pocket: Vacation');
      expect(t['lines'], [
        {'accountId': 'wallet_me_XAF', 'direction': 'debit', 'amount': 5000},
        {'accountId': pocket, 'direction': 'credit', 'amount': 5000},
      ]);
      expect(at(m.writes, 'financial_accounts/$pocket').data['balance'], FieldValue.increment(5000));
      expect(m.writes.where((w) => w.path.startsWith('payment_receipts/')), isEmpty);
    });

    test('a move out: pocket -> wallet (a wallet created if it was never opened)', () {
      final m = PocketRules.move(
          uid: 'me', regionId: 'yde', pocketId: pid, pocketName: 'Vacation', d: PocketDirection.toWallet, currency: 'XAF', amount: 2000, walletId: 'wallet_me_XAF', walletExists: false);
      final t = posting(m.writes);
      expect(t['type'], 'pocket_out');
      expect((t['lines'] as List).first, {'accountId': pocket, 'direction': 'debit', 'amount': 2000});
      expect(at(m.writes, 'financial_accounts/wallet_me_XAF').op, 'create');
    });

    test('closing with money: one write of the pocket account moves it back and closes it; then the name closes', () {
      final c = PocketRules.close(uid: 'me', regionId: 'yde', pocketId: pid, pocketName: 'Vacation', currency: 'XAF', balance: 50, walletId: 'wallet_me_XAF');
      expect(c.txId, isNotNull);
      expect(c.writes.where((w) => w.path == 'financial_accounts/$pocket'), hasLength(1), reason: 'an account is written once per batch');
      final account = at(c.writes, 'financial_accounts/$pocket').data;
      expect([account['balance'], account['status']], [FieldValue.increment(-50), 'closed']);
      expect(posting(c.writes)['type'], 'pocket_out');
      expect(at(c.writes, 'wallet_pockets/$pid').data['status'], 'closed');
    });

    test('closing an empty pocket: no posting, both documents closed', () {
      final c = PocketRules.close(uid: 'me', regionId: 'yde', pocketId: pid, pocketName: 'Vacation', currency: 'XAF', balance: 0, walletId: 'wallet_me_XAF');
      expect(c.txId, isNull);
      expect(c.writes.map((w) => '${w.op} ${w.path}'), ['update financial_accounts/$pocket', 'update wallet_pockets/$pid']);
      expect(at(c.writes, 'financial_accounts/$pocket').data.keys.toSet(), {'status', 'updatedAt'});
    });

    test('paying from a pocket: the owner\'s active pocket in the currency, holding the total', () {
      final a = {'kind': 'pocket', 'userId': 'me', 'status': 'active', 'currency': 'XAF', 'balance': 1000};
      final n = {'userId': 'me', 'status': 'active', 'name': 'Rent'};
      expect(PocketRules.payRefusal(uid: 'me', currency: 'XAF', total: 1000, account: a, name: n), isNull);
      expect(PocketRules.payRefusal(uid: 'me', currency: 'XAF', total: 1001, account: a, name: n), 'pocket_insufficient');
      expect(PocketRules.payRefusal(uid: 'me', currency: 'EUR', total: 10, account: a, name: n), 'pocket_unavailable');
      expect(PocketRules.payRefusal(uid: 'you', currency: 'XAF', total: 10, account: a, name: n), 'pocket_unavailable');
      expect(PocketRules.payRefusal(uid: 'me', currency: 'XAF', total: 10, account: a, name: null), 'pocket_unavailable');
      expect(PocketRules.fundingSource('p1', 'Rent'), {'type': 'pocket', 'pocketId': 'p1', 'pocketName': 'Rent', 'accountId': 'pocket_p1'});
    });

    test('a request names the pocket that paid it on its own screen and receipt; the wallet or a gateway names none', () {
      expect(PocketRules.paidFrom({'fundingSource': PocketRules.fundingSource('p1', ' Rent ')}), 'Rent');
      expect(PocketRules.paidFrom({'fundingSource': {'type': 'pocket', 'pocketId': 'p1', 'accountId': 'pocket_p1'}}), '', reason: 'no name: the screen says "Pocket"');
      expect(PocketRules.paidFrom({'funding': {'method': 'wallet'}}), isNull);
      expect(PocketRules.paidFrom({'fundingSource': {'type': 'wallet'}}), isNull);
    });
  });

  group('a pocket as the funding of a payment (spec section 6)', () {
    test('posted as the wallet; recorded as the wallet plus its fundingSource; no receipt', () {
      const f = FinanceFunding.pocket('p1');
      expect([f.isPocket, f.isWallet, f.isWalletMoney, f.isGateway, f.isMainWallet], [true, false, true, false, false]);
      expect(f.kind, 'wallet');
      expect(f.receiptId, isNull);
      expect(f.pocketId, 'p1');
      expect(f.toMap(), {'method': 'pocket', 'reference': 'p1'}, reason: 'its own request key per pocket');
      expect(f.recordMap, {'method': 'wallet'});
      expect(FinanceLedger.pocketAccountId('p1'), 'pocket_p1');
      final p = FinanceLedger.plan(
          type: 'bill_payment', currency: 'XAF', from: 'pocket_p1', to: 'platform_XAF', amount: 1000, userIds: ['me'], sourceKind: 'utility_payment_requests', sourceId: 'k', createdBy: 'me', funding: f);
      expect(posting(p.writes)['funding'], 'wallet');
      expect(posting(p.writes).containsKey('gateway'), isFalse);
      expect(p.writes.where((w) => w.path.startsWith('payment_receipts/')), isEmpty);
    });

    test('one retry key for the customer\'s own money: a retry from another pocket or the wallet finds the request (review)', () {
      const wallet = FinanceFunding.wallet();
      const a = FinanceFunding.pocket('a');
      const b = FinanceFunding.pocket('b');
      expect([wallet.intentKey, a.intentKey, b.intentKey], ['wallet:', 'wallet:', 'wallet:']);
      expect(a.intentMap, wallet.intentMap);
      expect(wallet.intentMap, {'method': 'wallet', 'number': ''}, reason: 'the same key as before F17');
      const card = FinanceFunding.gateway('stripe', 'ch_1');
      expect(card.intentKey, 'stripe:ch_1', reason: 'each gateway payment stays its own request');
      expect(card.intentMap, {'method': 'stripe', 'number': 'ch_1'});
    });

    test('a premium paid again clears the pocket an earlier try named (review)', () {
      final p = FinanceLedger.plan(type: 'insurance_premium', currency: 'XAF', from: 'wallet_me_XAF', to: 'platform_XAF', amount: 1000, userIds: ['me'], sourceKind: 'insurance_premiums', sourceId: 'p_2', createdBy: 'me');
      final w = InsuranceWrites.payPremium(premiumId: 'p_2', posting: p, paidWith: const {'method': 'wallet'});
      expect(at(w, 'insurance_premiums/p_2').data['fundingSource'], FieldValue.delete());
      final fromPocket = FinanceDirect.withFundingSource(w, 'insurance_premiums/p_2', PocketRules.fundingSource('p1', 'Rent'));
      expect(at(fromPocket, 'insurance_premiums/p_2').data['fundingSource'], PocketRules.fundingSource('p1', 'Rent'));
    });

    test('the pay sheet\'s payment and the group service keep the pocket (never the wallet instead)', () {
      final payment = FinancePayment.of(const FinanceFunding.pocket('p1'));
      expect(payment.isPocket, isTrue);
      expect(payment.funding.isPocket, isTrue);
      expect(payment.funding.pocketId, 'p1');
      expect(FinancePayment.of(const FinanceFunding.wallet()).funding.isWallet, isTrue);
    });

    test('a bill paid from a pocket', () {
      final b = Biller.fromMap({'id': 'eneo', 'name': 'ENEO', 'category': 'electricity', 'currency': 'XAF', 'amountType': 'open', 'min': 500, 'max': 200000})!;
      final w = BillPlans.payment(
          id: 'k', uid: 'me', d: BillDraft(biller: b, account: '123456', amount: 1000), funding: const FinanceFunding.pocket('p1'), walletId: 'pocket_p1', fundingSource: PocketRules.fundingSource('p1', 'Rent'), txId: 'tx_1_k');
      final r = at(w, 'utility_payment_requests/k').data;
      expect(r['funding'], {'method': 'wallet'});
      expect(r['fundingSource'], {'type': 'pocket', 'pocketId': 'p1', 'pocketName': 'Rent', 'accountId': 'pocket_p1'});
      expect((posting(w)['lines'] as List).first['accountId'], 'pocket_p1');
      final fromWallet = BillPlans.payment(id: 'k2', uid: 'me', d: BillDraft(biller: b, account: '123456', amount: 1000), funding: const FinanceFunding.wallet(), walletId: 'wallet_me_XAF', txId: 'tx_2_k');
      expect(at(fromWallet, 'utility_payment_requests/k2').data.containsKey('fundingSource'), isFalse, reason: 'a wallet payment names no pocket');
    });

    test('a transfer paid from a pocket', () {
      const d = TransferDraft(channel: 'internal', currency: 'XAF', amount: 10000, fee: 100, recipient: {'email': 'a@example.com'}, recipientName: 'Awa', recipientId: 'a');
      final w = TransferPlans.internal(
          id: 'k', d: d, senderId: 'me', senderName: 'Me', funding: const FinanceFunding.pocket('p1'), senderWalletId: 'pocket_p1', fundingSource: PocketRules.fundingSource('p1', 'Rent'),
          recipientWallet: (id: 'wallet_a_XAF', exists: true), txId: 'tx_1_k');
      final r = at(w, 'money_transfers/k').data;
      expect([r['funding'], r['fundingSource']['accountId']], [{'method': 'wallet'}, 'pocket_p1']);
      expect((posting(w)['lines'] as List).first, {'accountId': 'pocket_p1', 'direction': 'debit', 'amount': 10100});
    });

    test('a savings contribution from a pocket: out of the pocket, recorded as the wallet', () {
      final g = SavingsGoal.fromMap({'id': 'g1', 'name': 'Trip', 'ownerId': 'me', 'memberIds': ['me'], 'currency': 'XAF', 'targetAmount': 100000, 'savedAmount': 0, 'status': 'active'}, (v) => null);
      final p = SavingsWrites.contribute(
          goal: g, contributionId: 'c1', uid: 'me', amount: 2000, walletId: 'pocket_p1', funding: const FinanceFunding.pocket('p1'), fundingSource: PocketRules.fundingSource('p1', 'Rent'));
      final r = at(p.writes, 'savings_contributions/c1').data;
      expect([r['funding'], r.containsKey('gateway'), r['fundingSource']['pocketId']], ['wallet', false, 'p1']);
      expect((posting(p.writes)['lines'] as List).first['accountId'], 'pocket_p1');
    });

    test('a loan funded and repaid from a pocket', () {
      DateTime? d(dynamic v) => v is DateTime ? v : null;
      Loan loan(String status, {int funded = 0, int outstanding = 0}) => Loan.fromMap({
            'id': 'l1', 'borrowerId': 'b', 'groupId': 't1', 'groupName': 'Family', 'status': status, 'currency': 'XAF', 'amount': 100000, 'fundedAmount': funded,
            'outstandingAmount': outstanding, 'repaidAmount': 0, 'durationMonths': 3, 'repaymentFrequency': 'monthly', 'purpose': 'business',
            'eligibleVoterIds': ['m1'], 'lenderIds': [], 'votes': {'yes': 1, 'no': 0},
          }, d);
      final f = LoanPlans.fund(
          loan: loan('funding'), uid: 'm1', amount: 40000, n: 1, requestKey: 'k', funding: const FinanceFunding.pocket('p1'), walletId: 'pocket_p1',
          fundingSource: PocketRules.fundingSource('p1', 'Loans'), loanAccountExists: false);
      final fr = f.writes.singleWhere((w) => w.path.startsWith('loan_fundings/')).data;
      expect([fr['funding'], fr['fundingSource']['accountId']], ['wallet', 'pocket_p1']);
      expect((posting(f.writes)['lines'] as List).first['accountId'], 'pocket_p1');
      final r = LoanPlans.repay(
          loan: loan('active', funded: 100000, outstanding: 100000), uid: 'b', amount: 10000, requestKey: 'k2', funding: const FinanceFunding.pocket('p2'), walletId: 'pocket_p2',
          fundingSource: PocketRules.fundingSource('p2', 'Loans'));
      final rr = r.writes.singleWhere((w) => w.path.startsWith('loan_repayments/')).data;
      expect([rr['funding'], rr['fundingSource']['accountId']], ['wallet', 'pocket_p2']);
      expect((posting(r.writes)['lines'] as List).first['accountId'], 'pocket_p2');
    });

    test('a request written by FinanceDirect.payPlatform carries the pocket on its own write only', () {
      final writes = [
        const FinanceWrite('ledger_transactions/tx_1', 'create', {'id': 'tx_1'}),
        const FinanceWrite('insurance_premiums/p_2', 'update', {'status': 'paid'}),
        const FinanceWrite('financial_accounts/pocket_p1', 'update', {'lastTxId': 'tx_1'}),
      ];
      final out = FinanceDirect.withFundingSource(writes, 'insurance_premiums/p_2', PocketRules.fundingSource('p1', 'Rent'));
      expect(out[1].data['fundingSource'], isNotNull);
      expect(out[0].data.containsKey('fundingSource'), isFalse);
      expect(out[2].data.containsKey('fundingSource'), isFalse);
      expect(identical(FinanceDirect.withFundingSource(writes, 'insurance_premiums/p_2', null), writes), isTrue);
    });
  });

  group('the history', () {
    final tx = {
      'type': 'pocket_in',
      'description': 'Transfer to pocket: School: 2027',
      'lines': [
        {'accountId': 'wallet_me_XAF', 'direction': 'debit', 'amount': 5000},
        {'accountId': 'pocket_p1', 'direction': 'credit', 'amount': 5000},
      ],
    };

    test('a move reads as the pocket\'s name, unsigned: the money stays the customer\'s', () {
      expect(LedgerView.typeLabel('pocket_in'), 'To a pocket');
      expect(LedgerView.typeLabel('pocket_out'), 'From a pocket');
      expect(LedgerView.internalAmount(tx), 5000);
      expect(LedgerView.internalAmount({...tx, 'type': 'bill_payment'}), isNull);
      expect(LedgerView.descriptionFor(tx), 'School: 2027');
      // Over all the customer's accounts the move adds 0.
      expect(LedgerView.signedAmount(List<Map<String, dynamic>>.from(tx['lines'] as List), {'wallet_me_XAF': 'credit', 'pocket_p1': 'credit'}), 0);
      // The pocket's own history signs it for the pocket, without the
      // customer's standard wallet (which the uid would add back: 0).
      expect(LedgerView.signedAmount(List<Map<String, dynamic>>.from(tx['lines'] as List), {'pocket_p1': 'credit'}), 5000);
      expect(LedgerView.signedAmount(List<Map<String, dynamic>>.from(tx['lines'] as List), {'pocket_p1': 'credit'}, uid: 'me'), 0);
    });

    test('a statement prints a move without a sign; the summary never counts one, but counts a payment from a pocket as money out', () {
      DateTime? toDate(dynamic v) => v is DateTime ? v : null;
      final rows = FinanceStatement.rows([
        {...tx, 'reference': 'SPF-1', 'status': 'posted', 'currency': 'XAF', 'createdAt': DateTime(2026, 11, 18)},
      ], {'wallet_me_XAF': 'credit', 'pocket_p1': 'credit'}, toDate);
      expect([rows.single.infoAmount, rows.single.signedAmount], [5000, 0]);
      final ledger = [
        {...tx, 'currency': 'XAF', 'createdAt': DateTime(2026, 11, 10)},
        {'type': 'bill_payment', 'currency': 'XAF', 'createdAt': DateTime(2026, 11, 12), 'lines': [
          {'accountId': 'pocket_p1', 'direction': 'debit', 'amount': 1000},
          {'accountId': 'platform_XAF', 'direction': 'credit', 'amount': 1000},
        ]},
      ];
      int out(List<Map<String, dynamic>> accounts) => FinanceSummary.parse(
              FinanceSummaryBuilder.build(FinanceSummarySources(accounts: accounts, ledger: ledger), uid: 'me', now: DateTime(2026, 11, 18, 12), toDate: toDate),
              toDate: toDate)!
          .monthly
          .fold(0, (a, m) => a + m.moneyOut);
      const wallet = {'id': 'wallet_me_XAF', 'kind': 'wallet', 'status': 'active', 'currency': 'XAF', 'balance': 1, 'normalSide': 'credit'};
      const pocketAccount = {'id': 'pocket_p1', 'kind': 'pocket', 'status': 'active', 'currency': 'XAF', 'balance': 4000, 'normalSide': 'credit'};
      expect(out(const [wallet]), 0, reason: 'the move is no money out even when the pocket is not listed yet');
      expect(out(const [wallet, pocketAccount]), 1000);
    });
  });

  group('the pay sheet lists the pockets after the wallet', () {
    final pockets = [
      const WalletPocket(id: 'a', name: 'Rent', status: 'active', currency: 'XAF', balance: 20000, accountStatus: 'active'),
      const WalletPocket(id: 'b', name: 'Trip', status: 'active', currency: 'XAF', balance: 500, accountStatus: 'active'),
      const WalletPocket(id: 'c', name: 'Euro', status: 'active', currency: 'EUR', balance: 900000, accountStatus: 'active'),
      const WalletPocket(id: 'd', name: 'Closed', status: 'closed', currency: 'XAF', balance: 0, accountStatus: 'closed'),
    ];

    test('the active ones in the payment\'s currency; one holding too little cannot be chosen', () {
      final o = FinancePaySheet.listedOptions(['wallet'], 1000, 'XAF', balance: 50000, pockets: pockets);
      expect(o.map((x) => x.title), ['Spideli Finance wallet', 'Rent', 'Trip']);
      expect(o.map((x) => x.pocketId), [null, 'a', 'b']);
      expect(o[1].unavailable, isNull);
      expect(o[2].unavailable, 'Insufficient balance.');
      expect(FinancePaySheet.listedOptions(['mobile_money'], 1000, 'XAF', pockets: pockets).where((x) => x.pocketId != null), isEmpty,
          reason: 'a module that takes no wallet payment takes no pocket either');
    });

    test('a pocket is never chosen for the customer: the wallet, else nothing (review)', () {
      expect(FinancePaySheet.defaultListed(['wallet'], 1000, 'XAF', balance: 50000, pockets: pockets), 0);
      expect(FinancePaySheet.defaultListed(['wallet'], 1000, 'XAF', balance: 10, pockets: pockets), isNull, reason: 'the wallet is short: the customer picks a pocket');
    });
  });

  group('the Wallet tab', () {
    Widget host(Widget child) => GetMaterialApp(theme: DsTheme.light(), home: Scaffold(body: SingleChildScrollView(child: child)));
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    const rent = WalletPocket(id: 'a', name: 'Rent', status: 'active', currency: 'XAF', balance: 20000, accountStatus: 'active');

    testWidgets('nothing when pockets are off and there are none', (tester) async {
      await tester.pumpWidget(host(WalletPocketsSection(load: () async => PocketsConfig.off, pockets: Stream.value(const []), changes: const Stream.empty())));
      await settle(tester);
      expect(find.text('Pockets'), findsNothing);
    });

    testWidgets('the pockets and "New pocket" when offered; "the most pockets" when full', (tester) async {
      final cfg = PocketsConfig.parse({'pockets': {'enabled': true, 'maxPockets': 2}});
      await tester.pumpWidget(host(WalletPocketsSection(load: () async => cfg, pockets: Stream.value(const [rent]), changes: const Stream.empty())));
      await settle(tester);
      expect(find.text('Pockets'), findsOneWidget);
      expect(find.text('Rent'), findsOneWidget);
      expect(find.text('New pocket'), findsOneWidget);
      final full = PocketsConfig.parse({'pockets': {'enabled': true, 'maxPockets': 1}});
      await tester.pumpWidget(host(WalletPocketsSection(key: const ValueKey('full'), load: () async => full, pockets: Stream.value(const [rent]), changes: const Stream.empty())));
      await settle(tester);
      expect(find.text('New pocket'), findsNothing);
      expect(find.text('You have reached the most pockets you can have.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('pockets switched off: they still show, so their money can come back; no new one', (tester) async {
      await tester.pumpWidget(host(WalletPocketsSection(
          load: () async => PocketsConfig.parse({'pockets': {'enabled': false}}), pockets: Stream.value(const [rent]), changes: const Stream.empty())));
      await settle(tester);
      expect(find.text('Rent'), findsOneWidget);
      expect(find.textContaining('Pockets are off in your region.'), findsOneWidget);
      expect(find.text('New pocket'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a region change or saved settings load them again', (tester) async {
      final changes = StreamController<void>.broadcast();
      addTearDown(changes.close);
      int loads = 0;
      PocketsConfig cfg = PocketsConfig.off;
      await tester.pumpWidget(host(WalletPocketsSection(
          load: () async {
            loads++;
            return cfg;
          },
          pockets: Stream.value(const []),
          changes: changes.stream)));
      await settle(tester);
      expect(find.text('Pockets'), findsNothing);
      cfg = PocketsConfig.parse({'pockets': {'enabled': true}});
      changes.add(null);
      await settle(tester);
      expect(loads, 2);
      expect(find.text('New pocket'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
