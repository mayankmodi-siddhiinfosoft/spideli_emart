import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/model/sectionModel.dart';

void main() {
  test('nearByRadius may be a number, text or missing: reading a section never throws (it runs at sign-in)', () {
    expect(SectionModel.fromJson({'nearByRadius': 5000}).nearByRadius, 5000);
    expect(SectionModel.fromJson({'nearByRadius': 5000.0}).nearByRadius, 5000);
    expect(SectionModel.fromJson({'nearByRadius': '5000'}).nearByRadius, 5000);
    expect(SectionModel.fromJson(<String, dynamic>{}).nearByRadius, 50000);
    expect(SectionModel.fromJson({'nearByRadius': ''}).nearByRadius, 50000);
    expect(SectionModel.fromJson({'nearByRadius': double.nan}).nearByRadius, 50000);
  });
}
