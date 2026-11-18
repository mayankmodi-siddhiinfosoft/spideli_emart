// F15: the loan guarantor reads, signs and accepts (APP-SPEC-F15-LOAN-GUARANTOR).
import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:customer/screen_ui/finance/guarantor_screens.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the note: the region\'s text with its placeholders replaced, else the default', () {
    final custom = GuarantorNote.fill('Moi, {guarantor}, garantis {amount} pour {borrower}.', guarantor: 'Carol C', borrower: 'Alice A', amount: '100 000 XAF');
    expect(custom, 'Moi, Carol C, garantis 100 000 XAF pour Alice A.');
    final d = GuarantorNote.fill('  ', guarantor: 'Carol C', borrower: 'Alice A', amount: '100 000 XAF');
    expect(d, startsWith('I, Carol C, agree to be the guarantor of the loan of 100 000 XAF requested by Alice A on Spideli Finance.'));
    expect(d, contains('if Alice A does not repay this loan as agreed, Spideli may debit my Spideli Finance wallet'));
    expect(d.contains('{'), isFalse);
  });

  test('the setting is read from guarantor.noteText', () {
    final c = LendingConfig.parse({
      'currencies': ['XAF'],
      'durationsMonths': [6],
      'repaymentFrequencies': ['monthly'],
      'interest': {'method': 'flat', 'annualPercent': 12},
      'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
      'paymentMethods': ['wallet'],
      'guarantor': {'noteText': ' Je garantis {amount}. '},
    })!;
    expect(c.guarantorNoteText, 'Je garantis {amount}.');
  });

  test('the typed name must match the account\'s, ignoring case and extra spaces', () {
    expect(GuarantorNote.nameMatches('  carol   CAROLINE ', 'Carol Caroline'), isTrue);
    expect(GuarantorNote.nameMatches('Carol', 'Carol Caroline'), isFalse);
    expect(GuarantorNote.nameMatches('', ' '), isFalse, reason: 'an account without a name never matches');
  });

  test('accepting keeps the exact note, the name and the signature; the request moves on', () {
    final w = LoanPlans.acceptGuarantor('l1', 'g1', noteText: 'The note as shown.', signatureName: ' Carol C ').single;
    expect(w.path, 'loan_applications/l1');
    expect(w.op, 'update');
    expect(w.data['guarantor.status'], 'accepted');
    expect(w.data['guarantor.noteText'], 'The note as shown.');
    expect(w.data['guarantor.signatureName'], 'Carol C');
    expect(w.data['guarantor.signaturePath'], 'loan_guarantors/l1/g1/signature.png');
    expect(w.data['guarantor.respondedAt'], FieldValue.serverTimestamp());
    expect(w.data['status'], 'submitted');
    expect(w.data.keys.any((k) => k == 'guarantor' || k == 'guarantor.userId' || k == 'guarantor.invitedAt'), isFalse, reason: 'userId and invitedAt never change');
  });

  test('declining may give a reason; the request ends and the borrower is told', () {
    final w = LoanPlans.declineGuarantor('l1', reason: '  Not now. ').single;
    expect((w.data['guarantor.status'], w.data['guarantor.declineReason'], w.data['status'], w.data['reason']), ('declined', 'Not now.', 'rejected', 'guarantor_declined'));
    expect(LoanPlans.declineGuarantor('l1').single.data.containsKey('guarantor.declineReason'), isFalse);
  });

  testWidgets('the signature pad draws and gives a PNG', (tester) async {
    final pad = SignaturePadController();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 300, child: SignaturePad(controller: pad)))));
    expect(pad.isNotEmpty, isFalse);
    expect(await pad.toPng(), isNull, reason: 'nothing drawn');
    final g = await tester.startGesture(tester.getCenter(find.byType(SignaturePad)));
    await g.moveBy(const Offset(40, 10));
    await g.moveBy(const Offset(30, -15));
    await g.up();
    await tester.pump();
    expect(pad.isNotEmpty, isTrue);
    final png = await tester.runAsync(() => pad.toPng());
    expect(png, isNotNull);
    expect(png!.sublist(1, 4), [0x50, 0x4E, 0x47], reason: 'a PNG');
    pad.clear();
    expect(pad.isNotEmpty, isFalse);
  });

  testWidgets('a second finger or a palm never joins the signature; turning the phone asks to sign again', (tester) async {
    final pad = SignaturePadController();
    Widget at(double width) => MaterialApp(home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: width, child: SignaturePad(controller: pad)))));
    await tester.pumpWidget(at(300));
    final origin = tester.getTopLeft(find.byType(SignaturePad));
    final first = await tester.startGesture(origin + const Offset(20, 20), pointer: 1);
    final palm = await tester.startGesture(origin + const Offset(250, 150), pointer: 2);
    await first.moveBy(const Offset(30, 0));
    await palm.moveBy(const Offset(-10, -10));
    await first.up();
    await palm.up();
    await tester.pump();
    expect(pad.strokes.length, 1, reason: 'only the first finger draws');
    expect(pad.strokes.single.every((p) => p.dx < 100), isTrue, reason: 'no point of the palm in it');
    await tester.pumpWidget(at(200));
    await tester.pump();
    expect(pad.isNotEmpty, isFalse, reason: 'a signature drawn at another size would be cut from the PNG');
  });

  group('what the borrower sees of their guarantor', () {
    Loan loan(Map<String, dynamic>? guarantor) => Loan.fromMap({
          'id': 'l1', 'borrowerId': 'b', 'groupId': 'g', 'groupName': 'G', 'status': 'submitted', 'currency': 'XAF', 'amount': 60000,
          'durationMonths': 3, 'repaymentFrequency': 'monthly', 'purpose': 'business', 'guarantor': ?guarantor,
        }, (v) => v is DateTime ? v : null);
    final at = DateTime(2026, 11, 17, 14, 10);

    test('no guarantor: nothing', () {
      expect(LoanActions.guarantorView(loan(null), (v) => v as DateTime?), isNull);
    });

    test('invited, accepted, declined with and without a reason', () {
      DateTime? d(dynamic v) => v is DateTime ? v : null;
      final invited = LoanActions.guarantorView(loan({'userId': 'j', 'status': 'invited', 'invitedAt': at}), d)!;
      expect([invited.statusLabel, invited.declineReason, invited.at], ['Waiting for their answer', null, null]);
      final accepted = LoanActions.guarantorView(loan({'userId': 'j', 'status': 'accepted', 'acceptedAt': at, 'respondedAt': at}), d)!;
      expect([accepted.statusLabel, accepted.declineReason, accepted.at], ['Accepted', null, at]);
      final declined = LoanActions.guarantorView(loan({'userId': 'j', 'status': 'declined', 'respondedAt': at, 'declineReason': '  Not this month  '}), d)!;
      expect([declined.statusLabel, declined.declineReason], ['Declined', 'Not this month']);
      expect(LoanActions.guarantorView(loan({'userId': 'j', 'status': 'declined', 'respondedAt': at}), d)!.declineReason, isNull, reason: 'the reason is optional');
      expect(LoanActions.guarantorView(loan({'userId': 'j', 'status': 'accepted', 'declineReason': 'x'}), d)!.declineReason, isNull, reason: 'only for a refusal');
    });
  });
}
