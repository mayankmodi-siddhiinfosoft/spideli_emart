// F23: a tontine's late contribution penalty
// (APP-SPEC-F23-TONTINE-PENALTY-ADMINS sections 3 and 4): the rules and the
// writes as data. The steps against a database: finance_tontine_f23_service_test.dart
// (apart: the fake database replaces FieldValue, which then cannot be compared).
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_payment_rules.dart';
import 'package:customer/utils/finance_push_tap.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_summary_builder.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime? _d(dynamic v) => v is DateTime ? v : (v is Timestamp ? v.toDate() : null);

void main() {
  final settings = {
    'currencies': ['XAF', 'EUR'],
    'frequencies': ['monthly'],
    'paymentMethods': ['wallet'],
    'payoutOrderMethods': ['fixed'],
    'minMembers': 2,
    'maxMembers': 10,
    'penalty': {
      'enabled': true,
      'graceDays': 3,
      'max': {'XAF': 2000},
    },
  };

  group('the region setting', () {
    test('off, no grace and no limit when missing or malformed', () {
      for (final raw in [null, 'x', 1, <String, dynamic>{}, {'enabled': 'no', 'graceDays': 'abc', 'max': 'all'}]) {
        final c = TontinePenaltyConfig.parse(raw);
        expect((c.enabled, c.graceDays), (false, 0), reason: '$raw');
        expect(c.max, isEmpty, reason: '$raw');
      }
      final noPenalty = TontineConfig.parse({...settings}..remove('penalty'))!;
      expect(noPenalty.penalty.enabled, isFalse);
    });

    test('read tolerantly: text numbers, a bad limit left out, days 0 to 60', () {
      final c = TontineConfig.parse(settings)!.penalty;
      expect((c.enabled, c.graceDays, c.maxFor('XAF'), c.maxFor('EUR')), (true, 3, 2000, null));
      final t = TontinePenaltyConfig.parse({'enabled': 'true', 'graceDays': '7', 'max': {'XAF': '1500', 'EUR': '', 'USD': null, 'GNF': -5}});
      expect((t.enabled, t.graceDays), (true, 7));
      expect(t.max, {'XAF': 1500});
      expect(TontinePenaltyConfig.parse({'enabled': true, 'graceDays': 90}).graceDays, 60);
      expect(TontinePenaltyConfig.parse({'enabled': true, 'graceDays': -2}).graceDays, 0);
      expect(TontinePenaltyConfig.parse({'enabled': true, 'graceDays': 2.0}).graceDays, 2);
    });

    test('what the creator may set', () {
      final c = TontineConfig.parse(settings)!.penalty;
      expect(c.problem(0, 'XAF'), isNull);
      expect(c.problem(2000, 'XAF'), isNull);
      expect(c.problem(2001, 'XAF'), 'penalty_above_max');
      expect(c.problem(900000, 'EUR'), isNull, reason: 'no limit for the currency');
      expect(c.problem(-1, 'XAF'), 'amount_out_of_range');
      expect(TontinePenaltyConfig.off.problem(500, 'XAF'), 'penalty_unavailable');
      expect(TontinePenaltyConfig.off.problem(0, 'XAF'), isNull);
    });
  });

  Tontine tontine(Map<String, dynamic> extra) => Tontine.fromMap({
        'id': 't1',
        'name': 'Family',
        'currency': 'XAF',
        'contributionAmount': 5000,
        'frequency': 'monthly',
        'membersLimit': 3,
        'payoutOrderMethod': 'fixed',
        'status': 'forming',
        'adminIds': ['a'],
        'memberIds': ['a'],
        'createdBy': 'a',
        ...extra,
      }, _d);

  group('the tontine', () {
    List<FinanceWrite> created({int? amount, int? days}) => TontineWrites.create(
          tontineId: 't1',
          uid: 'a',
          displayName: 'Awa',
          email: '',
          name: 'Family',
          description: '',
          rules: '',
          contributionAmount: 5000,
          currency: 'XAF',
          frequency: 'monthly',
          membersLimit: 3,
          payoutOrderMethod: 'fixed',
          startDate: DateTime(2026, 12, 1),
          penaltyAmount: amount ?? 0,
          penaltyGraceDays: days ?? 0,
        );
    Map<String, dynamic> doc(List<FinanceWrite> ws) => ws.singleWhere((w) => w.path == 'tontines/t1').data;

    test('the penalty and the days of grace are saved as whole numbers, 0 when none', () {
      final d = doc(created(amount: 500, days: 3));
      expect((d['penaltyAmount'], d['penaltyGraceDays']), (500, 3));
      expect(d['penaltyAmount'], isA<int>());
      final none = doc(created());
      expect((none['penaltyAmount'], none['penaltyGraceDays']), (0, 0));
    });

    test('a tontine created before has none', () {
      final old = tontine({});
      expect((old.penaltyAmount, old.penaltyGraceDays, old.penaltyTerms), (0, 0, null));
      final t = tontine({'penaltyAmount': 500, 'penaltyGraceDays': 3});
      expect((t.penaltyTerms!.amount, t.penaltyTerms!.graceDays, t.penaltyTerms!.currency), (500, 3, 'XAF'));
    });

    test('the invitation carries the terms, exactly as the tontine has them', () {
      Map<String, dynamic> invited(Tontine t) =>
          TontineWrites.invite(t: t, inviterUid: 'a', inviterName: 'Awa', inviteeUid: 'b', inviteeName: 'Bo', inviteeEmail: '').single.data;
      final d = invited(tontine({'penaltyAmount': 500, 'penaltyGraceDays': 3}));
      expect((d['penaltyAmount'], d['penaltyGraceDays']), (500, 3));
      expect(TontinePenaltyTerms.of(d)!.amount, 500);
      final days = invited(tontine({'penaltyAmount': 0, 'penaltyGraceDays': 3}));
      expect((days['penaltyAmount'], days['penaltyGraceDays']), (0, 3));
      expect(TontinePenaltyTerms.of(days), isNull);
      final old = invited(tontine({}));
      expect(old.containsKey('penaltyAmount') || old.containsKey('penaltyGraceDays'), isFalse, reason: 'unchanged without a penalty');
    });
  });

  group('the notice before joining', () {
    test('late the day after the due date, plus the days of grace', () {
      expect(const TontinePenaltyTerms(amount: 500, graceDays: 0, currency: 'XAF').lateAfterDays, 1);
      expect(const TontinePenaltyTerms(amount: 500, graceDays: 3, currency: 'XAF').lateAfterDays, 4);
    });

    test('the sentence is in every language, with its placeholders', () {
      for (final map in [enUS, frFR, arAR]) {
        final s = map[TontinePenaltyTerms.notice] ?? '';
        expect(s, contains('@days'));
        expect(s, contains('@amount'));
      }
    });

    test('no penalty, no notice', () {
      expect(TontinePenaltyTerms.of(null), isNull);
      expect(TontinePenaltyTerms.of({}), isNull);
      expect(TontinePenaltyTerms.of({'penaltyAmount': 0, 'penaltyGraceDays': 5}), isNull);
    });
  });

  // C owes B 500 for cycle 3 of a tontine A created.
  Map<String, dynamic> penaltyDoc([Map<String, dynamic> extra = const {}]) => {
        'id': 't1_3_c',
        'tontineId': 't1',
        'tontineName': 'Family',
        'cycleId': 't1_3',
        'cycleNumber': 3,
        'userId': 'c',
        'beneficiaryUserId': 'b',
        'regionId': 'yde',
        'currency': 'XAF',
        'amount': 500,
        'status': 'owed',
        'dueDate': Timestamp.fromDate(DateTime(2026, 11, 20)),
        'createdAt': Timestamp.fromDate(DateTime(2026, 11, 22)),
        ...extra,
      };

  group('the member\'s penalties', () {
    test('owed first, then the newest', () {
      TontinePenalty p(String id, String status, int day) =>
          TontinePenalty.fromMap(penaltyDoc({'id': id, 'status': status, 'createdAt': Timestamp.fromDate(DateTime(2026, 11, day))}), _d);
      final list = TontinePenalty.sorted([p('1', 'paid', 28), p('2', 'owed', 1), p('3', 'waived', 29), p('4', 'owed', 2)]);
      expect(list.map((x) => x.id), ['4', '2', '3', '1']);
    });

    test('the status as shown: owed, paid, cancelled with its reason', () {
      expect(GroupLabels.penalty('owed'), 'Owed');
      expect(GroupLabels.penalty('paid'), 'Paid');
      expect(GroupLabels.penalty('waived'), 'Cancelled');
      final w = TontinePenalty.fromMap(penaltyDoc({'status': 'waived', 'waivedReason': ' Agreed by the group '}), _d);
      expect((w.isWaived, w.isOwed, w.waivedReason, w.chip), (true, false, 'Agreed by the group', 'cancelled'));
    });

    test('who may pay it, and when', () {
      String? b(Map<String, dynamic>? p, [String uid = 'c']) => TontineWrites.penaltyBlocker(p, uid);
      expect(b(penaltyDoc()), isNull);
      expect(b(null), 'invalid_state');
      expect(b(penaltyDoc(), 'b'), 'permission_denied', reason: 'not mine');
      expect(b(penaltyDoc({'status': 'paid'})), 'penalty_paid');
      expect(b(penaltyDoc({'status': 'waived'})), 'penalty_cancelled');
      expect(b(penaltyDoc({'status': 'other'})), 'invalid_state');
      expect(b(penaltyDoc({'amount': 0})), 'invalid_state');
      expect(b(penaltyDoc({'beneficiaryUserId': ''})), 'invalid_state');
      expect(b(penaltyDoc({'beneficiaryUserId': 'c'})), 'invalid_state');
    });

    test('the wallet that pays: mine, active, with enough', () {
      final wallet = {'userId': 'c', 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 500};
      String? b(Map<String, dynamic>? w) => TontineWrites.penaltyWalletBlocker(w, uid: 'c', currency: 'XAF', amount: 500);
      expect(b(wallet), isNull);
      expect(b(null), 'finance_wallet_insufficient');
      expect(b({...wallet, 'balance': 499}), 'finance_wallet_insufficient');
      expect(b({...wallet, 'status': 'frozen'}), 'finance_wallet_inactive');
      expect(b({...wallet, 'userId': 'x'}), 'invalid_state');
      expect(b({...wallet, 'kind': 'pocket'}), 'invalid_state', reason: 'never a pocket');
    });

    test('what each refusal says', () {
      expect(FinancePayErrors.messageKey('finance_wallet_insufficient'), 'Not enough money in your Finance wallet');
      expect(FinancePayErrors.messageKey('penalty_paid'), 'This penalty is already paid.');
      expect(FinancePayErrors.messageKey('penalty_cancelled'), 'This penalty was cancelled.');
    });
  });

  group('the payment as written', () {
    FinancePosting posting({bool exists = true, Map<String, dynamic> extra = const {}}) => TontineWrites.payPenalty(
          penalty: TontinePenalty.fromMap(penaltyDoc(extra), _d),
          walletId: 'wallet_c_XAF',
          beneficiaryWalletId: 'wallet_b_XAF',
          beneficiaryWalletExists: exists,
          txId: 'tx_1700000000000_abc',
          reference: 'SPF-261202-ABCDEF',
        );

    test('exactly the spec\'s documents: both wallets, the posting, the penalty', () {
      final p = posting();
      expect(p.writes.map((w) => '${w.op} ${w.path}'), [
        'create ledger_transactions/tx_1700000000000_abc',
        'update financial_accounts/wallet_c_XAF',
        'update financial_accounts/wallet_b_XAF',
        'update tontine_penalties/t1_3_c',
      ]);
      expect(p.writes[0].data, {
        'id': 'tx_1700000000000_abc',
        'type': 'tontine_penalty',
        'status': 'posted',
        'reference': 'SPF-261202-ABCDEF',
        'currency': 'XAF',
        'lines': [
          {'accountId': 'wallet_c_XAF', 'direction': 'debit', 'amount': 500},
          {'accountId': 'wallet_b_XAF', 'direction': 'credit', 'amount': 500},
        ],
        'accountIds': ['wallet_c_XAF', 'wallet_b_XAF'],
        'userIds': ['c', 'b'],
        'source': {'kind': 'tontine_penalties', 'id': 't1_3_c'},
        'regionId': 'yde',
        'description': 'Tontine penalty: Family #3',
        'createdBy': 'user:c',
        'createdAt': FieldValue.serverTimestamp(),
      });
      expect(p.writes[1].data, {'balance': FieldValue.increment(-500), 'lastTxId': 'tx_1700000000000_abc', 'updatedAt': FieldValue.serverTimestamp()});
      expect(p.writes[2].data, {'balance': FieldValue.increment(500), 'lastTxId': 'tx_1700000000000_abc', 'updatedAt': FieldValue.serverTimestamp()});
      expect(p.writes[3].data, {'status': 'paid', 'txId': 'tx_1700000000000_abc', 'reference': 'SPF-261202-ABCDEF', 'paidAt': FieldValue.serverTimestamp()});
    });

    test('the pot, the cycle, the payout and the platform are never touched', () {
      for (final w in posting().writes) {
        expect(w.path.contains('tontine_t1') || w.path.startsWith('tontines/') || w.path.startsWith('tontine_cycles/') || w.path.startsWith('tontine_payouts/'), isFalse, reason: w.path);
        expect(w.path.contains('platform_'), isFalse, reason: 'no commission');
      }
    });

    test('the beneficiary\'s wallet is opened as for a payout', () {
      final w = posting(exists: false).writes.singleWhere((w) => w.path == 'financial_accounts/wallet_b_XAF');
      expect(w.op, 'create');
      expect((w.data['kind'], w.data['userId'], w.data['currency'], w.data['balance'], w.data['status'], w.data['normalSide']), ('wallet', 'b', 'XAF', 500, 'active', 'credit'));
    });
  });

  group('the history and the totals', () {
    final tx = {
      'type': 'tontine_penalty',
      'status': 'posted',
      'currency': 'XAF',
      'reference': 'SPF-261202-ABCDEF',
      'description': 'Tontine penalty: Family #3',
      'createdAt': DateTime(2026, 12, 2, 10),
      'userIds': ['c', 'b'],
      'lines': [
        {'accountId': 'wallet_c_XAF', 'direction': 'debit', 'amount': 500},
        {'accountId': 'wallet_b_XAF', 'direction': 'credit', 'amount': 500},
      ],
    };
    final lines = List<Map<String, dynamic>>.from(tx['lines'] as List);

    test('the payer sees money out, the beneficiary money in, both as a tontine penalty', () {
      expect(LedgerView.signedAmount(lines, const {'wallet_c_XAF': 'credit'}, uid: 'c'), -500);
      expect(LedgerView.signedAmount(lines, const {'wallet_b_XAF': 'credit'}, uid: 'b'), 500);
      expect(LedgerView.signedAmount(lines, const {}, uid: 'b'), 500, reason: 'the wallet this very posting opened');
      expect(LedgerView.typeLabel('tontine_penalty'), 'Tontine penalty');
      expect(LedgerView.descriptionFor(tx), 'Family #3');
      expect(LedgerView.infoAmount(tx), isNull);
      expect(LedgerView.internalAmount(tx), isNull);
      expect(LedgerView.commissionSplit(tx), isNull);
    });

    test('the statement and the monthly totals count it on the right side', () {
      final out = FinanceStatement.rows([tx], const {'wallet_c_XAF': 'credit'}, _d).single;
      expect((out.type, out.signedAmount), ('tontine_penalty', -500));
      FinanceSummary of(String uid) => FinanceSummary.parse(
            FinanceSummaryBuilder.build(
              FinanceSummarySources(
                accounts: [
                  {'id': 'wallet_${uid}_XAF', 'kind': 'wallet', 'status': 'active', 'currency': 'XAF', 'balance': 1000, 'normalSide': 'credit'},
                ],
                ledger: [tx],
              ),
              uid: uid,
              now: DateTime(2026, 12, 3),
              toDate: _d,
            ),
            toDate: _d,
          )!;
      expect((of('c').monthly.single.moneyIn, of('c').monthly.single.moneyOut), (0, 500));
      expect((of('b').monthly.single.moneyIn, of('b').monthly.single.moneyOut), (500, 0));
      expect(of('c').last30Days.values.every((v) => v == 0), isTrue, reason: 'not a transfer, a deposit or a withdrawal');
    });

    test('a tapped penalty push opens its tontine', () {
      for (final type in ['tontine_penalty_received', 'tontine_penalty_charged', 'tontine_penalty_waived', 'tontine_admin_added']) {
        expect(FinancePushTap.targetOf({'type': type, 'tontineId': 't1'}), (kind: FinanceTapKind.tontine, id: 't1'), reason: type);
      }
    });
  });
}
