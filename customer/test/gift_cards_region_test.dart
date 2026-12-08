// Spec F45, client point 45: "Make gift cards region-specific." A customer is
// offered the cards of their region (a card with no region: everywhere); a
// purchase records its region and currency; it is redeemed in that region
// only. Before, a card bought in Cameroon (XAF) could be redeemed in India as
// rupees.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/controllers/gift_card_controller.dart';
import 'package:customer/controllers/redeem_gift_card_controller.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/gift_cards_model.dart';
import 'package:customer/models/gift_cards_order_model.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _cameroon = 'reg_cm';
const String _india = 'reg_in';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    RegionService.seedForTest(
      regions: [
        RegionModel(id: _cameroon, name: 'Cameroun', currencyId: 'xaf'),
        RegionModel(id: _india, name: 'India', currencyId: 'inr'),
      ],
      currencies: {
        'xaf': CurrencyModel(id: 'xaf', code: 'XAF', symbol: 'FCFA'),
        'inr': CurrencyModel(id: 'inr', code: 'INR', symbol: '₹'),
      },
    );
  });

  tearDown(() => RegionService.seedForTest());

  group('the cards offered', () {
    test('a card for some regions only there; a card with no region everywhere', () {
      final GiftCardsModel birthday = GiftCardsModel.fromJson({'id': 'b', 'regionIds': [_cameroon]});
      final GiftCardsModel old = GiftCardsModel.fromJson({'id': 'o'});
      final GiftCardsModel blank = GiftCardsModel.fromJson({'id': 'e', 'regionIds': <dynamic>['', null]});
      expect([birthday.offeredIn(_cameroon), birthday.offeredIn(_india), birthday.offeredIn(null)], [true, false, false]);
      for (final card in [old, blank]) {
        expect([card.offeredIn(_cameroon), card.offeredIn(_india), card.offeredIn(null)], [true, true, true]);
      }
    });

    test('the gift card screen lists the region\'s cards and the ones with no region', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      for (final card in [
        {'id': 'birthday', 'title': 'Birthday', 'isEnable': true, 'regionIds': [_cameroon]},
        {'id': 'diwali', 'title': 'Diwali', 'isEnable': true, 'regionIds': [_india]},
        {'id': 'thanks', 'title': 'Thanks', 'isEnable': true},
        {'id': 'off', 'title': 'Off', 'isEnable': false},
      ]) {
        await db.doc('gift_cards/${card['id']}').set(card);
      }
      Future<List<String?>> titles(String? region) async => [for (final c in await FireStoreUtils.getGiftCard(regionId: region)) c.title];
      expect(await titles(_cameroon), unorderedEquals(['Birthday', 'Thanks']));
      expect(await titles(_india), unorderedEquals(['Diwali', 'Thanks']));
      expect(await titles(null), ['Thanks']);
    });
  });

  group('a purchase', () {
    GiftCardController buyer() {
      final GiftCardController c = GiftCardController();
      c.selectedGiftCard.value = GiftCardsModel(id: 'birthday', title: 'Birthday', expiryDay: '30');
      c.amountController.value.text = '5000';
      c.selectedPaymentMethod.value = 'wallet';
      return c;
    }

    test('records the customer\'s region and its currency', () async {
      await RegionService.setSelectedRegion(_cameroon);
      final Map<String, dynamic> data = buyer().buildPurchase('u1').write.data;
      expect([data['regionId'], data['currency'], data['price']], [_cameroon, 'XAF', '5000']);
    });

    test('with no region known, records neither (redeemed anywhere, as before)', () {
      final Map<String, dynamic> data = buyer().buildPurchase('u1').write.data;
      expect(data.containsKey('regionId'), isFalse);
      expect(data.containsKey('currency'), isFalse);
    });

    test('a purchase read back keeps them; an older one has none', () {
      final GiftCardsOrderModel bought = GiftCardsOrderModel.fromJson({'id': 'p', 'regionId': _cameroon, 'currency': 'XAF'});
      expect([bought.regionId, bought.currency], [_cameroon, 'XAF']);
      expect(bought.toJson()['regionId'], _cameroon);
      final GiftCardsOrderModel older = GiftCardsOrderModel.fromJson({'id': 'q', 'regionId': ''});
      expect([older.regionId, older.currency], [null, null]);
      expect(older.toJson().containsKey('regionId'), isFalse);
    });
  });

  group('redeeming', () {
    GiftCardsOrderModel card({String? region, bool redeem = false, int days = 10}) => GiftCardsOrderModel(
          id: 'p1',
          price: '5000',
          giftCode: 'CODE',
          giftPin: '1234',
          redeem: redeem,
          expireDate: Timestamp.fromDate(DateTime.now().add(Duration(days: days))),
          regionId: region,
          currency: region == null ? null : 'XAF',
        );
    String? why(GiftCardsOrderModel? c, String? customerRegion, {String pin = '1234'}) => RedeemGiftCardController.refusalFor(c, pin, customerRegion)?.key;

    test('in another region it is refused, naming the region it was bought in', () {
      final GiftCardRefusal? refusal = RedeemGiftCardController.refusalFor(card(region: _cameroon), '1234', _india);
      expect(refusal?.key, RedeemGiftCardController.wrongRegion);
      expect(refusal?.params, {'region': 'Cameroun'});
      expect(why(card(region: _cameroon), null), RedeemGiftCardController.wrongRegion);
    });

    test('in its own region, and a card bought before regions anywhere, it is redeemed', () {
      expect(why(card(region: _cameroon), _cameroon), isNull);
      expect(why(card(), _india), isNull);
      expect(why(card(), null), isNull);
    });

    test('the existing checks come first, as before', () {
      expect(why(null, _india), 'Invalid Gift Code');
      expect(why(card(region: _cameroon, redeem: true), _india), 'Gift voucher already redeemed');
      expect(why(card(region: _cameroon), _india, pin: '0000'), 'Gift Pin Invalid');
      expect(why(card(region: _cameroon, days: -1), _india), 'Gift Voucher expire');
    });

    test('a region the app does not know is named by its id', () {
      expect(RedeemGiftCardController.regionName('reg_gone'), 'reg_gone');
    });

    test('the refusal in English, French and Arabic, as on the website', () {
      Get.addTranslations({'en': enUS, 'fr': frFR, 'ar': arAR});
      for (final (Locale locale, String expected) in [
        (const Locale('fr'), "Cette carte cadeau ne peut être utilisée qu'en Cameroun."),
        (const Locale('ar'), 'لا يمكن استخدام بطاقة الهدية هذه إلا في Cameroun.'),
        (const Locale('en'), 'This gift card can only be used in Cameroun.'),
      ]) {
        Get.locale = locale;
        expect(RedeemGiftCardController.wrongRegion.trParams({'region': 'Cameroun'}), expected, reason: '$locale');
      }
      Get.locale = null;
    });
  });
}
