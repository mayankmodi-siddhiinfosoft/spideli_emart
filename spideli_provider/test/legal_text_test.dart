import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/utils/legal_text.dart';

/// Spec F51: each app shows its own Terms and Privacy Policy, else the
/// Customers texts. The same tests in the customer, driver, store and provider
/// apps (lib/utils/legal_text.dart is one file).
void main() {
  test('each app has its own field; the Customers field has no suffix', () {
    expect(LegalText.field(LegalText.customers, privacy: false), 'terms_and_condition');
    expect(LegalText.field(LegalText.customers, privacy: true), 'privacy_policy');
    expect(LegalText.field(LegalText.drivers, privacy: false), 'terms_and_condition_driver');
    expect(LegalText.field(LegalText.drivers, privacy: true), 'privacy_policy_driver');
    expect(LegalText.field(LegalText.stores, privacy: false), 'terms_and_condition_store');
    expect(LegalText.field(LegalText.stores, privacy: true), 'privacy_policy_store');
    expect(LegalText.field(LegalText.providers, privacy: false), 'terms_and_condition_provider');
    expect(LegalText.field(LegalText.providers, privacy: true), 'privacy_policy_provider');
    expect((LegalText.termsDoc, LegalText.privacyDoc, LegalText.acceptedAtField), ('termsAndConditions', 'privacyPolicy', 'termsAcceptedAt'));
  });

  group('the text an app shows', () {
    const Map<String, dynamic> terms = {
      'terms_and_condition': '<p>For customers</p>',
      'terms_and_condition_driver': '<p>For drivers</p>',
      'terms_and_condition_store': '<p><br></p>',
      'terms_and_condition_provider': '',
    };

    test('its own text when the admin wrote one', () {
      expect(LegalText.pick(terms, LegalText.drivers, privacy: false), '<p>For drivers</p>');
      expect(LegalText.pick(terms, LegalText.customers, privacy: false), '<p>For customers</p>');
    });

    test('else the Customers text: an empty paragraph, "", missing, not text', () {
      expect(LegalText.pick(terms, LegalText.stores, privacy: false), '<p>For customers</p>');
      expect(LegalText.pick(terms, LegalText.providers, privacy: false), '<p>For customers</p>');
      const String customers = '<p>For customers</p>';
      expect(LegalText.pick(const {'terms_and_condition': customers}, LegalText.drivers, privacy: false), customers);
      expect(LegalText.pick(const {'terms_and_condition': customers, 'terms_and_condition_driver': null}, LegalText.drivers, privacy: false), customers);
      expect(LegalText.pick(const {'terms_and_condition': customers, 'terms_and_condition_driver': 42}, LegalText.drivers, privacy: false), customers);
      expect(LegalText.pick(const {'terms_and_condition': customers, 'terms_and_condition_store': '<p>&nbsp;</p>'}, LegalText.stores, privacy: false), customers);
    });

    test('the Privacy Policy reads its own fields', () {
      const Map<String, dynamic> privacy = {
        'privacy_policy': '<p>Customers privacy</p>',
        'privacy_policy_store': '<p>Stores privacy</p>',
        'terms_and_condition_driver': '<p>Drivers terms</p>',
      };
      expect(LegalText.pick(privacy, LegalText.stores, privacy: true), '<p>Stores privacy</p>');
      expect(LegalText.pick(privacy, LegalText.drivers, privacy: true), '<p>Customers privacy</p>');
      expect(LegalText.pick(privacy, LegalText.providers, privacy: true), '<p>Customers privacy</p>');
      expect(LegalText.pick(privacy, LegalText.customers, privacy: true), '<p>Customers privacy</p>');
    });

    test('nothing written anywhere: empty, for the screen to say so', () {
      expect(LegalText.pick(null, LegalText.drivers, privacy: false), '');
      expect(LegalText.pick(const {}, LegalText.stores, privacy: true), '');
      expect(LegalText.pick(const {'terms_and_condition_provider': '<p><br></p>'}, LegalText.providers, privacy: false), '');
      expect(LegalText.pick(const {'terms_and_condition': 7}, LegalText.customers, privacy: false), '');
      // The Customers app shows its own field as it is; the screen then sees
      // that an empty paragraph shows nothing.
      expect(LegalText.hasContent(LegalText.pick(const {'terms_and_condition': '<p><br></p>'}, LegalText.customers, privacy: false)), isFalse);
    });
  });

  group('whether the admin\'s text shows anything', () {
    test('nothing to read', () {
      for (final String? html in const [
        null,
        '',
        '   \n',
        '<p><br></p>',
        '<p></p>',
        '<p><br/></p>',
        '<p><br data-mce-bogus="1"></p>',
        '<div><span> </span></div>',
        '<p>&nbsp;</p>',
        '<p>&nbsp; &#160; &#xA0; &#x00a0; &ensp;&emsp;&thinsp;</p>',
        '<p>&zwnj;&zwj;&#8203;&#x200b;</p>',
        '<p>\u200B\u200C\u2060\uFEFF</p>',
        '<!-- draft --><p><br></p>',
        '<style>p { color: red; }</style>',
        '<SCRIPT>alert(1)</SCRIPT >',
      ]) {
        expect(LegalText.hasContent(html), isFalse, reason: '$html');
      }
    });

    test('something to read', () {
      for (final String html in const [
        'Plain text',
        '<p>Terms</p>',
        '<h1>1. Use of the app</h1>',
        '<p>&amp;</p>',
        '<p>&eacute;t&eacute;</p>',
        '<p dir="rtl">الشروط</p>',
        '<img src="https://example.com/terms.png">',
        '<p><IMG SRC="a.png"/></p>',
        '<!-- note --><p>Kept</p>',
        '<style>p { color: red; }</style><p>Kept</p>',
      ]) {
        expect(LegalText.hasContent(html), isTrue, reason: html);
      }
    });
  });
}
