import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/utils/travel_rules.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Travel's words (APP-SPEC-TR-TRAVEL; design
/// .qa/specs/TRAVEL-DESIGN.md "Repository rules"): every key the module
/// shows is in the English, French and Arabic maps with the English
/// placeholders, the keys the text scanner cannot see too (states, history,
/// the rules' sentences); a sentence key reads as itself in English; French
/// says "un billet" (masculine) and "un départ"; Arabic keeps "Spideli" in
/// Latin letters and a ticket (التذكرة) feminine.
void main() {
  final RegExp placeholder = RegExp(r'(?<![\w.])@[A-Za-z_]\w*');
  List<String> placeholdersOf(String text) => placeholder.allMatches(text).map((m) => m[0]!).toList()..sort();

  /// The keys the rules return (never seen by english_strings_test).
  final List<String> ruleKeys = {
    for (final TrState s in TrState.values) TrRules.stateKey(s),
    for (final TrState s in TrState.values) ?TrRules.stateNoteKey(s),
    for (final String k in [TrHistoryKind.cancel, TrHistoryKind.rebook, TrHistoryKind.reschedule, 'other']) TrRules.historyKey(k),
    TrRules.seatsLeftLabel(0).$1,
    TrRules.seatsLeftLabel(5).$1,
    TrRules.passengersLabel(1).$1,
    TrRules.passengersLabel(3).$1,
    TrRules.notOnSaleKey,
    TrRules.fullKey,
    TrRules.departureMissingKey,
    TrRules.ticketMissingKey,
    TrRules.cannotCancelKey,
    TrRules.cannotChangeKey,
    TrRules.cannotRebookKey,
    TrRules.openFailedKey,
    TrRules.noSectionKey,
    '@hours h @minutes',
    '@hours h',
    '@minutes min',
    'tr_class_full',
    'tr_departure_label',
    'tr_arrival_label',
    'tr_day',
    'tr_valid_until',
    'tr_company',
    'tr_passengers',
    'tr_seats_left',
    'tr_seats_left_one',
    'tr_arrives_plus_days_one',
  }.toList();

  /// The sentences of the module's screens and website pages.
  const List<String> sentences = [
    'Book a bus ticket',
    'My bus tickets',
    'Bus ticket',
    'Choose a city',
    'Search a city',
    'No city found.',
    'Swap the cities',
    'See the departures',
    'Routes served',
    'Departures on @date',
    'Departures in @region',
    '1 departure',
    '@n departures',
    'No departure for this day. Try another date.',
    'Choose where you leave from and where you go.',
    'No bus route is open in your region yet.',
    'Could not load the departures. Check your connection and try again.',
    'Could not load the routes. Check your connection and try again.',
    'Log in to book a bus ticket.',
    'Please log in to book a bus ticket',
    'Spideli Travel is not open yet.',
    'Choose',
    'arrives @time',
    'arrives @time (+1)',
    'arrives @time (+2)',
    'arrives @time (+@days)',
    '@amount per passenger',
    'Book',
    'Classes',
    'Class',
    "One ticket for all the passengers, each with their seat number. Tickets are not refunded: you can cancel and rebook, or change the departure on the same route, until the end of the validity (the company's fees apply).",
    'You choose the class and the passengers on the next page, then pay.',
    'This departure was cancelled by the company.',
    'This departure has left.',
    'Could not load this departure. Check your connection and try again.',
    'If you already paid, your ticket shows in My bus tickets, even if you leave.',
    'Your ticket is booked. Show its QR code at boarding.',
    'No bus tickets yet',
    'The tickets you book show here.',
    'Could not load your tickets. Check your connection and try again.',
    '1 passenger',
    '@n passengers',
    'Seat @n',
    'Show this code at boarding',
    'Saved copy — you are offline',
    'Change the departure',
    'Rebook',
    'Cancel the ticket',
    'Cancel this ticket?',
    "It is not refunded: you can rebook it (with the company's fee) until the end of its validity.",
    'Keep the ticket',
    'Changes to this ticket',
    'Paid @amount',
    'New departure: @label',
    'Your ticket is cancelled. You can rebook it until @date.',
    'Your ticket is cancelled. You can rebook it until the end of its validity.',
    'Your ticket was changed: your passengers have new seat numbers.',
    'If you already cancelled the ticket, it shows as cancelled, even if you leave.',
    'If you already changed the ticket, it shows the new departure, even if you leave.',
    'Could not load this ticket. Check your connection and try again.',
  ];

  /// Words of other modules the Travel screens show too.
  const List<String> reused = [
    '@n left',
    'Book and pay',
    'Duration',
    'Price',
    'Amount paid',
    'Leaving from',
    'Going to',
    'Today',
    'Tomorrow',
    'Choose a day',
    'Search',
    'Ticket code',
    'Ticket QR code',
    'Log In',
    'Cancel',
    'Retry',
    'Please wait...',
    'All regions',
    'Fee',
    'Code',
    'Leave this page?',
    'Could not open this page.',
    'This page is not available right now. Nothing was changed.',
    'The website did not answer. Please try again in a moment.',
  ];

  final List<String> all = [...ruleKeys, ...sentences, ...reused];

  test('the rules return the keys of the design', () {
    expect(ruleKeys.where((k) => k.startsWith('tr_state_')).toList(),
        ['tr_state_booked', 'tr_state_missed', 'tr_state_used', 'tr_state_cancelled', 'tr_state_expired', 'tr_state_refunded', 'tr_state_other']);
    expect(ruleKeys.where((k) => k.startsWith('tr_history_')).toList(), ['tr_history_cancel', 'tr_history_rebook', 'tr_history_reschedule', 'tr_history_other']);
    expect(ruleKeys, containsAll(['tr_class_full', '@n left', '1 passenger', '@n passengers']));
  });

  test('every key is in English, French and Arabic, with the English placeholders', () {
    final Map<String, Map<String, String>> maps = {'en': enUS, 'fr': frFR, 'ar': arAR};
    final List<String> wrong = [
      for (final String key in all)
        for (final MapEntry<String, Map<String, String>> m in maps.entries)
          if (m.value[key] == null)
            '${m.key}: missing "$key"'
          else if (!listEquals(placeholdersOf(m.value[key]!), placeholdersOf(enUS[key] ?? key)))
            '${m.key}: placeholders of "$key"',
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('a sentence key reads as itself in English; the code-style keys say what the spec says', () {
    final List<String> notItself = [
      for (final String key in [...sentences, ...ruleKeys.where((k) => !k.startsWith('tr_'))])
        if (enUS[key] != key) key,
    ];
    expect(notItself, isEmpty);
    expect([for (final TrState s in TrState.values) enUS[TrRules.stateKey(s)]], ['Booked', 'Missed, to rebook', 'Used', 'Cancelled, to rebook', 'Expired', 'Refunded', 'Other']);
    expect([enUS['tr_history_cancel'], enUS['tr_history_rebook'], enUS['tr_history_reschedule']], ['Cancelled', 'Rebooked', 'Departure changed']);
    expect([enUS['tr_class_full'], enUS['tr_valid_until'], enUS['tr_company'], enUS['tr_passengers']], ['Full', 'Valid until @date', 'Company', 'Passengers']);
    expect([enUS['tr_seats_left'], enUS['tr_seats_left_one']], ['@n left', '1 left'], reason: 'spec 3.1: "{n} left"');
  });

  test('French: "un billet" (masculine), "un départ"; no English left', () {
    expect([for (final TrState s in TrState.values) frFR[TrRules.stateKey(s)]],
        ['Réservé', 'Manqué, à réserver à nouveau', 'Utilisé', 'Annulé, à réserver à nouveau', 'Expiré', 'Remboursé', 'Autre']);
    expect([frFR['Bus ticket'], frFR['My bus tickets'], frFR['tr_departure_label'], frFR['Seat @n']], ['Billet de bus', 'Mes billets de bus', 'Départ', 'Place @n']);
    final RegExp english = RegExp(r"\b(the|your|you|with|will|this|that|please|have|has|been|should|and|for|are|was|not|can|than|their|our|from|when|after|before|must)\b", caseSensitive: false);
    final List<String> wrong = [
      for (final String key in all)
        if (frFR[key] != null && frFR[key] != key && english.hasMatch(frFR[key]!.replaceAll(RegExp(r'@\w+'), ''))) key,
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    // A ticket is masculine: never a feminine participle for it.
    for (final String key in [for (final TrState s in TrState.values) TrRules.stateKey(s), 'tr_history_cancel', 'tr_history_rebook']) {
      expect(RegExp(r'ée\b').hasMatch(frFR[key]!), isFalse, reason: key);
    }
  });

  test('Arabic: "Spideli" in Latin letters wherever English names it; a ticket\'s state agrees with التذكرة (feminine)', () {
    final List<String> wrong = [
      for (final String key in all)
        if (arAR[key] != null && (enUS[key] ?? key).contains('Spideli') && !arAR[key]!.contains('Spideli')) key,
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect([arAR['tr_state_booked'], arAR['tr_state_used'], arAR['tr_valid_until']], ['محجوزة', 'مستخدمة', 'صالحة حتى @date']);
    expect(arAR['tr_departure_label'], isNot(arAR['Departure']), reason: 'a bus departure is a time, not a starting point');
  });

  test('the seats left read as seats free, not as "only n more" (review 22 Dec 2026)', () {
    // The events' "@n left" is "Plus que @n" in French: "Plus que 40" on a
    // departure whose 40 seats are all free read as scarcity.
    expect([frFR['tr_seats_left'], frFR['tr_seats_left_one']], ['@n places libres', '1 place libre']);
    expect([arAR['tr_seats_left'], arAR['tr_seats_left_one']], ['المقاعد المتاحة: @n', 'مقعد واحد متاح']);
  });

  test('Arabic: a "+" before a digit is never left bare (right to left it reads "1+")', () {
    final RegExp bare = RegExp(r'\+\d');
    final List<String> wrong = [for (final String key in all) if (arAR[key] != null && bare.hasMatch(arAR[key]!)) key];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect(arAR['arrives @time (+1)'], contains('اليوم التالي'));
  });

  test('Arabic: "even if you leave" names the page (المغادرة alone reads as the bus leaving)', () {
    for (final String key in [
      'If you already paid, your ticket shows in My bus tickets, even if you leave.',
      'If you already cancelled the ticket, it shows as cancelled, even if you leave.',
      'If you already changed the ticket, it shows the new departure, even if you leave.',
    ]) {
      expect(arAR[key], contains('مغادرة الصفحة'), reason: key);
      expect(frFR[key], contains('quittez la page'), reason: key);
    }
  });

  test('Arabic: the buttons and choices of the Travel screens are verbal nouns, never an imperative to a man', () {
    final RegExp masculine = RegExp(r'^(احجز|اختر|أرسل|ابحث|ادفع|ألغ|غيّر|اعرض)\s');
    final List<String> wrong = [for (final String key in all) if (arAR[key] != null && masculine.hasMatch(arAR[key]!)) '$key: ${arAR[key]}'];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect([arAR['Book and pay'], arAR['Choose a day']], ['حجز ودفع', 'اختيار يوم']);
  });
}
