import 'package:customer/utils/region_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A first start with Firestore unreachable: the read falls back to the
/// device cache (empty on a fresh install) without an error.
void main() {
  test('a read from the server always replaces what is held', () {
    expect(RegionService.keepsSnapshot(fromCache: false, empty: false), isTrue);
    expect(RegionService.keepsSnapshot(fromCache: false, empty: true), isTrue, reason: 'the server says there are none');
  });

  test('a read from the cache replaces it only when it holds something', () {
    expect(RegionService.keepsSnapshot(fromCache: true, empty: false), isTrue);
    expect(RegionService.keepsSnapshot(fromCache: true, empty: true), isFalse, reason: 'an empty cache never wipes regions read earlier');
  });
}
