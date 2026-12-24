import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/carpool_model.dart' show CpDocUpload;
import 'package:customer/models/commodities_model.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Commodities' words (APP-SPEC-CO-COMMODITIES; design
/// .qa/specs/COMMODITIES-DESIGN.md "Texts"): every key the module shows is in
/// the English, French and Arabic maps with the English placeholders, the
/// keys the text scanner cannot see too (statuses, deal labels, the rules'
/// sentences); a sentence key reads as itself in English; French says a post
/// "annonce", an interest "proposition", never "intérêts"; Arabic keeps
/// "Spideli" in Latin letters.
void main() {
  final RegExp placeholder = RegExp(r'(?<![\w.])@[A-Za-z_]\w*');
  List<String> placeholdersOf(String text) => placeholder.allMatches(text).map((m) => m[0]!).toList()..sort();

  /// The keys the rules return (never seen by english_strings_test).
  final DateTime now = DateTime(2026, 12, 22);
  final List<String> ruleKeys = {
    for (final String s in [...ComStatus.all, 'frozen']) ComRules.statusKey(s),
    for (final String s in [...ComInterestStatus.all, '']) ComRules.interestKey(s),
    for (final ComDocState s in ComDocState.values) ComRules.docStateKey(s),
    for (final String status in [...ComDealStatus.all, 'frozen'])
      for (final String uid in ['buyer', 'seller'])
        for (final ComDeal d in [
          ComDeal.fromJson({'buyerId': 'buyer', 'sellerId': 'seller', 'status': status, 'payment': 'spideli', 'amount': 100, 'fee': {'type': 'fixed', 'value': 5}, 'refunded': 100}, id: 'd'),
          ComDeal.fromJson({'buyerId': 'buyer', 'sellerId': 'seller', 'status': status, 'payment': 'outside', 'amount': 100}, id: 'd'),
        ])
          ComRules.dealLabel(d, uid).$1,
    ComRules.noRegionKey,
    ComRules.docsNeededKey,
    ComRules.docsNeededForInterestKey,
    ComRules.docsCheckingKey,
    ComRules.docsRefusedKey,
    ComRules.docsApprovedKey,
    ComRules.notAvailableKey,
    ComRules.ownPostKey,
    ComRules.alreadyInterestedKey,
    ComRules.cannotChangeKey,
    ComRules.cannotWithdrawKey,
    ComRules.notToPayKey,
    ComRules.openFailedKey,
    ComRules.photoTooBigKey,
    ComRules.photoTypeKey,
    ComRules.approvedLockedKey,
    ComRules.backMissingKey,
    'com_tab_available',
    'com_tab_needs',
    'com_badge_available',
    'com_badge_need',
    'com_badge_product',
    'com_badge_service',
    'com_doc_refused',
    'com_withdraw_post',
  }.toList();

  /// The sentences of the module's screens and website pages.
  const List<String> sentences = [
    'Commodities',
    'My Commodities',
    'Account verification',
    'Verify my account',
    'Post',
    'Post an offer or a need',
    'Offers and needs of raw materials, checked by Spideli.',
    'Nobody interested yet',
    '1 person interested',
    '@n people interested',
    'Your region: @region',
    'Posts in @region',
    'All regions',
    'Log in to see the offers and needs.',
    'Log in to show your interest.',
    'Please log in to use Commodities',
    'Kind',
    'Product',
    'Choose a product',
    'Search a product',
    'Any product',
    'Search a code, a title, a product or a city',
    'No offers in your region yet',
    'No needs in your region yet',
    'No offers yet',
    'No needs yet',
    'Spideli publishes each post once it has checked it.',
    'Could not load the posts. Check your connection and try again.',
    'Quality',
    'Place',
    'Valid until @date',
    'What is offered',
    'What is looked for',
    "I'm interested",
    'You are interested',
    'Only Spideli sees your price and your details. Spideli contacts you to make the deal.',
    'Edit my post',
    'Extend my post',
    'Withdraw my post',
    'Target price',
    'Target price: @price',
    '@amount / @unit',
    '@amount per unit',
    'My posts',
    'My interests',
    'My deals',
    'You buy',
    'You sell',
    'You receive @amount',
    'Through Spideli',
    'Outside Spideli',
    'No posts yet',
    'No interests yet',
    'No deals yet',
    'The offers and needs you post show here.',
    'The posts you are interested in show here.',
    'The deals Spideli makes for you show here.',
    'Could not load your commodities. Check your connection and try again.',
    'Withdraw this post?',
    'Your post will no longer be published.',
    'Pay the deal',
    'Leave this page?',
    'Could not open this page.',
    'This page is not available right now. Nothing was changed.',
    'The website did not answer. Please try again in a moment.',
    'If you already sent your interest, the post shows it, even if you leave.',
    'If you already sent your post, it shows in My Commodities, even if you leave.',
    'If you already saved your changes, your post shows them, even if you leave.',
    'If you already withdrew your post, it shows as cancelled in My Commodities, even if you leave.',
    'If you already paid, the deal shows it in My Commodities once the payment is confirmed, even if you leave.',
    'Your post @code is sent. Spideli checks it before it is published.',
    'Your post is sent. Spideli checks it before it is published.',
    "Your post is sent back to Spideli's check.",
    'Your post is extended until @date.',
    'Your post is updated.',
    'Your post is withdrawn.',
    'Payment received. Spideli holds the money until the deal is done.',
    'This deal was cancelled.',
    'Your interest is sent. Spideli contacts you to make the deal.',
    'Spideli checks them before you post or show your interest.',
    'Send for verification',
    'JPG, PNG or WEBP, up to 8 MB',
  ];

  /// Words of other modules the Commodities screens show too.
  const List<String> reused = [
    'Price on request',
    'Price per unit',
    'Quantity',
    'Description',
    'Message',
    'Details',
    'Photos',
    'Region',
    'City',
    'Filters',
    'Clear the filters',
    'Apply',
    'All',
    'No match.',
    'Try other words.',
    'Log In',
    'Cancel',
    'Edit',
    'Extend',
    'Withdraw',
    'Pay',
    'Amount',
    'Fee',
    'Unit',
    'Service',
    'Your price',
    'Your proposal',
    'Code',
    'Retry',
    'Please wait...',
    'Leave',
    'Stay',
    'Send again',
    'Reason: @reason',
    'Approved',
    'Refused',
    'Not sent',
    'Waiting for review',
    'Front of the document',
    'Back of the document',
    'Take a photo',
    'Choose from the gallery',
    'Document sent. Spideli reviews it soon.',
    'Spideli asks for no document yet.',
    'Could not load the documents. Check your connection and try again.',
  ];

  final List<String> all = [...ruleKeys, ...sentences, ...reused];

  test('the rules return the keys of the design', () {
    expect(ruleKeys.where((k) => k.startsWith('com_deal_')).toSet(), {
      'com_deal_wait_your_payment',
      'com_deal_wait_buyer_payment',
      'com_deal_agreed_outside',
      'com_deal_agreed_fee',
      'com_deal_paid_held',
      'com_deal_paid_receive',
      'com_deal_settled',
      'com_deal_settled_wallet',
      'com_deal_cancelled',
      'com_deal_cancelled_refunded',
    });
    expect(ruleKeys, containsAll(['com_status_other', 'com_interest_new', 'com_interest_chosen', 'com_interest_declined', 'com_item_expired']));
    expect(ComRules.docState(false, const {'x': CpDocUpload(documentId: 'x', frontImage: 'f')}, const ['x']), ComDocState.checking);
    expect(ComRules.displayStatus(ComItem(id: 'a', status: 'open', validUntil: now), now), ComStatus.expired);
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

  test('a sentence key reads as itself in English; the code-style keys say what the design says', () {
    final List<String> notItself = [
      for (final String key in sentences)
        if (enUS[key] != key) key,
    ];
    expect(notItself, isEmpty);
    expect([enUS['com_tab_available'], enUS['com_tab_needs'], enUS['com_badge_need'], enUS['com_item_waiting'], enUS['com_item_refused'], enUS['com_interest_new']],
        ['Available', 'Needs', 'Need', 'Being checked', 'Not published', 'Sent to Spideli']);
    expect(enUS['com_deal_paid_receive'], 'Paid, held by Spideli; you receive @amount');
  });

  test('French: a post is "une annonce", an interest "une proposition", a deal "une transaction"', () {
    expect([frFR['Commodities'], frFR['My Commodities'], frFR['My posts'], frFR['My interests'], frFR['My deals']],
        ['Matières premières', 'Mes matières premières', 'Mes annonces', 'Mes propositions', 'Mes transactions']);
    expect([frFR['com_tab_available'], frFR['com_tab_needs'], frFR['com_badge_available'], frFR['com_badge_need'], frFR["I'm interested"]], ['Offres', 'Besoins', 'Offre', 'Besoin', "Ça m'intéresse"]);
    expect([frFR['com_item_open'], frFR['com_item_expired'], frFR['com_item_cancelled'], frFR['com_item_settled'], frFR['com_item_refused']], ['Publiée', 'Expirée', 'Annulée', 'Terminée', 'Non publiée']);
    final RegExp english = RegExp(r"\b(the|your|you|with|will|this|that|please|have|has|been|should|and|for|are|was|not|can|than|their|our|from|when|after|before|must)\b", caseSensitive: false);
    final List<String> wrong = [
      for (final String key in all)
        if (frFR[key] != null && frFR[key] != key && (english.hasMatch(frFR[key]!.replaceAll(RegExp(r'@\w+'), '')) || RegExp(r'intérêts', caseSensitive: false).hasMatch(frFR[key]!))) key,
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('Arabic: "Spideli" in Latin letters wherever English names it; never the bank\'s interest', () {
    final List<String> wrong = [
      for (final String key in all)
        if (arAR[key] != null && (((enUS[key] ?? key).contains('Spideli') && !arAR[key]!.contains('Spideli')) || arAR[key]!.contains('الفائدة'))) key,
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect([arAR['Commodities'], arAR['com_tab_available'], arAR['com_tab_needs'], arAR["I'm interested"]], ['السلع', 'العروض', 'الطلبات', 'إبداء الاهتمام']);
  });

  test('gender and meaning: a deal (الصفقة, une transaction) is feminine, a document masculine; Withdraw is the post\'s', () {
    // Arabic: a deal's label agrees with الصفقة (feminine), never the post's
    // masculine words (مكتمل, ملغى, مدفوع).
    for (final String key in ['com_deal_paid_held', 'com_deal_paid_receive', 'com_deal_settled', 'com_deal_settled_wallet', 'com_deal_cancelled', 'com_deal_cancelled_refunded']) {
      expect(RegExp(r'(مكتمل|ملغى|مدفوع)(?!ة)').hasMatch(arAR[key]!), isFalse, reason: key);
    }
    expect([arAR['com_deal_settled'], arAR['com_deal_cancelled']], ['مكتملة', 'ملغاة']);
    // French: "le document" (masculine) where the shared "Refused" is feminine.
    expect(frFR['com_doc_refused'], 'Refusé');
    expect(enUS['com_doc_refused'], enUS['Refused']);
    // French: the refund and the payout are a "somme" / "remboursement", not
    // the transaction itself.
    expect(frFR['com_deal_settled_wallet'], contains('somme versée'));
    expect(frFR['com_deal_cancelled_refunded'], contains('remboursement'));
    // Arabic: withdrawing a post, not money (the shared "Withdraw" is سحب).
    expect(enUS['com_withdraw_post'], 'Withdraw');
    expect(frFR['com_withdraw_post'], 'Retirer');
    expect(arAR['com_withdraw_post'], contains('الإعلان'));
  });
}
