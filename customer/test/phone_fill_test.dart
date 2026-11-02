import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/phone_fill.dart';
import 'package:customer/widget/contact_fill_buttons.dart';
import 'package:customer/widget/contact_list_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// "Myself" and "From contacts": the phone goes into the mobile field as
/// national digits, with a leading `+` and the country code stripped, and that
/// country taken for the field. Nothing else is filled.
void main() {
  String shape(PhoneFill p) => '${p.national} ${p.dialCode} ${p.isoCode}';

  group('PhoneFill.parse - the signed-in user ("Myself")', () {
    test('a phone sign-up: +237699… with the profile country', () {
      expect(shape(PhoneFill.parse('+237699123456', dialHint: '+237', isoHint: 'CM')), '699123456 +237 CM');
    });

    test('an e-mail sign-up: national digits, the profile country kept', () {
      expect(shape(PhoneFill.parse('699123456', dialHint: '+237', isoHint: 'CM')), '699123456 +237 CM');
    });

    test('a profile country code stored without the plus', () {
      expect(shape(PhoneFill.parse('+237699123456', dialHint: '237')), '699123456 +237 CM');
    });

    test('a number from another country than the profile', () {
      expect(shape(PhoneFill.parse('+33612345678', dialHint: '+237', isoHint: 'CM')), '612345678 +33 FR');
    });

    test('no phone on the profile', () {
      expect(PhoneFill.parse(null, dialHint: '+237', isoHint: 'CM').isEmpty, isTrue);
      expect(PhoneFill.parse('', dialHint: '+237').isEmpty, isTrue);
    });
  });

  group('PhoneFill.parse - a contact', () {
    test('spaces, dashes and brackets are dropped', () {
      expect(shape(PhoneFill.parse('+237 6 99-12 (34) 56')), '699123456 +237 CM');
    });

    test('00 is an international prefix', () {
      expect(shape(PhoneFill.parse('00237 699 12 34 56')), '699123456 +237 CM');
    });

    test('a national number keeps the field country', () {
      expect(shape(PhoneFill.parse('699 12 34 56', isoHint: 'CM')), '699123456 null null');
    });

    test('+1 keeps the field country when it shares the code', () {
      expect(shape(PhoneFill.parse('+1 415 555 0100', isoHint: 'US')), '4155550100 +1 US');
      expect(PhoneFill.parse('+1 415 555 0100').dialCode, '+1');
    });

    test('the longest dial code wins', () {
      expect(PhoneFill.parse('+1684 633 1234').dialCode, '+1684');
      expect(PhoneFill.parse('+1684 633 1234').national, '6331234');
    });

    test('an unknown code leaves the digits and the field country alone', () {
      expect(shape(PhoneFill.parse('+999 123')), '999123 null null');
    });
  });

  group('contact list', () {
    final List<Contact> book = [
      Contact(displayName: 'Paul Biya', phones: [Phone(number: '+237 699 12 34 56'), Phone(number: '677 00 00 00')]),
      Contact(displayName: 'ama Ngono', phones: [Phone(number: '+237 655 11 22 33'), Phone(number: '+237655112233')]),
      Contact(displayName: 'No Number'),
      Contact(displayName: 'Blank', phones: [Phone(number: '  ')]),
    ];

    test('one row per number, by name, without contacts that have none', () {
      expect(contactEntries(book).map((e) => '${e.name}: ${e.phone}'), ['ama Ngono: +237 655 11 22 33', 'Paul Biya: +237 699 12 34 56', 'Paul Biya: 677 00 00 00']);
    });

    test('search by part of the name or digits of the number', () {
      final List<PickedContact> rows = contactEntries(book);
      expect(rows.where((e) => contactMatches(e, 'NGO')).map((e) => e.name), ['ama Ngono']);
      expect(rows.where((e) => contactMatches(e, '677 00')).map((e) => e.phone), ['677 00 00 00']);
      expect(rows.where((e) => contactMatches(e, '')).length, 3);
    });

    const MethodChannel channel = MethodChannel('flutter_contacts');
    TestWidgetsFlutterBinding.ensureInitialized();
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    void answer({required String permission, List<Contact> contacts = const []}) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'permissions.request') return permission;
          if (call.method == 'crud.getAll') return contacts.map((c) => c.toJson()).toList();
          return null;
        });

    testWidgets('no contacts are read until access is allowed', (tester) async {
      final List<String> calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'permissions.request' ? 'denied' : null;
      });
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), builder: EasyLoading.init(), home: const Scaffold(body: SizedBox())));
      final Future<PickedContact?> picked = pickPhoneContact();
      await tester.pump(const Duration(seconds: 3));
      expect(await picked, isNull);
      expect(calls, ['permissions.request']);
      expect(find.text('Allow access to your contacts to pick one'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('picking a row returns that name and number, inside the app', (tester) async {
      answer(permission: 'granted', contacts: book);
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const Scaffold(body: SizedBox())));
      final Future<PickedContact?> picked = pickPhoneContact();
      await tester.pumpAndSettle();
      expect(find.text('Paul Biya'), findsNWidgets(2));
      await tester.enterText(find.byType(TextField), '677');
      await tester.pumpAndSettle();
      expect(find.text('ama Ngono'), findsNothing);
      await tester.tap(find.text('677 00 00 00'));
      await tester.pumpAndSettle();
      final PickedContact? contact = await picked;
      expect('${contact!.name}: ${contact.phone}', 'Paul Biya: 677 00 00 00');
    });

    testWidgets('closing the list fills nothing', (tester) async {
      answer(permission: 'granted', contacts: book);
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const Scaffold(body: SizedBox())));
      final Future<PickedContact?> picked = pickPhoneContact();
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Close'));
      await tester.pumpAndSettle();
      expect(await picked, isNull);
    });
  });

  group('ContactFillButtons', () {
    Widget host(Widget child) => GetMaterialApp(theme: DsTheme.light(), home: Scaffold(body: child));

    testWidgets('both buttons, each calling its own action', (tester) async {
      final List<String> taps = <String>[];
      await tester.pumpWidget(host(ContactFillButtons(onMyself: () => taps.add('me'), onFromContacts: () => taps.add('contacts'))));
      await tester.tap(find.text('Myself'));
      await tester.tap(find.text('From contacts'));
      expect(taps, ['me', 'contacts']);
    });

    testWidgets('the cab rider has no "Myself"', (tester) async {
      await tester.pumpWidget(host(ContactFillButtons(onFromContacts: () {})));
      expect(find.text('Myself'), findsNothing);
      expect(find.text('From contacts'), findsOneWidget);
    });
  });
}
