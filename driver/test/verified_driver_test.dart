import 'package:driver/models/user_model.dart';
import 'package:driver/services/driver_document_status.dart';
import 'package:driver/utils/document_verification.dart';
import 'package:driver/utils/driver_verified_badge.dart';
import 'package:flutter_test/flutter_test.dart';

/// Client point 111: the green badge after the driver's own name on the
/// dashboards and the edit profile hero ([DriverVerifiedBadge.of]):
/// `isDocumentVerify == true`, and for a company driver the computed status
/// this app shows must be verified too.
void main() {
  setUp(DocumentStatusCache.clear);
  tearDown(DocumentStatusCache.clear);

  UserModel platform({bool? verified, bool? auto}) => UserModel(id: 'p1', isDocumentVerify: verified, isAutoVerify: auto);
  UserModel company({bool? verified, bool? auto}) => UserModel(id: 'c1', ownerId: 'owner1', isDocumentVerify: verified, isAutoVerify: auto);

  group('platform driver: the flag decides', () {
    test('flag true -> badge', () {
      expect(DriverVerifiedBadge.of(platform(verified: true)), isTrue);
    });

    test('flag false or absent -> no badge', () {
      expect(DriverVerifiedBadge.of(platform(verified: false)), isFalse);
      expect(DriverVerifiedBadge.of(platform()), isFalse);
    });

    test('a computed status passed in never overrides a platform driver', () {
      expect(DriverVerifiedBadge.of(platform(verified: true), overall: DocumentOverallStatus.pending), isTrue);
      expect(DriverVerifiedBadge.of(platform(verified: false), overall: DocumentOverallStatus.verified), isFalse);
    });

    test("a store's delivery man and a fleet owner: the flag decides", () {
      expect(DriverVerifiedBadge.of(UserModel(id: 's1', vendorID: 'store1', isDocumentVerify: true)), isTrue);
      expect(DriverVerifiedBadge.of(UserModel(id: 's1', vendorID: 'store1', isDocumentVerify: false)), isFalse);
      final UserModel owner = UserModel(id: 'o1', isOwner: true, ownerId: 'o1', isDocumentVerify: true);
      DocumentStatusCache.put('o1', DocumentOverallStatus.pending);
      expect(DriverVerifiedBadge.of(owner), isTrue, reason: 'the owner is not a company driver');
    });
  });

  group('company driver: flag AND the computed status', () {
    test('flag true, computed verified -> badge', () {
      DocumentStatusCache.put('c1', DocumentOverallStatus.verified);
      expect(DriverVerifiedBadge.of(company(verified: true)), isTrue);
      expect(DriverVerifiedBadge.of(company(verified: true), overall: DocumentOverallStatus.verified), isTrue);
    });

    test('flag true, computed pending / action required / not submitted -> no badge', () {
      for (final DocumentOverallStatus s in [DocumentOverallStatus.pending, DocumentOverallStatus.actionRequired, DocumentOverallStatus.notSubmitted]) {
        DocumentStatusCache.put('c1', s);
        expect(DriverVerifiedBadge.of(company(verified: true)), isFalse, reason: s.key);
        DocumentStatusCache.clear();
        expect(DriverVerifiedBadge.of(company(verified: true), overall: s), isFalse, reason: '${s.key} passed in');
      }
    });

    test('a status passed in wins over the cached one', () {
      DocumentStatusCache.put('c1', DocumentOverallStatus.verified);
      expect(DriverVerifiedBadge.of(company(verified: true), overall: DocumentOverallStatus.pending), isFalse);
    });

    test('flag false, computed verified -> no badge', () {
      DocumentStatusCache.put('c1', DocumentOverallStatus.verified);
      expect(DriverVerifiedBadge.of(company(verified: false)), isFalse);
      expect(DriverVerifiedBadge.of(company(verified: false), overall: DocumentOverallStatus.verified), isFalse);
    });

    test('no status computed yet: the flag decides (as the owner screens show it)', () {
      expect(DriverVerifiedBadge.of(company(verified: true)), isTrue);
      expect(DriverVerifiedBadge.of(company(verified: false)), isFalse);
    });

    test('agrees with DocumentVerification.showsVerified whenever the flag is true', () {
      for (final DocumentOverallStatus? s in [null, ...DocumentOverallStatus.values]) {
        DocumentStatusCache.clear();
        if (s != null) DocumentStatusCache.put('c1', s);
        final UserModel u = company(verified: true);
        expect(DriverVerifiedBadge.of(u), DocumentVerification.showsVerified(u), reason: s?.key ?? 'none');
      }
    });
  });

  group('isAutoVerify alone never', () {
    test('auto-verified but documents not approved -> no badge', () {
      expect(DriverVerifiedBadge.of(platform(verified: false, auto: true)), isFalse);
      expect(DriverVerifiedBadge.of(platform(auto: true)), isFalse);
      DocumentStatusCache.put('c1', DocumentOverallStatus.verified);
      expect(DriverVerifiedBadge.of(company(verified: false, auto: true)), isFalse);
    });

    test('from a users document: isAutoVerify true without isDocumentVerify', () {
      expect(DriverVerifiedBadge.of(UserModel.fromJson({'id': 'p1', 'isAutoVerify': true})), isFalse);
      expect(DriverVerifiedBadge.of(UserModel.fromJson({'id': 'p1', 'isAutoVerify': true, 'isDocumentVerify': false})), isFalse);
      expect(DriverVerifiedBadge.of(UserModel.fromJson({'id': 'p1', 'isAutoVerify': false, 'isDocumentVerify': true})), isTrue);
    });
  });

  test('no profile (not loaded yet) -> no badge', () {
    expect(DriverVerifiedBadge.of(null), isFalse);
    expect(DriverVerifiedBadge.of(UserModel()), isFalse);
  });
}
