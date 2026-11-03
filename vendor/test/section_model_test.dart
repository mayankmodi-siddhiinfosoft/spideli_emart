import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/models/section_model.dart';

void main() {
  test('a section without a platform fee is still read, with its commission', () {
    final section = SectionModel.fromJson({
      'adminCommision': {'enable': true, 'type': 'percentage', 'commission': 10},
    });
    expect(section.platformFee, isNull);
    expect(section.adminCommision?.isEnabled, isTrue);
  });

  test('a platform fee is read when it is there', () {
    final section = SectionModel.fromJson({
      'platformFee': {'enable': true, 'fee': 50},
    });
    expect(section.platformFee?.enable, isTrue);
    expect(section.platformFee?.fee, '50');
  });
}
