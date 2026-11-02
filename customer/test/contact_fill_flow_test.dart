import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/book_parcel_controller.dart';
import 'package:customer/controllers/cab_ride_options.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The phone shapes, through the real fills: phone sign-ups store
/// `phoneNumber` as `+237699…`, e-mail sign-ups as national digits, and the
/// field always gets the digits without a leading `+` or the country code.
/// Only the name and phone (and the phone's country) change.
class _Rider extends GetxController with CabRideOptions {
  @override
  void onStopsChanged() {}
}

void main() {
  /// The sender's name, mobile field and its country, as the form shows them.
  String sender(BookParcelController c) =>
      '${c.senderNameController.value.text} | ${c.senderMobileController.value.text} | ${c.senderCountryCodeController.value.text} ${c.senderCountryISOCodeController.value.text}';

  String receiver(BookParcelController c) =>
      '${c.receiverNameController.value.text} | ${c.receiverMobileController.value.text} | ${c.receiverCountryCodeController.value.text} ${c.receiverISOCountryCodeController.value.text}';

  BookParcelController form() => BookParcelController()
    ..senderLocationController.value.text = 'Rue 1.234, Bastos, Yaoundé'
    ..senderCountryCodeController.value.text = '+237'
    ..senderCountryISOCodeController.value.text = 'CM'
    ..receiverCountryCodeController.value.text = '+237'
    ..receiverISOCountryCodeController.value.text = 'CM';

  UserModel me({String? phone, String? code, String? iso}) => UserModel(id: 'u1', firstName: 'Ama', lastName: 'Ngono', phoneNumber: phone, countryCode: code, countryISOCode: iso);

  tearDown(() => Constant.userModel = null);

  group('parcel form: Myself', () {
    test('a phone sign-up (+237699…): the + and country code are stripped', () {
      Constant.userModel = me(phone: '+237699123456', code: '+237', iso: 'CM');
      final BookParcelController c = form()..fillFromMyself(sender: true);
      expect(sender(c), 'Ama Ngono | 699123456 | +237 CM');
    });

    test('an e-mail sign-up (national digits): filled as they are', () {
      Constant.userModel = me(phone: '699123456', code: '+237', iso: 'CM');
      final BookParcelController c = form()..fillFromMyself(sender: true);
      expect(sender(c), 'Ama Ngono | 699123456 | +237 CM');
    });

    test('both shapes fill the field the same way', () {
      Constant.userModel = me(phone: '+237699123456', code: '+237', iso: 'CM');
      final String phoneSignUp = sender(form()..fillFromMyself(sender: true));
      Constant.userModel = me(phone: '699123456', code: '+237', iso: 'CM');
      final String emailSignUp = sender(form()..fillFromMyself(sender: true));
      expect(phoneSignUp, emailSignUp);
    });

    test('a phone sign-up without a stored country code still strips it', () {
      Constant.userModel = me(phone: '+237699123456');
      final BookParcelController c = form()..fillFromMyself(sender: true);
      expect(sender(c), 'Ama Ngono | 699123456 | +237 CM');
    });

    test('an e-mail sign-up without a country keeps the field country', () {
      Constant.userModel = me(phone: '699123456');
      final BookParcelController c = form()..fillFromMyself(sender: true);
      expect(sender(c), 'Ama Ngono | 699123456 | +237 CM');
    });

    test('a profile from another country switches the field to it', () {
      Constant.userModel = me(phone: '+918511345401', code: '+91', iso: 'IN');
      final BookParcelController c = form()..fillFromMyself(sender: true);
      expect(sender(c), 'Ama Ngono | 8511345401 | +91 IN');
    });

    test('the receiver is filled the same way, and the sender is left alone', () {
      Constant.userModel = me(phone: '+237699123456', code: '+237', iso: 'CM');
      final BookParcelController c = form()..fillFromMyself(sender: false);
      expect(receiver(c), 'Ama Ngono | 699123456 | +237 CM');
      expect(c.senderNameController.value.text, isEmpty);
    });

    test('the address is not changed', () {
      Constant.userModel = me(phone: '+237699123456', code: '+237', iso: 'CM');
      final BookParcelController c = form()..fillFromMyself(sender: true);
      expect(c.senderLocationController.value.text, 'Rue 1.234, Bastos, Yaoundé');
    });

    testWidgets('no phone on the profile: the name only, and the customer is told', (tester) async {
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), builder: EasyLoading.init(), home: const Scaffold(body: SizedBox())));
      Constant.userModel = me(code: '+237', iso: 'CM');
      final BookParcelController c = form()..fillFromMyself(sender: true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(sender(c), 'Ama Ngono |  | +237 CM');
      expect(find.text('Your profile has no phone number'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });
  });

  group('From contacts', () {
    const MethodChannel channel = MethodChannel('flutter_contacts');
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    void book(List<Contact> contacts) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'permissions.request') return 'granted';
      if (call.method == 'crud.getAll') return contacts.map((c) => c.toJson()).toList();
      return null;
    });

    Future<void> pick(WidgetTester tester, Future<void> Function() fill, String row) async {
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const Scaffold(body: SizedBox())));
      final Future<void> done = fill();
      await tester.pumpAndSettle();
      await tester.tap(find.text(row));
      await tester.pumpAndSettle();
      await done;
    }

    testWidgets('parcel sender: an international contact is stripped of + and country code', (tester) async {
      book([Contact(displayName: 'Paul Mbarga', phones: [Phone(number: '+237 699 12 34 56')])]);
      final BookParcelController c = form();
      await pick(tester, () => c.fillFromContact(sender: true), '+237 699 12 34 56');
      expect(sender(c), 'Paul Mbarga | 699123456 | +237 CM');
    });

    testWidgets('parcel receiver: a national contact keeps the field country', (tester) async {
      book([Contact(displayName: 'Paul Mbarga', phones: [Phone(number: '699 12 34 56')])]);
      final BookParcelController c = form();
      await pick(tester, () => c.fillFromContact(sender: false), '699 12 34 56');
      expect(receiver(c), 'Paul Mbarga | 699123456 | +237 CM');
    });

    testWidgets('cab rider: name and phone, the country taken from the number', (tester) async {
      book([Contact(displayName: 'Marie Dupont', phones: [Phone(number: '0033 6 12 34 56 78')])]);
      final _Rider r = _Rider()
        ..riderCountryCodeController.text = '+237'
        ..riderCountryISOCodeController.text = 'CM';
      await pick(tester, r.fillRiderFromContact, '0033 6 12 34 56 78');
      expect('${r.riderNameController.text} | ${r.riderPhoneController.text} | ${r.riderCountryCodeController.text} ${r.riderCountryISOCodeController.text}', 'Marie Dupont | 612345678 | +33 FR');
      // Saved on the ride as before: `rideFor.phone` carries the dial code.
      expect(r.riderPhone, '+33 612345678');
    });
  });
}
