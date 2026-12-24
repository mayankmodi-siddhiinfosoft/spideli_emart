import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/carpool/carpool_ride_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/driver_ride_screen.dart';
import 'package:customer/screen_ui/carpool/my_carpool_trips_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_google_places_hoc081098/google_maps_webservice_places.dart' show AddressComponent;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The carpool screens (APP-SPEC-CARPOOL-PEOPLE 3.4, 3.6;
/// APP-SPEC-CARPOOL-PEOPLE-2 section 3.4): the driver cancels a ride with a
/// reason (found on the emulator, 10 Dec 2026: the reason's controller was
/// disposed while the dialog was still closing, and the page turned into
/// Flutter's red error screen); a ride's page for a passenger (the driver's
/// rating, bio and preferences; women only; Verify Booking); rating the
/// driver from My trips once the ride is completed. Phases 3 and 5
/// (APP-SPEC-CARPOOL-PARCELS-3 3.2, 3.3; APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5
/// 3.2, 3.3): the item types a traveller carries, their parcels and the
/// delivery code; the sender's code in My trips; sending a parcel of an
/// item type from a ride's page.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 10, 9, 0);
  const Map<String, dynamic> douala = {'name': 'Douala', 'address': 'Douala, Cameroon', 'latitude': 4.0511, 'longitude': 9.7679};
  const Map<String, dynamic> buea = {'name': 'Buéa', 'address': 'Buéa, Cameroon', 'latitude': 4.1527, 'longitude': 9.241};

  Map<String, dynamic> rideDoc({bool womenOnly = false, String status = CpRideStatus.published}) => {
    'id': 'cpr_1',
    'driverId': 'driver_1',
    'sectionId': 'sec_cp',
    'regionId': 'cm',
    'currency': 'XAF',
    'from': douala,
    'stopOvers': [],
    'to': buea,
    'legs': [
      {'from': douala, 'to': buea, 'distanceKm': 72, 'price': 2000},
    ],
    'pricePerSeat': 2000,
    'distanceKm': 72,
    'durationMin': 80,
    'departureAt': Timestamp.fromDate(now.add(const Duration(days: 2))),
    'totalSeats': 3,
    'bookedSeats': 0,
    'womenOnly': womenOnly,
    'luggage': 2,
    'vehicleId': 'cpv_1',
    'vehicle': {'makeName': 'Toyota', 'modelName': 'Corolla', 'plateNumber': 'LT 245 AB', 'color': 'Grey', 'seats': 5},
    'notes': '',
    'status': status,
  };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    CarpoolService.uidSource = () => 'driver_1';
    CarpoolService.now = () => now;
    CarpoolService.regionsSource = () => const ['cm'];
    CarpoolService.routeSource = (_) async => null;
    CarpoolService.clearCaches();
    CpRouteMap.enabled = false;
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
    await db.collection('carpool_rides').doc('cpr_1').set(rideDoc());
    await db.doc('users/driver_1').set({
      'firstName': 'Eric',
      'carpoolBio': 'Driver since 2010',
      'carpoolPreferences': {'chattiness': 'quiet', 'smoking': 'no'},
      'carpoolReviewSum': 9,
      'carpoolReviewCount': 2,
    });
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: home));
    await frames(tester);
  }

  testWidgets('cancelling a ride with a reason closes the dialog cleanly', (tester) async {
    await open(tester, const CarpoolDriverRideScreen(rideId: 'cpr_1'));

    final Finder cancel = find.byKey(const Key('cp_cancel_ride'));
    await tester.scrollUntilVisible(cancel, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(cancel);
    await frames(tester, 5);
    expect(find.byType(DsDialog), findsOneWidget);

    // No reason: the dialog stays and nothing is written.
    await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Cancel the ride')));
    await frames(tester, 3);
    expect(find.byType(DsDialog), findsOneWidget);
    expect((await db.collection('carpool_rides').doc('cpr_1').get()).data()!['status'], CpRideStatus.published);
    await tester.pump(const Duration(seconds: 3));

    // The field has the focus, as when the driver types on the phone.
    await tester.enterText(find.descendant(of: find.byKey(const Key('cp_cancel_reason')), matching: find.byType(EditableText)), 'Car broke down');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Cancel the ride')));
    await frames(tester, 6);
    expect(tester.takeException(), isNull);
    expect(find.byType(DsDialog), findsNothing);

    final Map<String, dynamic> ride = (await db.collection('carpool_rides').doc('cpr_1').get()).data()!;
    expect(ride['status'], CpRideStatus.cancelled);
    expect(ride['cancelReason'], 'Car broke down');
    expect(ride['cancelledBy'], 'driver');
    // The last toast runs out.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a ride\'s page: the driver\'s rating, bio and preferences; a women-only ride booked by women only', (tester) async {
    CarpoolService.uidSource = () => 'alice';
    await db.doc('users/alice').set({'firstName': 'Alice', 'gender': 'male'});
    await db.collection('carpool_rides').doc('cpr_1').set(rideDoc(womenOnly: true));
    await open(tester, const CarpoolRideScreen(rideId: 'cpr_1'));

    expect(find.text('Eric'), findsOneWidget);
    expect(find.text('4.5'), findsOneWidget);
    expect(find.text('Driver since 2010'), findsOneWidget);
    expect(find.text("I'm the quiet type"), findsOneWidget);
    expect(find.text('No smoking, please'), findsOneWidget);
    expect(find.byKey(const Key('cp_women_only')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('cp_luggage')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Toyota Corolla · Grey'), findsOneWidget);
    expect(find.text('LT 245 AB'), findsNothing, reason: 'the plate once a booking is accepted');
    expect(find.text('2 bags per passenger'), findsOneWidget);
    expect(find.text('This ride is for women only.'), findsOneWidget);
    expect(tester.widget<DsButton>(find.byKey(const Key('cp_book'))).onPressed, isNull);

    await db.doc('users/alice').update({'gender': 'female'});
    await frames(tester);
    expect(find.text('This ride is for women only.'), findsNothing);
    expect(tester.widget<DsButton>(find.byKey(const Key('cp_book'))).onPressed, isNotNull);
  });

  testWidgets('Verify Booking: a passenger whose documents are not approved is sent to the carpool profile', (tester) async {
    CarpoolService.uidSource = () => 'alice';
    await db.doc('users/alice').set({'firstName': 'Alice', 'carpoolDocumentVerify': false});
    await db.doc('sections/sec_cp').set({
      'carpoolSettings': {'bookingNeedsVerification': true},
    });
    await open(tester, const CarpoolRideScreen(rideId: 'cpr_1'));
    expect(find.text('Spideli must approve your carpool documents before you book.'), findsOneWidget);
    expect(find.byKey(const Key('cp_open_profile')), findsOneWidget);
    expect(find.byKey(const Key('cp_book')), findsNothing);
  });

  testWidgets('Verify Booking turned on after the page opened: the tap refuses, then the page says why', (tester) async {
    // Found on the emulator (10 Dec 2026): the page kept the settings read
    // when it opened, so it went on offering "Book and pay" after the refusal.
    CarpoolService.uidSource = () => 'alice';
    final UserModel? before = Constant.userModel;
    Constant.userModel = UserModel(id: 'alice', firstName: 'Alice');
    addTearDown(() => Constant.userModel = before);
    await db.doc('users/alice').set({'firstName': 'Alice'});
    await db.doc('sections/sec_cp').set({
      'carpoolSettings': {'bookingNeedsVerification': false},
    });
    await open(tester, const CarpoolRideScreen(rideId: 'cpr_1'));
    expect(find.byKey(const Key('cp_book')), findsOneWidget);

    await db.doc('sections/sec_cp').set({
      'carpoolSettings': {'bookingNeedsVerification': true},
    });
    await tester.tap(find.byKey(const Key('cp_book')));
    await frames(tester);
    expect(find.text('Spideli must approve your carpool documents first.'), findsOneWidget);
    expect(find.text('Spideli must approve your carpool documents before you book.'), findsOneWidget);
    expect(find.byKey(const Key('cp_open_profile')), findsOneWidget);
    expect(find.byKey(const Key('cp_book')), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Verify Booking turned off since the settings were read: the page reads them again and offers the booking', (tester) async {
    // Found on the emulator (10 Dec 2026): the settings read once per
    // section kept the old "on", so every ride page went on blocking until
    // the app restarted.
    CarpoolService.uidSource = () => 'alice';
    await db.doc('users/alice').set({'firstName': 'Alice', 'carpoolDocumentVerify': false});
    await db.doc('sections/sec_cp').set({
      'carpoolSettings': {'bookingNeedsVerification': true},
    });
    expect((await CarpoolService.settings('sec_cp')).bookingNeedsVerification, isTrue, reason: 'read and kept');
    await db.doc('sections/sec_cp').set({
      'carpoolSettings': {'bookingNeedsVerification': false},
    });
    await open(tester, const CarpoolRideScreen(rideId: 'cpr_1'));
    expect(find.text('Spideli must approve your carpool documents before you book.'), findsNothing);
    expect(find.byKey(const Key('cp_book')), findsOneWidget);
  });

  testWidgets('My trips: rate the driver once the ride is completed, once', (tester) async {
    CarpoolService.uidSource = () => 'alice';
    await db.doc('users/alice').set({'firstName': 'Alice'});
    await db.collection('carpool_rides').doc('cpr_1').set(rideDoc(status: CpRideStatus.completed));
    await db.doc('carpool_bookings/cpb_1').set({
      'id': 'cpb_1',
      'rideId': 'cpr_1',
      'passengerId': 'alice',
      'driverId': 'driver_1',
      'sectionId': 'sec_cp',
      'regionId': 'cm',
      'currency': 'XAF',
      'seats': 1,
      'pickup': douala,
      'dropoff': buea,
      'pickupIndex': 0,
      'dropoffIndex': 1,
      'seatPrice': 2000,
      'total': 2000,
      'departureAt': Timestamp.fromDate(now.add(const Duration(days: 2))),
      'status': 'completed',
      'paymentStatus': 'settled',
    });
    await open(tester, const MyCarpoolTripsScreen());

    final Finder rate = find.byKey(const Key('cp_trip_rate_cpb_1'));
    expect(rate, findsOneWidget);
    await tester.tap(rate);
    await frames(tester, 5);
    expect(find.text('How was the ride with Eric?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cp_star_4')));
    await tester.pump();
    await tester.tap(find.text('Send the review'));
    await frames(tester, 8);
    expect(tester.takeException(), isNull);
    // Found by this test, 10 Dec 2026: the screen's setState returned a
    // Future, so an error toast replaced the thanks once the review was saved.
    expect(find.text('Thank you, your review is sent.'), findsOneWidget);

    final Map<String, dynamic> review = (await db.doc('carpool_reviews/cpb_1_alice').get()).data()!;
    expect([review['rating'], review['toId']], [4, 'driver_1']);
    expect((await db.doc('users/driver_1').get()).data()!['carpoolReviewCount'], 3);
    expect(find.byKey(const Key('cp_trip_rated_cpb_1')), findsOneWidget);
    expect(rate, findsNothing);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);

    // Report a problem with the ride: the complaint, then its marker.
    final Finder complain = find.byKey(const Key('cp_trip_complain_cpb_1'));
    await tester.scrollUntilVisible(complain, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(complain);
    await frames(tester, 5);
    await tester.enterText(find.descendant(of: find.byKey(const Key('cp_complaint_title')), matching: find.byType(EditableText)), 'Late');
    await tester.enterText(find.descendant(of: find.byKey(const Key('cp_complaint_text')), matching: find.byType(EditableText)), 'One hour late at the station');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Send')));
    await frames(tester, 8);
    expect(tester.takeException(), isNull);
    expect(find.text("Your complaint is sent. Spideli's team will contact you."), findsOneWidget);
    final complaint = (await db.collection('complaints').get()).docs.single.data();
    expect([complaint['rideId'], complaint['bookingId'], complaint['title'], complaint['driverName']], ['cpr_1', 'cpb_1', 'Late', 'Eric']);
    expect(find.byKey(const Key('cp_trip_complained_cpb_1')), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);
  });

  testWidgets('the driver rates the passenger once the ride is completed', (tester) async {
    await db.doc('users/alice').set({'firstName': 'Alice'});
    await db.collection('carpool_rides').doc('cpr_1').set(rideDoc(status: CpRideStatus.completed));
    await db.doc('carpool_bookings/cpb_1').set({
      'id': 'cpb_1',
      'rideId': 'cpr_1',
      'passengerId': 'alice',
      'driverId': 'driver_1',
      'sectionId': 'sec_cp',
      'regionId': 'cm',
      'currency': 'XAF',
      'seats': 1,
      'pickup': douala,
      'dropoff': buea,
      'pickupIndex': 0,
      'dropoffIndex': 1,
      'seatPrice': 2000,
      'total': 2000,
      'departureAt': Timestamp.fromDate(now.add(const Duration(days: 2))),
      'status': 'accepted',
      'paymentStatus': 'paid',
    });
    await open(tester, const CarpoolDriverRideScreen(rideId: 'cpr_1'));

    final Finder rate = find.byKey(const Key('cp_rate_cpb_1'));
    await tester.scrollUntilVisible(rate, 200, scrollable: find.byType(Scrollable).first);
    await frames(tester, 3);
    await tester.ensureVisible(rate);
    await frames(tester, 3);
    await tester.tap(rate);
    await frames(tester, 5);
    expect(find.text('How was the ride with Alice?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cp_star_5')));
    await tester.pump();
    await tester.tap(find.text('Send the review'));
    await frames(tester, 8);
    expect(tester.takeException(), isNull);
    expect(find.text('Thank you, your review is sent.'), findsOneWidget);
    expect((await db.doc('carpool_reviews/cpb_1_driver_1').get()).data()!['toId'], 'alice');
    expect((await db.doc('users/alice').get()).data()!['carpoolReviewSum'], 5);
    expect(find.byKey(const Key('cp_rated_cpb_1')), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);
  });

  Map<String, dynamic> parcelDoc({String status = 'requested', bool fromOffer = false}) => {
    'id': 'cpb_p',
    'kind': 'parcel',
    'rideId': 'cpr_1',
    'passengerId': 'alice',
    'driverId': 'driver_1',
    'sectionId': 'sec_cp',
    'regionId': 'cm',
    'currency': 'XAF',
    'seats': null,
    'pickup': douala,
    'dropoff': buea,
    'pickupIndex': 0,
    'dropoffIndex': 1,
    'categoryId': 'cpit_docs',
    'categoryTitle': 'Documents',
    'unit': 'kg',
    'quantity': 4,
    'unitPrice': 1000,
    'total': 4000,
    'commission': 400,
    if (fromOffer) ...{'requestId': 'cpr_req', 'offerId': 'cpo_1'},
    'contents': 'Two books',
    'receiver': {'name': 'Joseph', 'phone': '+237690000000'},
    'deliveryCodeEntered': '',
    'deliveryCodeAttempts': 0,
    'deliveryCodeLocked': false,
    'departureAt': Timestamp.fromDate(now.add(const Duration(days: 2))),
    'status': status,
    'paymentStatus': 'paid',
  };

  // The admin's item types, and a ride carrying 30 kg of documents at 1,000
  // a kg and 3 phones at 2,000 each (phase 5 2.1, 2.3).
  Future<void> rideWithRoom({num bookedKg = 4}) async {
    await db.doc('carpool_item_types/cpit_docs').set({
      'title': 'Documents',
      'icon': 'fa-file-text',
      'unit': 'kg',
      'maxWeightKg': 20,
      'publish': true,
      'order': 1,
      'priceLimits': {
        'cm': {'min': 500, 'max': 2000},
      },
    });
    await db.doc('carpool_item_types/cpit_phone').set({
      'title': 'Phones',
      'icon': 'fa-mobile',
      'unit': 'item',
      'publish': true,
      'order': 2,
      'priceLimits': {
        'cm': {'min': 1000, 'max': 5000},
      },
    });
    await db.collection('carpool_rides').doc('cpr_1').set({
      ...rideDoc(),
      'parcelOffers': [
        {'categoryId': 'cpit_docs', 'price': 1000, 'quantity': 30},
        {'categoryId': 'cpit_phone', 'price': 2000, 'quantity': 3},
      ],
      'parcelBooked': {'cpit_docs': bookedKg},
    });
  }

  Future<void> toastEnds(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
    await frames(tester, 5);
  }

  testWidgets('the traveller\'s parcels: apart from the passengers; accept; the delivery code typed, checked, wrong, locked, delivered', (tester) async {
    await db.doc('users/alice').set({'firstName': 'Alice'});
    await rideWithRoom();
    await db.doc('carpool_bookings/cpb_p').set(parcelDoc());
    await open(tester, const CarpoolDriverRideScreen(rideId: 'cpr_1'));

    // The item types carried: what is booked of each.
    expect(find.byKey(const Key('cp_ride_parcel_offers')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_ride_offer_cpit_docs')), matching: find.textContaining('per kg · 4 of 30 kg booked', findRichText: true)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_ride_offer_cpit_phone')), matching: find.textContaining('per item · 0 of 3 item(s) booked', findRichText: true)), findsOneWidget);
    // Laid out below the screen (found with skipOffstage false): the
    // passengers' part says none (the parcel is not a passenger), the
    // parcels' part has it.
    expect(find.text('No booking yet. Passengers book and pay on Spideli; their requests show here.', skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_parcels_header'), skipOffstage: false), findsOneWidget);
    final Finder card = find.byKey(const Key('cp_parcel_cpb_p'), skipOffstage: false);
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Two books', skipOffstage: false)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Joseph · +237690000000', skipOffstage: false)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Documents', findRichText: true, skipOffstage: false)), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('4 kg', skipOffstage: false)), findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.textContaining('per kg', skipOffstage: false)),
      findsOneWidget,
      reason: 'the price per unit of a parcel booked on the ride',
    );
    expect(find.descendant(of: card, matching: find.text('Sender', skipOffstage: false)), findsOneWidget);
    expect(find.byKey(const Key('cp_from_offer_cpb_p'), skipOffstage: false), findsNothing);

    // Scrolls a button laid out below the screen into view, then taps it.
    Future<void> tapKey(String key) async {
      await tester.ensureVisible(find.byKey(Key(key), skipOffstage: false));
      await frames(tester, 2);
      await tester.tap(find.byKey(Key(key)));
    }

    await tapKey('cp_accept_cpb_p');
    await frames(tester, 6);
    expect((await db.doc('carpool_bookings/cpb_p').get()).data()!['status'], 'accepted');
    expect(find.text('Parcel accepted. Meet the sender at the pick-up.'), findsOneWidget);
    await toastEnds(tester);
    expect(find.text('When you hand the parcel over, type the 6-digit code the receiver gives you.', skipOffstage: false), findsOneWidget);

    Future<void> typeCode(String code) async {
      await tapKey('cp_enter_code_cpb_p');
      await frames(tester, 5);
      await tester.enterText(find.descendant(of: find.byKey(const Key('cp_code_field')), matching: find.byType(EditableText)), code);
      await tester.pump();
      await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Confirm delivery')));
      await frames(tester, 6);
    }

    await typeCode('48291');
    expect(find.text('The delivery code has 6 digits.'), findsOneWidget);
    expect((await db.doc('carpool_bookings/cpb_p').get()).data()!['deliveryCodeEntered'], '');
    await tester.enterText(find.descendant(of: find.byKey(const Key('cp_code_field')), matching: find.byType(EditableText)), '482913');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(DsDialog), matching: find.text('Confirm delivery')));
    await frames(tester, 6);
    expect(tester.takeException(), isNull);
    expect(find.byType(DsDialog), findsNothing);
    expect((await db.doc('carpool_bookings/cpb_p').get()).data()!['deliveryCodeEntered'], '482913');
    expect(find.text('Checking the code… Spideli confirms it within 10 minutes.', skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_enter_code_cpb_p'), skipOffstage: false), findsNothing);
    await toastEnds(tester);

    // Spideli's server found it wrong: it clears it and counts the try.
    await db.doc('carpool_bookings/cpb_p').update({'deliveryCodeEntered': '', 'deliveryCodeAttempts': 1});
    await frames(tester, 3);
    expect(find.text('Wrong code (1/5). Ask the receiver for the code again.', skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_enter_code_cpb_p'), skipOffstage: false), findsOneWidget);

    await db.doc('carpool_bookings/cpb_p').update({'deliveryCodeAttempts': 5, 'deliveryCodeLocked': true});
    await frames(tester, 3);
    expect(find.text('Too many wrong codes. Spideli will check this parcel with you and the sender.', skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_enter_code_cpb_p'), skipOffstage: false), findsNothing);

    await db.doc('carpool_bookings/cpb_p').update({'status': 'delivered', 'deliveredBy': 'admin', 'paymentStatus': 'settled', 'driverEarning': 3600});
    await frames(tester, 3);
    expect(find.text('Delivered (marked by Spideli)', skipOffstage: false), findsOneWidget);
    expect(find.text("Delivered. You are paid for this parcel, minus Spideli's commission.", skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('cp_earning_cpb_p'), skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('My trips: a parcel shows its item type, quantity and receiver, and the delivery code to give to the receiver only', (tester) async {
    CarpoolService.uidSource = () => 'alice';
    await rideWithRoom();
    await db.doc('carpool_bookings/cpb_p').set(parcelDoc(status: 'accepted'));
    await open(tester, const MyCarpoolTripsScreen());

    expect(find.descendant(of: find.byKey(const Key('cp_trip_parcel_cpb_p')), matching: find.text('Documents · 4 kg', findRichText: true)), findsOneWidget);
    expect(find.byKey(const Key('cp_trip_from_offer_cpb_p')), findsNothing);
    expect(find.text('Receiver: Joseph · +237690000000', findRichText: true), findsOneWidget);
    expect(find.byKey(const Key('cp_parcel_code_waiting_cpb_p')), findsOneWidget, reason: 'no code yet');
    await db.doc('carpool_parcel_codes/cpb_p').set({'code': '482913', 'bookingId': 'cpb_p', 'senderId': 'alice', 'rideId': 'cpr_1'});
    await frames(tester, 3);
    expect(find.text('482 913'), findsOneWidget);
    expect(find.text('Give this code to the receiver only. The driver types it when handing the parcel over.'), findsOneWidget);
    expect(find.byKey(const Key('cp_trip_rate_cpb_p')), findsNothing);

    await db.doc('carpool_bookings/cpb_p').update({'status': 'delivered', 'deliveredBy': 'code', 'paymentStatus': 'settled'});
    await frames(tester, 3);
    expect(find.text('482 913'), findsNothing, reason: 'delivered: the code is no longer shown');
    expect(find.byKey(const Key('cp_trip_status_cpb_p')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_trip_status_cpb_p')), matching: find.text('Delivered')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('An item type label keeps its title apart from the amount in Arabic (found on the AVD, 10 Dec 2026)', (tester) async {
    // In a right-to-left paragraph "Documents · 800 FCFA" was one
    // left-to-right run: "لكل كغ" (per kg) then stood beside the title.
    // The icon is a glyph in a RichText too: the text is the one with the title.
    String shown(TextDirection direction) => tester
        .widgetList<RichText>(find.descendant(of: find.byType(CpItemTypeLabel), matching: find.byType(RichText)))
        .map((w) => w.text.toPlainText())
        .singleWhere((s) => s.contains('Documents'));
    Future<void> label(TextDirection direction) => tester.pumpWidget(
      MaterialApp(
        theme: DsTheme.light(),
        home: Directionality(
          textDirection: direction,
          child: const Scaffold(body: CpItemTypeLabel(icon: 'file-text', title: 'Documents', detail: '800 FCFA لكل كغ')),
        ),
      ),
    );
    await label(TextDirection.rtl);
    expect(shown(TextDirection.rtl), '\u2068Documents\u2069 · 800 FCFA لكل كغ', reason: 'the title in its own isolate');
    await label(TextDirection.ltr);
    expect(shown(TextDirection.ltr), 'Documents · 800 FCFA لكل كغ', reason: 'left to right: as it is');
    // What someone wrote keeps its own direction, line by line (a French
    // note showed its full stop first on the Arabic page).
    final Map<TextDirection, String> note = {};
    for (final TextDirection d in TextDirection.values) {
      await tester.pumpWidget(
        Directionality(
          textDirection: d,
          child: Builder(
            builder: (context) {
              note[d] = cpIsolate(context, 'Départ devant Total.\n\nAppelez-moi.');
              return const SizedBox();
            },
          ),
        ),
      );
    }
    expect(note[TextDirection.rtl], '\u2068Départ devant Total.\u2069\n\n\u2068Appelez-moi.\u2069');
    expect(note[TextDirection.ltr], 'Départ devant Total.\n\nAppelez-moi.');
  });

  testWidgets('A free-text field lays out what is typed by its first letter, as Android does (found on the AVD, 10 Dec 2026)', (tester) async {
    // On the Arabic page Eric's French bio showed its full stop first.
    final TextEditingController c = TextEditingController();
    addTearDown(c.dispose);
    Future<void> field({bool fromText = true}) => tester.pumpWidget(
      MaterialApp(
        theme: DsTheme.light(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: DsTextField(controller: c, directionFromText: fromText)),
        ),
      ),
    );
    TextDirection? typed() => tester.widget<EditableText>(find.byType(EditableText)).textDirection;
    await field();
    expect(typed(), isNull, reason: 'empty: the page\'s');
    await tester.enterText(find.byType(EditableText), 'Départ devant Total.');
    await tester.pump();
    expect(typed(), TextDirection.ltr, reason: 'French typed: left to right');
    c.text = 'نقطة اللقاء أمام المحطة.';
    await tester.pump();
    expect(typed(), TextDirection.rtl, reason: 'Arabic: right to left');
    c.text = '12 34';
    await tester.pump();
    expect(typed(), isNull, reason: 'no letter: the page\'s');
    c.text = 'Départ.';
    await field(fromText: false);
    expect(typed(), isNull, reason: 'not asked for: the page\'s, as before');
    expect(tester.takeException(), isNull);
  });

  testWidgets('My trips: the list stays when the shipping requests come after the trips (found on the AVD, 10 Dec 2026)', (tester) async {
    CarpoolService.uidSource = () => 'alice';
    await rideWithRoom();
    await db.doc('carpool_bookings/cpb_p').set(parcelDoc(status: 'accepted'));
    await open(tester, const MyCarpoolTripsScreen());
    expect(find.byKey(const Key('cp_trip_parcel_cpb_p')), findsOneWidget);
    expect(find.byKey(const Key('cp_trips_tabs')), findsNothing, reason: 'no shipping request yet: no tabs');
    final State<StatefulWidget> before = tester.state(find.byType(StreamBuilder<List<CpBooking>>));

    // A request arrives after the trips: the tabs show above the same list.
    // Moved in the tree, the list listened again to the live stream, which
    // repeats nothing: its placeholders stayed until a booking changed.
    await db.doc('carpool_parcel_requests/cpr_a').set({
      'id': 'cpr_a',
      'senderId': 'alice',
      'sectionId': 'sec_cp',
      'regionId': 'cm',
      'currency': 'XAF',
      'status': 'open',
      'from': {'name': 'Douala', 'latitude': 4.05, 'longitude': 9.7},
      'to': {'name': 'Yaoundé', 'latitude': 3.87, 'longitude': 11.52},
      'dateFrom': Timestamp.fromDate(now),
      'dateTo': Timestamp.fromDate(now.add(const Duration(days: 3))),
      'categoryId': 'cpit_docs',
      'categoryTitle': 'Documents',
      'unit': 'kg',
      'quantity': 1,
      'contents': 'Papers',
      'createdAt': Timestamp.fromDate(now),
    });
    await frames(tester, 3);
    expect(find.byKey(const Key('cp_trips_tabs')), findsOneWidget);
    expect(identical(tester.state(find.byType(StreamBuilder<List<CpBooking>>)), before), isTrue, reason: 'the same list, still listening');
    expect(find.byKey(const Key('cp_trip_parcel_cpb_p')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a ride\'s page: send a parcel: an item type, its quantity within the type\'s weight and the room left, priced per unit', (tester) async {
    CarpoolService.uidSource = () => 'alice';
    await db.doc('users/alice').set({'firstName': 'Alice'});
    await db.doc('sections/sec_cp').set({
      'carpoolSettings': {
        'parcel': {'enabled': true},
      },
    });
    await rideWithRoom(bookedKg: 26);
    await open(tester, const CarpoolRideScreen(rideId: 'cpr_1', parcel: true, itemTypeId: 'cpit_docs'));

    expect(find.byKey(const Key('cp_mode')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_parcel_left')), matching: find.text('4 kg left')), findsOneWidget);
    final Finder quantity = find.descendant(of: find.byKey(const Key('cp_parcel_quantity')), matching: find.byType(EditableText));
    DsButton send() => tester.widget<DsButton>(find.byKey(const Key('cp_send_parcel')));
    expect(find.text("Enter the parcel's weight."), findsOneWidget);
    expect(send().onPressed, isNull);

    await tester.enterText(quantity, '25');
    await frames(tester, 2);
    expect(find.text('A parcel of this type weighs at most 20 kg.'), findsOneWidget);
    expect(send().onPressed, isNull);

    await tester.enterText(quantity, '5');
    await frames(tester, 2);
    expect(find.text('Not enough room for this parcel: 4 kg left.'), findsOneWidget);
    expect(send().onPressed, isNull);

    await tester.enterText(quantity, '3,5');
    await frames(tester, 2);
    expect(find.byKey(const Key('cp_not_bookable')), findsNothing);
    expect(send().onPressed, isNotNull);
    expect(find.text('Total for 3.5 kg'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_unit_price')), matching: find.textContaining('per kg')), findsOneWidget);
    expect(send().label, contains('3,500'));

    // Another item type: counted in whole items, the quantity typed again.
    await tester.tap(find.byKey(const Key('cp_parcel_type')));
    await frames(tester, 3);
    await tester.tap(find.text('Phones').last);
    await frames(tester, 3);
    expect(find.text('Enter how many.'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_parcel_left')), matching: find.text('3 item(s) left')), findsOneWidget);
    await tester.enterText(quantity, '2');
    await frames(tester, 2);
    expect(find.text('Total for 2 item(s)'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('cp_unit_price')), matching: find.textContaining('per item')), findsOneWidget);
    expect(send().label, contains('4,000'));

    // Back to seats: the seat booking.
    await tester.tap(find.text('Seats').first);
    await frames(tester, 3);
    expect(find.byKey(const Key('cp_book')), findsOneWidget);
    expect(find.byKey(const Key('cp_send_parcel')), findsNothing);
    expect(find.byKey(const Key('cp_takes_parcels')), findsOneWidget);
    // The ride's item types, with the car, below.
    await tester.scrollUntilVisible(find.byKey(const Key('cp_ride_line_cpr_1_cpit_phone')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('cp_ride_line_cpr_1_cpit_docs')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the driver\'s page and My trips: a parcel from an offer on a shipping request says so', (tester) async {
    await db.doc('users/alice').set({'firstName': 'Alice'});
    await rideWithRoom();
    await db.doc('carpool_bookings/cpb_p').set(parcelDoc(status: 'accepted', fromOffer: true));
    await open(tester, const CarpoolDriverRideScreen(rideId: 'cpr_1'));
    expect(find.byKey(const Key('cp_from_offer_cpb_p'), skipOffstage: false), findsOneWidget);
    final Finder card = find.byKey(const Key('cp_parcel_cpb_p'), skipOffstage: false);
    expect(
      find.descendant(of: card, matching: find.textContaining('per kg', skipOffstage: false)),
      findsNothing,
      reason: 'an offer is priced for the whole parcel',
    );
    await tester.pumpWidget(const SizedBox());
    await frames(tester, 2);

    CarpoolService.uidSource = () => 'alice';
    await open(tester, const MyCarpoolTripsScreen());
    expect(find.byKey(const Key('cp_trip_from_offer_cpb_p')), findsOneWidget);
    expect(find.text('From an offer on your shipping request'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('a place found with Google\'s search: its name, else its address\'s first part; never a component taken blindly', () {
    final CpPoint? p = cpPointFromPlace(name: 'Gare routière de Mvan', formattedAddress: 'Mvan, null, Yaoundé, Cameroun', latitude: 3.83, longitude: 11.52);
    expect([p!.name, p.address, p.latitude], ['Gare routière de Mvan', 'Mvan, Yaoundé, Cameroun', 3.83]);
    expect(cpPointFromPlace(name: ' ', formattedAddress: 'Bonapriso, Douala', latitude: 4.0, longitude: 9.7)!.name, 'Bonapriso');
    expect(cpPointFromPlace(name: '', latitude: 4.0, longitude: 9.7)!.name, '4.0000, 9.7000');
    expect(cpPointFromPlace(name: 'X', latitude: null, longitude: 9.7), isNull);
  });

  test('a place found with Google\'s search keeps its country, for the ride\'s region (client point 68); never written', () {
    const List<AddressComponent> mvan = [
      AddressComponent(types: ['locality', 'political'], longName: 'Yaoundé', shortName: 'Yaoundé'),
      AddressComponent(types: ['country', 'political'], longName: 'Cameroon', shortName: 'CM'),
    ];
    expect(cpCountryOf(mvan), 'CM');
    expect(cpCountryOf(const [AddressComponent(types: ['locality'], longName: 'Yaoundé', shortName: 'Yaoundé')]), '');
    final CpPoint p = cpPointFromPlace(name: 'Gare routière de Mvan', formattedAddress: 'Mvan, Yaoundé, Cameroun', latitude: 3.83, longitude: 11.52, countryCode: cpCountryOf(mvan))!;
    expect(p.countryCode, 'CM');
    expect(p.toJson(), {'name': 'Gare routière de Mvan', 'address': 'Mvan, Yaoundé, Cameroun', 'latitude': 3.83, 'longitude': 11.52});
    expect(cpPointFromPlace(name: 'X', latitude: 4.0, longitude: 9.7, countryCode: ' cm ')!.countryCode, 'CM');
    expect(CpPoint.fromJson(p.toJson()).countryCode, '', reason: 'a stored place has none');
  });
}
