import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/utils/cancel_reasons.dart';

/// A cancellation reason is the free-text "Other" by its own code. Its label
/// is the admin's wording and decides only for an entry saved without a
/// code: a label "Other" over the code "kitchen" made that entry demand
/// typed text and save `cancelReasonCode` "other" instead of "kitchen". The
/// customer, driver and provider apps already read it so.
void main() {
  const List<String> defaults = ['Item out of stock', 'Too busy', 'Other'];

  group('one entry', () {
    test('an entry with a code keeps it, whatever its label says', () {
      final CancelReasonOption? option = parseCancelReasonEntry({'code': 'kitchen', 'label': 'Other'});
      expect(option, const CancelReasonOption(code: 'kitchen', label: 'Other'));
      expect(option!.isOther, isFalse);
      // An id or value is a code too.
      expect(parseCancelReasonEntry({'id': 'r7', 'label': 'other'})!.code, 'r7');
      expect(parseCancelReasonEntry({'value': 'late', 'text': 'OTHER'})!.code, 'late');
    });

    test('the code "other" is the free-text entry, with the admin\'s label (in any language)', () {
      for (final String label in ['Something else', 'Autre', 'أخرى', 'Other']) {
        final CancelReasonOption option = parseCancelReasonEntry({'code': 'other', 'label': label})!;
        expect(option.isOther, isTrue, reason: label);
        expect(option.label, label);
      }
      expect(parseCancelReasonEntry({'code': 'OTHER', 'label': 'Autre raison'})!.code, CancelReasonOption.otherCode);
    });

    test('saved without a code, the label still decides, as before', () {
      expect(parseCancelReasonEntry({'label': 'Other'})!.isOther, isTrue);
      expect(parseCancelReasonEntry({'reason': ' other '})!.isOther, isTrue);
      expect(parseCancelReasonEntry({'label': 'Store closed'}), const CancelReasonOption(code: 'Store closed', label: 'Store closed'));
      // A plain string, as the app always wrote the list.
      expect(parseCancelReasonEntry('Other')!.isOther, isTrue);
      expect(parseCancelReasonEntry('Too busy')!.isOther, isFalse);
    });
  });

  test('the list: the admin\'s entry keeps its code, and the free-text Other is still last', () {
    final List<CancelReasonOption> list = parseCancelReasons({
      'vendor': [
        {'code': 'closed', 'label': 'Store closed'},
        {'code': 'kitchen', 'label': 'Other'},
        {'code': 'other', 'label': 'Something else'},
      ],
    }, defaults: defaults);
    expect([for (final o in list) o.code], ['closed', 'kitchen', 'other']);
    expect([for (final o in list) o.label], ['Store closed', 'Other', 'Something else']);
    expect([for (final o in list) o.isOther], [false, false, true]);
  });

  test('a list of only code-less "Other" still falls back to the defaults', () {
    final List<CancelReasonOption> list = parseCancelReasons({
      'reasons': [
        {'label': 'Other'},
      ],
    }, defaults: defaults);
    expect([for (final o in list) o.label], defaults);
    expect(list.last.code, CancelReasonOption.otherCode);
  });
}
