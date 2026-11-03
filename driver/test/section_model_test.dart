import 'package:flutter_test/flutter_test.dart';
import 'package:driver/models/section_model.dart';

void main() {
  test('a section without a platform fee is still read', () {
    final section = SectionModel.fromJson({
      'name': 'Shop',
      'adminCommision': {'enable': true, 'type': 'percentage', 'commission': 10},
    });
    expect(section.platformFee, isNull);
    expect(section.name, 'Shop');
    expect(section.adminCommision?.isEnabled, isTrue);
  });

  test('the section\'s commission reads as the panel stores it, and under its older names', () {
    final current = SectionModel.fromJson({
      'adminCommision': {'enable': true, 'type': 'percentage', 'commission': 10},
    }).adminCommision!;
    expect(current.isEnabled, isTrue);
    expect(current.commissionType, 'percentage');
    expect(current.amount, '10');
    final older = SectionModel.fromJson({
      'adminCommision': {'isEnabled': true, 'commissionType': 'fixed', 'fix_commission': 5},
    }).adminCommision!;
    expect(older.isEnabled, isTrue);
    expect(older.commissionType, 'fixed');
    expect(older.amount, '5');
    final off = SectionModel.fromJson({
      'adminCommision': {'enable': false, 'type': 'percentage', 'commission': 10},
    }).adminCommision!;
    expect(off.isEnabled, isFalse);
  });

  test('saved back under the names it was read from the panel with, never empty ones', () {
    final data = SectionModel.fromJson({
      'adminCommision': {'enable': true, 'type': 'percentage', 'commission': 10},
    }).adminCommision!.toJson();
    expect(data, {'commission': '10', 'enable': true, 'type': 'percentage'});
  });

  test('a platform fee is read when it is there', () {
    final section = SectionModel.fromJson({
      'platformFee': {'enable': true, 'fee': 50},
    });
    expect(section.platformFee?.enable, isTrue);
    expect(section.platformFee?.fee, '50');
  });
}
