// ignore_for_file: subtype_of_sealed_class
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/finance_transfer_service.dart';
import 'package:customer/utils/finance_transfer_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// [real], counting the collections read (one `collection()` per read).
class _Counting extends Fake implements FirebaseFirestore {
  _Counting(this.real);

  final FakeFirebaseFirestore real;
  final List<String> reads = [];

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    reads.add(path);
    return real.collection(path);
  }
}

/// Client point 63: send money to a Spideli user by their QR code
/// (`SPDPAY:` + the account id, nothing else) or by a number picked from
/// the phone's contacts; and a number stored with its `+code` is found.
void main() {
  Matcher refused(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

  group('the QR code', () {
    test('holds SPDPAY: and the account id, nothing else', () {
      expect(TransferQr.payload('gVSsXmj0ZVZNmgQ7NoQ5H6E6ePe2'), 'SPDPAY:gVSsXmj0ZVZNmgQ7NoQ5H6E6ePe2');
    });

    test('a scan reads the account id back, spaces around ignored', () {
      expect(TransferQr.uidOf(TransferQr.payload('gVSsXmj0ZVZNmgQ7NoQ5H6E6ePe2')), 'gVSsXmj0ZVZNmgQ7NoQ5H6E6ePe2');
      expect(TransferQr.uidOf('  SPDPAY:jean_1-a\n'), 'jean_1-a');
      expect(TransferQr.uidOf('SPDPAY:${'a' * 128}'), 'a' * 128);
    });

    test('anything else is not a Spideli pay code', () {
      for (final String? raw in [
        null,
        '',
        'store_a', // a store's code: its vendor id
        'SPDEVT:evt_1:K7Q2M9X4PA', // an event ticket
        'SPD-261013-K7M2QX', // a parcel's tracking number
        'https://pay.wave.com/m/x',
        'tel:+237650000202',
        'SPDPAY:',
        'SPDPAY:a/b',
        'SPDPAY:a b',
        'SPDPAY:uid:5000', // a later format (an amount): never read as an id
        'spdpay:uid',
        'SPDPAY:${'a' * 129}',
      ]) {
        expect(TransferQr.uidOf(raw), isNull, reason: '$raw');
      }
    });
  });

  group('From contacts', () {
    test('a number with its country code stays as it is; 00 is read as +', () {
      expect(RecipientCheck.contactPhone('+237 6 50 00 02 02'), '+237650000202');
      expect(RecipientCheck.contactPhone('00237 650 00 02 02'), '+237650000202');
      expect(RecipientCheck.contactPhone('+33 6 12 34 56 78', dialCode: '+237'), '+33612345678');
    });

    test('a national number gets the sender\'s country code', () {
      expect(RecipientCheck.contactPhone('650 00 02 02', dialCode: '+237'), '+237650000202');
      expect(RecipientCheck.contactPhone('(650) 00-02.02', dialCode: '+237'), '+237650000202');
      expect(RecipientCheck.contactPhone('650000202', dialCode: '237'), '+237650000202');
    });

    test('a national number starting with 0, or without a country to add, is left as typed', () {
      expect(RecipientCheck.contactPhone('06 12 34 56 78', dialCode: '+237'), '0612345678');
      expect(RecipientCheck.contactPhone('650000202'), '650000202');
      expect(RecipientCheck.contactPhone('650000202', dialCode: ''), '650000202');
    });

    test('no digits: nothing', () {
      expect(RecipientCheck.contactPhone(''), '');
      expect(RecipientCheck.contactPhone('  +  ', dialCode: '+237'), '');
    });

    test('every number filled is one the Phone field takes', () {
      for (final (String raw, String? code) in [
        ('+237 6 50 00 02 02', null),
        ('00237 650 00 02 02', null),
        ('650 00 02 02', '+237'),
        ('(650) 00-02.02', '+237'),
        ('06 12 34 56 78', '+237'),
        ('650000202', null),
        ('+33 6 12 34 56 78', '+237'),
      ]) {
        expect(RecipientCheck.phone(RecipientCheck.contactPhone(raw, dialCode: code)), isTrue, reason: raw);
      }
    });
  });

  group('a number stored with its country code (+237…)', () {
    final users = <(String, Map<String, dynamic>)>[
      ('a', {'countryCode': '+237', 'phoneNumber': '699123456', 'firstName': 'Awa', 'role': 'customer'}),
      ('b', {'countryCode': '+221', 'phoneNumber': '699123456', 'firstName': 'Binta', 'role': 'customer'}),
      ('c', {'countryCode': '+237', 'phoneNumber': '677000000', 'firstName': 'Cheikh', 'active': false}),
      ('d', {'countryCode': '+237', 'phoneNumber': '+237650000404', 'firstName': 'Djibril', 'role': 'customer'}),
    ];
    List<String> ids(String phone, {String? countryCode}) => RecipientMatch.phoneMatches(users, phone, countryCode: countryCode).map((u) => u.$1).toList();

    test('is found by the whole number, with + or 00', () {
      expect(ids('+237650000404'), ['d']);
      expect(ids('00237650000404'), ['d']);
      expect(ids('+237 650 00 04 04'), ['d']);
    });

    test('is found by the national number, with or without its 0', () {
      expect(ids('650000404', countryCode: '+237'), ['d']);
      expect(ids('0650000404', countryCode: '+237'), ['d']);
    });

    test('a 00 number stored is read the same way', () {
      final stored00 = <(String, Map<String, dynamic>)>[
        ('e', {'countryCode': '+237', 'phoneNumber': '00237650000505', 'role': 'customer'}),
      ];
      expect(RecipientMatch.phoneMatches(stored00, '+237650000505').map((u) => u.$1), ['e']);
      expect(RecipientMatch.phoneMatches(stored00, '650000505', countryCode: '+237').map((u) => u.$1), ['e']);
    });

    test('numbers stored without their code match as before', () {
      expect(ids('+237699123456'), ['a']);
      expect(ids('00221699123456'), ['b']);
      expect(ids('699123456', countryCode: '+221'), ['b']);
      expect(ids('0699123456', countryCode: '+33'), ['a', 'b'], reason: 'still ambiguous');
      expect(ids('+237677000000'), ['c'], reason: 'matched; pick() refuses the inactive account');
    });

    test('a national number is also asked for with the sender\'s +code (the Firestore in filter)', () {
      expect(RecipientMatch.phoneCandidates('650000404', countryCode: '+237'), contains('+237650000404'));
      expect(RecipientMatch.phoneCandidates('0650000404', countryCode: '+237'), contains('+237650000404'));
      expect(RecipientMatch.phoneCandidates('650 000 404', countryCode: '+237').length, lessThanOrEqualTo(10));
      // A number typed with its code is asked for as typed only.
      expect(RecipientMatch.phoneCandidates('+221650000404', countryCode: '+237'), isNot(contains('+237221650000404')));
      expect(RecipientMatch.phoneCandidates('+237 699 12 34 56'), containsAll(['237699123456', '+237699123456', '699123456']));
    });

    test('a number typed with 00 is asked for as with its + (and as typed)', () {
      final c = RecipientMatch.phoneCandidates('00237 650 00 03 03');
      expect(c, containsAll(['+237650000303', '237650000303', '650000303', '00237650000303']));
      expect(c.length, lessThanOrEqualTo(10));
    });
  });

  group('looking the recipient up in users', () {
    late FakeFirebaseFirestore real;
    late _Counting db;

    setUp(() async {
      real = FakeFirebaseFirestore();
      db = _Counting(real);
      FinanceTransferService.debugDb = db;
      FinanceService.debugUid = 'me';
      Constant.userModel = UserModel(id: 'me', firstName: 'Amina', lastName: 'Diallo', countryCode: '+237');
      await real.doc('users/me').set({'firstName': 'Amina', 'lastName': 'Diallo', 'role': 'customer', 'countryCode': '+237', 'phoneNumber': '650000101'});
      await real.doc('users/jean').set({
        'firstName': 'Jean',
        'lastName': 'Mbarga',
        'role': 'customer',
        'active': true,
        'kycStatus': 'approved',
        'fcmToken': 'tok-jean',
        'countryCode': '+237',
        'phoneNumber': '650000202',
      });
      await real.doc('users/fatou').set({'firstName': 'Fatou', 'lastName': 'Ndiaye', 'role': 'customer', 'countryCode': '+237', 'phoneNumber': '+237650000303'});
      await real.doc('users/gone').set({'firstName': 'Old', 'role': 'customer', 'isDeleted': true});
      await real.doc('users/off').set({'firstName': 'Off', 'role': 'customer', 'active': false});
      await real.doc('users/driver').set({'firstName': 'Drive', 'role': 'driver'});
      db.reads.clear();
    });

    tearDown(() {
      FinanceTransferService.debugDb = null;
      FinanceService.debugUid = null;
      Constant.userModel = null;
    });

    test('by the account id of a code: the account\'s own name, badge and push token, one read', () async {
      final r = await FinanceTransferService.findRecipient(userId: 'jean');
      expect((r.uid, r.name, r.fcmToken, r.verified), ('jean', 'Jean Mbarga', 'tok-jean', true));
      expect(db.reads, ['users']);
    });

    test('a deleted, inactive or missing account, or not a customer: not found', () async {
      for (final id in ['gone', 'off', 'driver', 'nobody']) {
        await expectLater(FinanceTransferService.findRecipient(userId: id), refused('recipient_not_found'), reason: id);
      }
    });

    test('a text that cannot be an account id is refused without a read', () async {
      await expectLater(FinanceTransferService.findRecipient(userId: 'a/b'), refused('recipient_not_found'));
      await expectLater(FinanceTransferService.findRecipient(userId: 'SPDPAY:jean'), refused('recipient_not_found'));
      expect(db.reads, isEmpty);
    });

    test('your own code: you cannot send money to yourself', () async {
      await expectLater(FinanceTransferService.findRecipient(userId: 'me'), refused('self_transfer'));
    });

    test('a number stored as +237… is found by the whole number and by the national one', () async {
      expect((await FinanceTransferService.findRecipient(phone: '+237650000303')).uid, 'fatou');
      expect((await FinanceTransferService.findRecipient(phone: '00237 650 00 03 03')).uid, 'fatou');
      expect((await FinanceTransferService.findRecipient(phone: '650000303')).uid, 'fatou');
      expect((await FinanceTransferService.findRecipient(phone: '0650000303')).uid, 'fatou');
    });

    test('where the 0 is part of the national number (Côte d\'Ivoire: 07…), a +225 0… profile is found by it, as From contacts fills it', () async {
      Constant.userModel = UserModel(id: 'me', firstName: 'Amina', lastName: 'Diallo', countryCode: '+225');
      await real.doc('users/awa').set({'firstName': 'Awa', 'lastName': 'Kone', 'role': 'customer', 'countryCode': '+225', 'phoneNumber': '+2250708091011'});
      // From contacts leaves a national number starting with 0 as typed.
      final String filled = RecipientCheck.contactPhone('07 08 09 10 11', dialCode: '+225');
      expect(filled, '0708091011');
      expect((await FinanceTransferService.findRecipient(phone: filled)).uid, 'awa');
      expect((await FinanceTransferService.findRecipient(phone: '+225 07 08 09 10 11')).uid, 'awa');
      expect(RecipientMatch.phoneCandidates('0708091011', countryCode: '+225'), containsAll(['+2250708091011', '+225708091011', '0708091011']));
      expect(RecipientMatch.phoneCandidates('0708091011', countryCode: '+225').length, lessThanOrEqualTo(10));
    });

    test('the e-mail and phone lookups work as before', () async {
      await real.doc('users/jean').update({'email': 'jean@example.com'});
      expect((await FinanceTransferService.findRecipient(email: 'Jean@Example.com')).uid, 'jean');
      expect((await FinanceTransferService.findRecipient(phone: '+237650000202')).uid, 'jean');
      expect((await FinanceTransferService.findRecipient(phone: '650000202')).uid, 'jean');
    });
  });

  group('what a transfer to a scanned account stores', () {
    const TransferDraft d = TransferDraft(
      channel: TransferChannel.internal,
      currency: 'XAF',
      amount: 5000,
      fee: 0,
      recipient: {'userId': 'b'},
      recipientName: 'Binta Fall',
      recipientId: 'b',
    );

    test('the transfer keeps recipient {userId} as sent; nothing is shown as its detail', () {
      expect(d.recipientKey, 'b');
      expect(d.detail, '');
      final w = TransferPlans.internal(
        id: 'k1',
        d: d,
        senderId: 'me',
        senderName: 'Amina Diallo',
        funding: const FinanceFunding.wallet(),
        senderWalletId: 'wallet_me_XAF',
        recipientWallet: (id: 'wallet_b_XAF', exists: true),
        txId: 'tx_1_k',
      );
      final t = w.firstWhere((x) => x.path == 'money_transfers/k1').data;
      expect(t['recipient'], {'userId': 'b'});
      expect(t['recipientId'], 'b');
      expect(t['participantIds'], ['me', 'b']);
      expect(t['recipientName'], 'Binta Fall');
    });

    test('the saved recipient keeps {userId}, one per account as for an e-mail or phone', () {
      final b = TransferPlans.beneficiary('me', d);
      expect(b['recipient'], {'userId': 'b'});
      expect(b['detail'], '');
      expect(b['displayName'], 'Binta Fall');
      expect(TransferPlans.beneficiaryId('me', TransferChannel.internal, d.recipientKey), 'ben_me_internal_b');
    });
  });
}
