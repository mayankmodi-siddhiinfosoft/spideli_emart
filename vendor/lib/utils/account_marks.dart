// Spideli F33 in the Store app (APP-SPEC-F33-BADGES.md section 4): the badge
// after the name of a person named on a record (an order's customer and
// driver, a dine-in guest, a chat's customer, a subscriber), read through
// AccountStatus (lib/utils/account_status.dart).
//
// One Future per person, shared by every name on screen and kept across
// rebuilds, so a list row does not lose its badge each time it is built
// again. An answer of "no badge" (offline, refused, signed out) is not kept:
// the next build asks AccountStatus again, which tries again after its own
// delay. Unit tested in `test/account_marks_test.dart`.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/utils/account_status.dart';

/// Which rule gives a person's green or grey badge (F33 section 3).
enum PersonRule {
  /// A customer: Finance KYC (`AccountStatus.customer`).
  customer,

  /// A driver, company, provider or store owner: `isDocumentVerify`
  /// (`AccountStatus.documents`).
  documents,
}

abstract final class AccountMarks {
  static final Map<String, Future<AccountMark>> _pending = {};
  static final Map<String, AccountMark> _known = {};

  static String _key(PersonRule rule, String? id) => '${rule.name}/${(id ?? '').trim()}';

  /// The mark of [id] under [rule]: the same Future for every caller until it
  /// answers [AccountMark.none].
  static Future<AccountMark> of(PersonRule rule, String? id) {
    final String key = _key(rule, id);
    final Future<AccountMark>? pending = _pending[key];
    if (pending != null) return pending;
    late final Future<AccountMark> read;
    read = (rule == PersonRule.customer ? AccountStatus.customer(id) : AccountStatus.documents(id)).then((AccountMark mark) {
      if (identical(_pending[key], read)) {
        if (mark == AccountMark.none) {
          _pending.remove(key);
          _known.remove(key);
        } else {
          _known[key] = mark;
        }
      }
      return mark;
    });
    _pending[key] = read;
    return read;
  }

  /// The mark of [id] when its read has answered; null otherwise.
  static AccountMark? ifKnown(PersonRule rule, String? id) => _known[_key(rule, id)];

  /// [id] is known to be deleted (its read answered so).
  static bool knownDeleted(PersonRule rule, String? id) => ifKnown(rule, id) == AccountMark.deleted;

  /// The mark of a driver whose profile was just read (the store's delivery
  /// men): `isDocumentVerify`, black when it is marked deleted. A profile
  /// not loaded yet (no id): no badge.
  static AccountMark driverProfile(UserModel? driver) {
    if (driver == null || !AccountRules.lookable(driver.id)) return AccountMark.none;
    return AccountMark.flag(driver.isDocumentVerify == true, deleted: driver.isDeleted);
  }

  /// The delivery men the store may give an order to: enabled (`active`),
  /// online (`isActive`) and not marked deleted (F33).
  static List<UserModel> assignableDrivers(Iterable<UserModel> drivers) => drivers.where((driver) => !driver.isDeleted && driver.isActive == true && driver.active == true).toList();

  /// Before the store gives an order to [driverId] (F33 section 4.6): a fresh
  /// server read. False when the account was deleted (no profile, or
  /// `isDeleted`); true when it is there or could not be read (offline: the
  /// assignment goes on, the server decides).
  static Future<bool> driverStillThere(String? driverId) async => await AccountStatus.isDeletedNow(driverId) != true;

  /// Forgets every answer, here and in AccountStatus: when the signed-in
  /// account changes ([followSignIn]), in tests.
  static void reset() {
    _pending.clear();
    _known.clear();
    AccountStatus.reset();
  }

  static StreamSubscription<String?>? _signIn;

  /// Resets whenever the signed-in account changes (a sign-in, a sign-out, a
  /// session ended), whichever screen did it. Started once in `main` with
  /// `FirebaseAuth.instance.authStateChanges()`; a second call replaces the
  /// first listener.
  static void followSignIn(Stream<String?> uids) {
    unawaited(_signIn?.cancel());
    String? last;
    bool first = true;
    _signIn = uids.listen((String? uid) {
      if (first || uid != last) reset();
      first = false;
      last = uid;
    }, onError: (Object _) {});
  }
}

/// Builds with the mark of [id] ([AccountMark.none] until it is known):
/// a name with its badge, or an action hidden for a deleted person.
class PersonMark extends StatelessWidget {
  const PersonMark({super.key, required this.id, required this.rule, required this.builder});

  final String? id;
  final PersonRule rule;
  final Widget Function(BuildContext context, AccountMark mark) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountMark>(
    future: AccountMarks.of(rule, id),
    initialData: AccountMarks.ifKnown(rule, id),
    builder: (context, snapshot) => builder(context, snapshot.data ?? AccountMark.none),
  );
}

/// [child] (the name) followed by the badge of [id]; the name alone while
/// loading. Put it in the `Expanded` / `Flexible` the name had.
class PersonName extends StatelessWidget {
  const PersonName({super.key, required this.id, required this.rule, required this.child, this.size = 16, this.onDark = false});

  final String? id;
  final PersonRule rule;
  final Widget child;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => PersonMark(
    id: id,
    rule: rule,
    builder: (context, mark) => AccountName(mark: mark, size: size, onDark: onDark, child: child),
  );
}

/// A name taken from a record, with the badge of [id]: [text] gets the mark,
/// so a record with no name says "Deleted account" only when the account is
/// known to be deleted (`UserModel.nameOf(..., deleted: mark.isDeleted)`).
class RecordName extends StatelessWidget {
  const RecordName({super.key, required this.id, required this.rule, required this.text, this.size = 16, this.onDark = false});

  final String? id;
  final PersonRule rule;
  final Widget Function(AccountMark mark) text;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => PersonMark(
    id: id,
    rule: rule,
    builder: (context, mark) => AccountName(mark: mark, size: size, onDark: onDark, child: text(mark)),
  );
}

/// [action] (chat, call) unless [id] is a deleted account (F33 section 4.4):
/// shown while loading and when the account could not be read.
class UnlessDeleted extends StatelessWidget {
  const UnlessDeleted({super.key, required this.id, required this.rule, required this.action});

  final String? id;
  final PersonRule rule;
  final Widget action;

  @override
  Widget build(BuildContext context) => PersonMark(
    id: id,
    rule: rule,
    builder: (context, mark) => mark.isDeleted ? const SizedBox.shrink() : action,
  );
}
