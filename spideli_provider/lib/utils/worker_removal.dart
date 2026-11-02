import 'dart:developer';

/// Deleting a worker deletes their Firebase sign-in too, so their email can
/// be used for a new worker - the way a fleet owner deletes a driver in the
/// driver app.
///
/// The sign-in goes first (the `deleteUser` Cloud Function), and the record
/// only once it is gone: a worker must never lose their record and keep their
/// sign-in, or their email stays taken with nothing left in the list to
/// delete again. The record used to go first, and a failed call was never
/// caught, leaving the provider behind a spinner.
///
/// A provider deleting their account deletes their workers first, the same
/// way, and keeps the account when one of them cannot be deleted: deleting it
/// used to delete the workers' records only, leaving every email taken.
abstract final class WorkerRemoval {
  /// What the provider is told once the worker is deleted (a translation key).
  static const String deleted = 'Worker deleted successfully';

  /// What the provider is told when the worker could not be deleted (a
  /// translation key).
  static const String failed = 'The worker could not be deleted. Please try again, or contact support.';

  /// The warning in the provider's Delete account prompt (a translation key).
  static const String alsoDeleted = 'If you have workers, their accounts will be deleted too, and they will no longer be able to sign in.';

  /// What the provider is told when their account is kept because a worker
  /// could not be deleted (a translation key).
  static const String workersKept = 'Some of your workers could not be deleted, so your account was not deleted. Please try again, or contact support.';

  /// Deletes the worker's sign-in with [deleteSignIn] (true only when it is
  /// gone), then their record with [deleteRecord]. True when both are gone;
  /// false when the sign-in stays (nothing is deleted) or, rarely, when the
  /// record cannot be deleted after it.
  static Future<bool> removeWith({required Future<bool> Function() deleteSignIn, required Future<void> Function() deleteRecord}) async {
    try {
      if (!await deleteSignIn()) return false;
      await deleteRecord();
      return true;
    } catch (e) {
      log('WorkerRemoval.removeWith: $e');
      return false;
    }
  }

  /// Deletes every worker of [workerIds] with [remove] (true when that worker
  /// is gone), all at once. True when every one is gone - so too when there
  /// are none.
  static Future<bool> removeAll(Iterable<String> workerIds, Future<bool> Function(String workerId) remove) async {
    final List<bool> removed = await Future.wait(workerIds.map(remove));
    return !removed.contains(false);
  }
}
