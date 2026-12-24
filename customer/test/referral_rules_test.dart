import 'package:customer/models/referral_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/finance_section.dart';
import 'package:customer/utils/referral_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Client point 72: the reward and the code Refer a Friend shows, also when it
/// is opened with no service (Spideli Finance). The page itself is tested in
/// refer_friend_without_section_test.dart.
void main() {
  SectionModel service(String id, String? amount, {String flag = 'delivery-service', bool active = true, List<String>? regionIds}) =>
      SectionModel(id: id, name: id, serviceTypeFlag: flag, referralAmount: amount, isActive: active, regionIds: regionIds);

  group('ReferralReward.amountOf reads an amount as the apps that pay it do', () {
    test('a number', () {
      expect(ReferralReward.amountOf(service('a', '500')), 500);
      expect(ReferralReward.amountOf(service('a', ' 750 ')), 750);
      expect(ReferralReward.amountOf(service('a', '1000.5')), 1000.5);
    });

    test('anything else is 0, never an error', () {
      for (final String? text in ['500 FCFA', '1 000', '', null, 'abc', '0', '-5', 'NaN', 'Infinity']) {
        expect(ReferralReward.amountOf(service('a', text)), 0, reason: '$text');
      }
      expect(ReferralReward.amountOf(null), 0);
    });
  });

  group('ReferralReward.of', () {
    final List<SectionModel> others = [service('food', '500'), service('cab', '1000', flag: 'cab-service')];

    test("opened from a service: that service's amount, whatever the others pay", () {
      expect(ReferralReward.of(section: service('parcel', '700'), sections: others), const ReferralReward(700));
      expect(ReferralReward.of(section: service('parcel', '0'), sections: others), ReferralReward.none);
      expect(ReferralReward.of(section: service('parcel', ''), sections: others), ReferralReward.none);
      expect(ReferralReward.of(section: service('parcel', '500 FCFA'), sections: others), ReferralReward.none);
    });

    test("Finance's own section pays no referral: the rewards of the services", () {
      expect(ReferralReward.of(section: FinanceSection.builtIn(), sections: others), const ReferralReward(1000, upTo: true));
    });

    test('no service open, all pay the same: that amount', () {
      expect(ReferralReward.of(sections: [service('food', '500'), service('cab', '500'), service('parcel', '500.0')]), const ReferralReward(500));
    });

    test('no service open, different amounts: up to the highest', () {
      expect(ReferralReward.of(sections: others), const ReferralReward(1000, upTo: true));
    });

    test("left out: Finance, inactive services, other regions' services and amounts that pay nothing", () {
      final List<SectionModel> sections = [
        service('food', '500', regionIds: ['cm']),
        service('cab', '500'),
        service('finance', '5000', flag: FinanceSection.flag),
        service('old', '9000', active: false),
        service('india', '7000', regionIds: ['in']),
        service('parcel', '0'),
        service('rental', ''),
        service('events', 'abc'),
        service('shop', '800 FCFA'),
      ];
      expect(ReferralReward.of(sections: sections, customerRegions: ['cm']), const ReferralReward(500));
    });

    test("the customer's regions unknown: the services of every region count", () {
      final List<SectionModel> sections = [service('food', '500', regionIds: ['cm']), service('india', '7000', regionIds: ['in'])];
      expect(ReferralReward.of(sections: sections), const ReferralReward(7000, upTo: true));
    });

    test('no service pays: 0', () {
      expect(ReferralReward.of(), ReferralReward.none);
      expect(ReferralReward.of(sections: [service('food', '0'), service('cab', '')]), ReferralReward.none);
    });
  });

  test('a referral code saved as a number is read as text', () {
    final ReferralModel model = ReferralModel.fromJson({'id': 'u1', 'referralCode': 482913, 'referralBy': 7});
    expect(model.referralCode, '482913');
    expect(model.referralBy, '7');
    expect(ReferralModel.fromJson({}).referralCode, isNull);
  });

  group('FireStoreUtils.ensureOwnReferral', () {
    late FakeFirebaseFirestore db;
    final String Function() drawCode = FireStoreUtils.newReferralCode;

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      FireStoreUtils.signedInUid = () => 'cust1';
    });
    tearDown(() => FireStoreUtils.newReferralCode = drawCode);

    Future<Map<String, dynamic>?> saved() async => (await db.collection('referral').doc('cust1').get()).data();

    test("an account without one gets one, with the sign-up's shape, kept afterwards", () async {
      final ReferralModel? made = await FireStoreUtils.ensureOwnReferral();
      expect(made?.referralCode, matches(RegExp(r'^[1-9]\d{5}$')));
      final Map<String, dynamic> doc = {'id': 'cust1', 'referralCode': made!.referralCode, 'referralBy': ''};
      expect(await saved(), doc);

      expect((await FireStoreUtils.ensureOwnReferral())?.referralCode, made.referralCode);
      expect(await saved(), doc);
    });

    test('an existing code and referrer are never replaced', () async {
      await db.collection('referral').doc('cust1').set({'id': 'cust1', 'referralCode': '482913', 'referralBy': 'friend9'});
      final ReferralModel? own = await FireStoreUtils.ensureOwnReferral();
      expect(own?.referralCode, '482913');
      expect(own?.referralBy, 'friend9');
      expect(await saved(), {'id': 'cust1', 'referralCode': '482913', 'referralBy': 'friend9'});
    });

    test('a code saved as a number is read, not replaced', () async {
      await db.collection('referral').doc('cust1').set({'id': 'cust1', 'referralCode': 482913, 'referralBy': ''});
      expect((await FireStoreUtils.ensureOwnReferral())?.referralCode, '482913');
      expect((await saved())!['referralCode'], 482913);
    });

    test('a document without a code only gets a code: its referrer is kept', () async {
      await db.collection('referral').doc('cust1').set({'id': 'cust1', 'referralBy': 'friend9'});
      FireStoreUtils.newReferralCode = () => '654321';
      final ReferralModel? own = await FireStoreUtils.ensureOwnReferral();
      expect(own?.referralCode, '654321');
      expect(own?.referralBy, 'friend9');
      expect(await saved(), {'id': 'cust1', 'referralCode': '654321', 'referralBy': 'friend9'});
    });

    test('a new code is never one another customer has', () async {
      await db.collection('referral').doc('other').set({'id': 'other', 'referralCode': '111111', 'referralBy': ''});
      final List<String> drawn = ['111111', '222222'];
      FireStoreUtils.newReferralCode = () => drawn.removeAt(0);
      expect((await FireStoreUtils.ensureOwnReferral())?.referralCode, '222222');
      expect((await saved())!['referralCode'], '222222');
    });

    test('signed out: nothing is read or written', () async {
      FireStoreUtils.signedInUid = () => null;
      expect(await FireStoreUtils.ensureOwnReferral(), isNull);
      expect((await db.collection('referral').get()).docs, isEmpty);
    });

    test('a document that cannot be read: null, without an error', () async {
      FireStoreUtils.fireStore = FakeFirebaseFirestore(securityRules: '''service cloud.firestore {
  match /databases/{database}/documents {
    match /sections/{id} {
      allow read, write;
    }
  }
}''');
      expect(await FireStoreUtils.ensureOwnReferral(), isNull);
    });
  });
}
