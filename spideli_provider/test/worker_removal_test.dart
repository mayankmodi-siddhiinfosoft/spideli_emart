import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/utils/worker_removal.dart';

/// Deleting a worker deletes their sign-in first and their record only once
/// it is gone, so a deleted worker's email can be used again and a worker
/// whose sign-in stays is still listed.
void main() {
  group('removeWith', () {
    test('the sign-in goes first, then the record: deleted', () async {
      final List<String> calls = [];
      final bool deleted = await WorkerRemoval.removeWith(
        deleteSignIn: () async {
          calls.add('sign-in');
          return true;
        },
        deleteRecord: () async {
          calls.add('record');
        },
      );
      expect(deleted, isTrue);
      expect(calls, ['sign-in', 'record']);
    });

    test('the sign-in stays (refused, or the call failed): the record stays too', () async {
      final List<Future<bool> Function()> refusals = [() async => false, () async => throw Exception('internal')];
      for (final Future<bool> Function() refuse in refusals) {
        bool recordDeleted = false;
        final bool deleted = await WorkerRemoval.removeWith(
          deleteSignIn: refuse,
          deleteRecord: () async {
            recordDeleted = true;
          },
        );
        expect(deleted, isFalse);
        expect(recordDeleted, isFalse);
      }
    });

    test('the record cannot be deleted after the sign-in: not deleted', () async {
      final bool deleted = await WorkerRemoval.removeWith(deleteSignIn: () async => true, deleteRecord: () async => throw Exception('unavailable'));
      expect(deleted, isFalse);
    });
  });

  group('removeAll (a provider deleting their account deletes their workers first)', () {
    test('every worker gone: the account can go', () async {
      final List<String> removed = [];
      final bool all = await WorkerRemoval.removeAll(['w1', 'w2'], (id) async {
        removed.add(id);
        return true;
      });
      expect(all, isTrue);
      expect(removed, unorderedEquals(['w1', 'w2']));
    });

    test('one worker stays: the account is kept, the others are still deleted', () async {
      final List<String> removed = [];
      final bool all = await WorkerRemoval.removeAll(['w1', 'w2', 'w3'], (id) async {
        if (id == 'w2') return false;
        removed.add(id);
        return true;
      });
      expect(all, isFalse);
      expect(removed, unorderedEquals(['w1', 'w3']));
    });

    test('no workers: nothing keeps the account', () async {
      expect(await WorkerRemoval.removeAll(const [], (_) async => false), isTrue);
    });
  });

  test('every message is translated', () {
    const Map<String, Map<String, String>> maps = {'en': enUS, 'ar': lnAr};
    for (final MapEntry<String, Map<String, String>> map in maps.entries) {
      for (final String key in [WorkerRemoval.deleted, WorkerRemoval.failed, WorkerRemoval.workersKept, WorkerRemoval.alsoDeleted]) {
        expect(map.value[key], isNotNull, reason: '${map.key}: $key');
        expect(map.value[key]!.trim(), isNotEmpty, reason: '${map.key}: $key');
      }
    }
  });

  test('the Delete account prompt reads in Arabic throughout, its workers warning too', () {
    for (final String key in ['Account delete', 'Are you sure want to delete Account.', WorkerRemoval.alsoDeleted, 'Ok', 'Cancel', 'Please wait']) {
      expect(lnAr[key], isNotNull, reason: key);
      expect(lnAr[key]!.trim(), isNotEmpty, reason: key);
    }
  });
}
