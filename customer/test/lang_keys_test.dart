import 'package:customer/lang/app_ar.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// The delivery code / proof of delivery, store location and cancellation
/// reason strings are translated in every language map, and a translation
/// keeps the key's `@placeholders` (trParams fills them in).
void main() {
  const keys = <String>[
    'This store has not set its location yet',
    'This store has not set its location yet, so it cannot deliver. Please choose TakeAway.',
    'Your order has arrived',
    'Open the app for your delivery code',
    'Your delivery code',
    'Code expired — ask your delivery partner for a new one',
    'Expires in @time',
    'Share this code with your delivery partner only when you receive your order',
    'Proof of delivery',
    'Delivery status',
    'POD status',
    'OTP Verified',
    'Verified on',
    'Delivery man',
    'Delivery partner',
    'Delivery type',
    'Your pickup code',
    'Code expired — ask the store for a new one',
    'Share this code with the store only when you collect your order',
    'Proof of pickup',
    'Pickup status',
    'Picked up',
    'Verified by the store',
    'Why are you cancelling?',
    'Why are you cancelling this booking?',
    'Why are you cancelling this parcel?',
    'Why are you cancelling this subscription?',
    'A reason is required.',
    'Please select a reason',
    'Please describe the reason',
    'Please describe the reason in at least 3 characters',
    'Reason',
    'Describe the reason',
    'Driver is taking too long',
    'Changed my plans',
    'Booked by mistake',
    'Price too high',
    'Other',
    'Cancelled by @party',
    'Rejected by @party',
    'No reason recorded',
    'Customer',
    'Driver',
    'Restaurant',
    'Store',
    'Service provider',
    'Worker',
    'Admin',
    'Cancelling order...',
    'This parcel has already been handed over and can no longer be cancelled.',
    'Your driver cancelled — finding another driver',
    'Please wait',
    'Ride not found',
    'A driver has already accepted this ride',
    'This booking can no longer be cancelled',
    'Failed to cancel booking',
    'Cancel Booking',
    // Doc 42 (dimensions priced) and point 54 (receiver SMS).
    'Please enter the length, width and height, or leave all three empty',
    'A bulky parcel is charged on its size (L x W x H) when that weighs more than the parcel itself.',
    'Charged weight',
    'Notify receiver via SMS that a parcel has been sent',
    'The receiver gets a text message when the parcel is sent.',
    'Free',
    'Receiver SMS',
    "Please select the receiver's country code",
    'Please enter a valid receiver mobile number',
    // Driver dispatch states and the cancellations that race them.
    'Looking for a driver',
    'No driver is assigned to this order yet.',
    'This parcel order is no longer active',
    'A driver has already accepted this parcel',
    'Booking not found',
    'This ride is no longer active',
    'Your ride was cancelled',
    'This booking can no longer be negotiated',
    'This price proposal has changed. Please check the latest status.',
    'This counter-offer has expired: the driver who made it is no longer on your booking.',
    'The delivery charge has been updated. Please check the new total before paying.',
    'Charged for each product, by quantity',
    'Minimum delivery charge (up to @km km)',
    '@min + @extra km × @rate per km',
    'Store delivery charge',
    'No delivery charge',
    'Distance: @km km',
    'Total Delivery Fee',
    // Parcel price lines (app-spec-parcel-pricing, 12 Oct 2026).
    'Carrier price',
    'Extra kg',
    'Options',
    'Fixed tax',
    'Commission',
    'Home pickup charge',
    'Pickup point drop-off charge',
    'Home delivery charge',
    'Pickup point collection charge',
    // Wallet checkout (WalletCheckout.failureMessage).
    'You do not have sufficient wallet balance',
    'Payment failed. No money was taken from your wallet. Please try again.',
    // Order history PDF export: the status filter.
    'All statuses',
    'Placed',
    'Checking your orders in this period...',
    'You have no orders with the status @status in this period.',
    // Checkout: "Need anything else?" (CheckoutAddMoreCard).
    'Need anything else?',
    'Add more items, if you want.',
    'Add more',
    // "Myself" / "From contacts" (parcel sender and receiver, cab rider).
    'Myself',
    'From contacts',
    'Could not open your contacts',
    'Your profile has no phone number',
    "Allow access to your contacts in your phone's settings",
    'Allow access to your contacts to pick one',
    'No contacts with a phone number',
    'Search name or number',
    'No contact found',
    // Notification centre search.
    'Search notifications',
    'No notifications match your search',
    'Try other words.',
    'Clear search',
    // Refer a Friend (client point 72): the reward, and the sentences when the services pay different rewards.
    'Each🎉',
    'Invite your friends to sign up with Spideli using your code, and you’ll earn up to @amount after their first successful order! 💸🍔',
    'Hey there, thanks for choosing Spideli. Hope you love our product. If you do, share it with your friends using code @code and get up to @amount when the order is completed.',
    // Paid account statements (client point 74, F22).
    'Statement fee',
    'Older history is paid',
    'Free: from @date to today.',
    'Free period only',
    'Unlock @month',
    // The history's "Select range" follows the paid statements (client point 74, F74).
    'Older history is locked — unlock a month for @price',
    '@price per month, from your Finance wallet. A month you unlock stays open.',
    'Choose months',
    'Locked',
    'Unlock older months',
    '@price per month',
    'Tick the months to unlock. A month you pay for stays open for good.',
    'None of your older months holds a transaction: there is nothing to unlock.',
    '1 transaction',
    '@count transactions',
    'Unlocked: @list',
  ];
  const maps = <String, Map<String, String>>{'en_US': enUS, 'ar_AR': arAR};
  final placeholder = RegExp(r'@\w+');

  for (final entry in maps.entries) {
    test('${entry.key} translates every delivery code and cancellation string', () {
      final missing = keys.where((k) => (entry.value[k] ?? '').trim().isEmpty).toList();
      expect(missing, isEmpty);
      for (final k in keys) {
        final want = placeholder.allMatches(k).map((m) => m.group(0)).toSet();
        final got = placeholder.allMatches(entry.value[k]!).map((m) => m.group(0)).toSet();
        expect(got, want, reason: k);
      }
    });
  }

  test('every on-demand booking status has its French and Arabic words', () {
    // The booking list, the booking page and the Notification Center show
    // `status.tr`: "Order Assigned" and "Order Ongoing" stayed in English
    // (emulator test, 15 Dec 2026).
    const List<String> statuses = [
      Constant.orderPlaced,
      Constant.orderAccepted,
      Constant.orderRejected,
      Constant.orderCancelled,
      Constant.orderAssigned,
      Constant.orderOngoing,
      Constant.orderCompleted,
    ];
    for (final String status in statuses) {
      expect(enUS[status], isNotNull, reason: 'English for "$status"');
      expect(frFR[status], isNotNull, reason: 'French for "$status"');
      expect(frFR[status], isNot(status), reason: 'French for "$status"');
      expect(arAR[status], isNotNull, reason: 'Arabic for "$status"');
    }
  });

  // Arabic is one of the app's languages: a key without Arabic shows its
  // English in an Arabic screen (343 did until 23 Dec 2026).
  group('Arabic', () {
    // `name@example.com` is an address, not a placeholder.
    final RegExp placeholderIn = RegExp(r'(?<![\w.])@[A-Za-z_]\w*|\{\d*\}|%s');
    List<String> placeholdersOf(String text) => placeholderIn.allMatches(text).map((m) => m[0]!).toList()..sort();

    test('every English word has its Arabic', () {
      final List<String> missing = enUS.keys.where((key) => !arAR.containsKey(key)).toList();
      expect(missing, isEmpty, reason: 'Missing from lib/lang/app_ar.dart:\n${missing.join('\n')}');
    });

    test('no Arabic word is empty, and none is a key English does not have', () {
      expect(arAR.keys.where((key) => arAR[key]!.trim().isEmpty), isEmpty);
      expect(arAR.keys.where((key) => !enUS.containsKey(key)), isEmpty);
    });

    test('an Arabic word keeps the placeholders of its English', () {
      final List<String> wrong = arAR.keys.where((key) => enUS.containsKey(key) && !listEquals(placeholdersOf(arAR[key]!), placeholdersOf(enUS[key]!))).toList();
      expect(wrong, isEmpty, reason: wrong.join('\n'));
    });
  });
}
