// Spec F53: "Rate the app" and "Share app" use the store links the admin
// sets in settings/appLinks. lib/utils/app_links.dart is the same file in
// the Customer, Store and Driver apps; its rules are tested here.
import 'package:customer/utils/app_links.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const String _play = 'https://play.google.com/store/apps/details?id=com.spideli.customer';
const String _apple = 'https://apps.apple.com/cm/app/spideli/id6478123456';

Map<String, dynamic> _settings({String play = _play, String apple = _apple, Map<String, dynamic>? messages}) => {
  'apps': {
    'customer': {'playStore': play, 'appStore': apple},
    'driver': {'playStore': '', 'appStore': ''},
    'store': {'playStore': 'https://play.google.com/store/apps/details?id=com.spideli.store', 'appStore': ''},
    'provider': {'playStore': '', 'appStore': ''},
  },
  'shareMessage': messages ?? {'en': 'Get Spideli.', 'fr': 'Prenez Spideli.', 'ar': 'احصل على Spideli.'},
};

AppLinks _customer([Map<String, dynamic>? data]) => AppLinks.fromSettings(data ?? _settings(), AppLinks.customer);

void main() {
  group("the admin's settings", () {
    test('each app reads its own entry', () {
      expect((_customer().playStore, _customer().appStore), (_play, _apple));
      final AppLinks store = AppLinks.fromSettings(_settings(), AppLinks.store);
      expect((store.playStore, store.appStore), ('https://play.google.com/store/apps/details?id=com.spideli.store', ''));
      final AppLinks driver = AppLinks.fromSettings(_settings(), AppLinks.driver);
      expect((driver.playStore, driver.appStore), ('', ''));
    });

    test('no document, no entry, or a value that is not text: no link', () {
      for (final Map<String, dynamic>? data in <Map<String, dynamic>?>[
        null,
        {},
        {'apps': 'x'},
        {'apps': {'customer': 'x'}},
        {'apps': {'customer': {'playStore': 3, 'appStore': null}}, 'shareMessage': {'en': 4, 'fr': '  '}},
      ]) {
        final AppLinks links = AppLinks.fromSettings(data, AppLinks.customer);
        expect((links.playStore, links.appStore, links.shareMessage.isEmpty), ('', '', true), reason: '$data');
      }
    });

    test('links and messages are read without the spaces around them', () {
      final AppLinks links = _customer(_settings(play: ' $_play ', messages: {'en': ' Get Spideli. '}));
      expect(links.playStore, _play);
      expect(links.shareMessage, {'en': 'Get Spideli.'});
    });
  });

  group('the text to share', () {
    test("the message in the app's language, else in English, else the app's own", () {
      expect(_customer().message('fr'), 'Prenez Spideli.');
      expect(_customer().message('ar'), 'احصل على Spideli.');
      expect(_customer().message('de'), 'Get Spideli.');
      expect(_customer().message(null), 'Get Spideli.');
      final AppLinks noEnglish = _customer(_settings(messages: {'en': '  ', 'fr': 'Prenez Spideli.'}));
      expect((noEnglish.message('fr'), noEnglish.message('en')), ('Prenez Spideli.', AppLinks.defaultMessage));
      expect(const AppLinks().message('fr'), AppLinks.defaultMessage);
    });

    test('the message, a blank line, then one line per store', () {
      expect(_customer().shareText('en'), 'Get Spideli.\n\nGoogle Play: $_play\nApp Store: $_apple');
    });

    test('a store with no link is left out; with none, the message alone', () {
      expect(_customer(_settings(apple: '')).shareText('en'), 'Get Spideli.\n\nGoogle Play: $_play');
      expect(_customer(_settings(play: '')).shareText('en'), 'Get Spideli.\n\nApp Store: $_apple');
      expect(_customer(_settings(play: '', apple: '')).shareText('en'), 'Get Spideli.');
      expect(const AppLinks().shareText('en'), AppLinks.defaultMessage);
    });
  });

  group('Rate the app', () {
    final Future<bool> Function(Uri) realOpen = AppLinks.open;
    late List<Uri> tried;

    setUp(() => tried = []);
    tearDown(() => AppLinks.open = realOpen);

    test('Android: the Play Store app on the app page, then the web page', () {
      expect(_customer().rateUris(ios: false), [Uri.parse('market://details?id=com.spideli.customer'), Uri.parse(_play)]);
    });

    test("iPhone: the App Store's review page, then the web page with it", () {
      expect(_customer().rateUris(ios: true), [
        Uri.parse('itms-apps://apps.apple.com/app/id6478123456?action=write-review'),
        Uri.parse('$_apple?action=write-review'),
      ]);
      // A link without a country or a name, and one with a query.
      expect(const AppLinks(appStore: 'https://apps.apple.com/app/id123').rateUris(ios: true).first, Uri.parse('itms-apps://apps.apple.com/app/id123?action=write-review'));
      expect(const AppLinks(appStore: 'https://apps.apple.com/fr/app/spideli/id123?l=en').rateUris(ios: true).last, Uri.parse('https://apps.apple.com/fr/app/spideli/id123?l=en&action=write-review'));
    });

    test("no link for this phone's store, or not an https address: nothing to open", () {
      expect(_customer(_settings(apple: '')).rateUris(ios: true), isEmpty);
      expect(_customer(_settings(play: '')).rateUris(ios: false), isEmpty);
      expect(const AppLinks(playStore: 'play.google.com/store/apps/details?id=x').rateUris(ios: false), isEmpty);
      expect(const AppLinks(playStore: 'http://play.google.com/store/apps/details?id=x').rateUris(ios: false), isEmpty);
    });

    test('a page that is not the store page opens on the web only', () {
      expect(const AppLinks(playStore: 'https://spideli.com/app').rateUris(ios: false), [Uri.parse('https://spideli.com/app')]);
      expect(const AppLinks(appStore: 'https://spideli.com/app').rateUris(ios: true), [Uri.parse('https://spideli.com/app?action=write-review')]);
    });

    test('tries each in turn until one opens (no Play Store: the web page)', () async {
      AppLinks.open = (Uri uri) async {
        tried.add(uri);
        if (uri.scheme == 'market') throw PlatformException(code: 'ACTIVITY_NOT_FOUND');
        return true;
      };
      expect(await _customer().rate(ios: false), isTrue);
      expect(tried, [Uri.parse('market://details?id=com.spideli.customer'), Uri.parse(_play)]);
    });

    test('nothing opens, or no link: false, so the app says the link is not available', () async {
      AppLinks.open = (Uri uri) async {
        tried.add(uri);
        return false;
      };
      expect(await _customer().rate(ios: true), isFalse);
      expect(tried.length, 2);
      tried.clear();
      expect(await _customer(_settings(play: '')).rate(ios: false), isFalse);
      expect(tried, isEmpty);
    });

    test('the phone decides which store', () async {
      AppLinks.open = (Uri uri) async {
        tried.add(uri);
        return true;
      };
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await _customer().rate();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
      await _customer().rate();
      expect(tried, [Uri.parse('itms-apps://apps.apple.com/app/id6478123456?action=write-review'), Uri.parse('market://details?id=com.spideli.customer')]);
    });
  });

  group('settings/appLinks', () {
    late FakeFirebaseFirestore db;

    setUp(() {
      db = FakeFirebaseFirestore();
      AppLinks.db = () => db;
      AppLinks.reset();
    });

    tearDown(AppLinks.reset);

    test('read when asked before the listener has answered; no document, no links', () async {
      expect(AppLinks.heard, isFalse);
      expect((await AppLinks.of(AppLinks.customer)).playStore, '');
      await db.doc('settings/appLinks').set(_settings());
      expect((await AppLinks.of(AppLinks.customer)).playStore, _play);
    });

    test("the listener follows the admin's changes", () async {
      await db.doc('settings/appLinks').set(_settings());
      AppLinks.listen();
      AppLinks.listen();
      await pumpEventQueue();
      expect(AppLinks.heard, isTrue);
      expect((await AppLinks.of(AppLinks.customer)).appStore, _apple);
      await db.doc('settings/appLinks').update({'apps.customer.appStore': ''});
      await pumpEventQueue();
      expect((await AppLinks.of(AppLinks.customer)).appStore, '');
      expect((await AppLinks.of(AppLinks.customer)).shareText('en'), 'Get Spideli.\n\nGoogle Play: $_play');
    });
  });
}
