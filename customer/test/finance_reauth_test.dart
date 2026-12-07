import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

class _Info extends Fake implements UserInfo {
  @override
  String get providerId => 'oidc.linkedin';
}

class _Token extends Fake implements IdTokenResult {
  _Token(this.authTime);

  @override
  final DateTime? authTime;

  @override
  String? get signInProvider => 'oidc.linkedin';
}

class _Credential extends Fake implements UserCredential {}

class _User extends Fake implements User {
  _User(this.signedInAt);

  final DateTime signedInAt;
  int reauths = 0;
  final List<bool> refreshes = [];

  @override
  List<UserInfo> get providerData => [_Info()];

  @override
  String? get email => null;

  @override
  String? get phoneNumber => null;

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async => _Token(signedInAt);

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    refreshes.add(forceRefresh);
    return 'TOKEN';
  }

  @override
  Future<UserCredential> reauthenticateWithProvider(AuthProvider provider) async {
    reauths++;
    return _Credential();
  }
}

/// Confirming who the customer is: a recent sign-in is enough for Finance,
/// never for deleting the account (spec F30).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<_User> confirm(Duration age, {required bool force}) async {
    final user = _User(DateTime.now().subtract(age));
    FinanceReauth.currentUser = () => user;
    expect(await FinanceReauth.confirm(force: force), isTrue);
    return user;
  }

  test('Finance: not asked again after a recent sign-in', () async {
    final user = await confirm(const Duration(minutes: 1), force: false);
    expect(user.reauths, 0);
    expect(user.refreshes, isEmpty);
    expect((await confirm(const Duration(minutes: 5), force: false)).reauths, 1);
  });

  test('deleting the account: always asked, then a new token', () async {
    final user = await confirm(const Duration(seconds: 5), force: true);
    expect(user.reauths, 1);
    expect(user.refreshes, [true]);
  });

  test('the way the user signed in this time first, else the first the account has', () {
    String? method(String? signedInWith, Set<String> providers, {bool hasEmail = true, bool hasPhone = true}) =>
        FinanceReauth.method(signedInWith: signedInWith, providers: providers, hasEmail: hasEmail, hasPhone: hasPhone);
    expect(method('google.com', {'password', 'google.com'}), 'google.com');
    expect(method('password', {'password', 'google.com'}), 'password');
    expect(method('oidc.linkedin', {'password', 'oidc.linkedin'}), 'oidc.linkedin');
    // Unknown, or a way the account no longer has.
    expect(method(null, {'google.com', 'password'}), 'password');
    expect(method('apple.com', {'google.com'}), 'google.com');
    expect(method('custom', {'phone', 'apple.com'}), 'phone');
    expect(method('password', {'password', 'apple.com'}, hasEmail: false), 'apple.com');
    expect(method('phone', {'phone'}, hasPhone: false), isNull);
    expect(method(null, {'oidc.linkedin'}), 'oidc.linkedin');
    expect(method(null, {}), isNull);
  });

  test('signed out: no', () async {
    FinanceReauth.currentUser = () => null;
    expect(await FinanceReauth.confirm(force: true), isFalse);
  });
}
