import 'dart:async';

/// A live Firestore stream that a screen may listen to again while it still
/// listens. A StreamBuilder that moves in its list (a banner appears above
/// it) is built anew before the old one stops listening; a Firestore stream
/// gives a new listener nothing until the data changes again, so the new one
/// showed "Loading" for good. Here a new listener gets the latest event at
/// once. The source is listened to while anyone listens, and again by the
/// next listener after everyone stopped.
///
/// Same file in the Customer and Driver apps.
extension ReplayLatest<T> on Stream<T> {
  /// This stream, replaying its latest event (or error) to each new
  /// listener. A single-subscription stream (it cannot be listened to again)
  /// comes back as it is.
  Stream<T> replayLatest() {
    if (!isBroadcast) return this;
    final Stream<T> source = this;
    final List<MultiStreamController<T>> listeners = [];
    StreamSubscription<T>? subscription;
    bool hasValue = false;
    T? value;
    Object? error;
    StackTrace? errorStack;

    void reset() {
      subscription = null;
      hasValue = false;
      value = null;
      error = null;
      errorStack = null;
    }

    return Stream<T>.multi((MultiStreamController<T> c) {
      if (hasValue) {
        c.add(value as T);
      } else if (error != null) {
        c.addError(error!, errorStack);
      }
      listeners.add(c);
      subscription ??= source.listen(
        (T v) {
          hasValue = true;
          value = v;
          error = null;
          errorStack = null;
          for (final MultiStreamController<T> l in [...listeners]) {
            l.add(v);
          }
        },
        onError: (Object e, StackTrace s) {
          error = e;
          errorStack = s;
          for (final MultiStreamController<T> l in [...listeners]) {
            l.addError(e, s);
          }
        },
        onDone: () {
          final List<MultiStreamController<T>> all = [...listeners];
          listeners.clear();
          reset();
          for (final MultiStreamController<T> l in all) {
            l.close();
          }
        },
      );
      c.onCancel = () {
        listeners.remove(c);
        if (listeners.isNotEmpty) return null;
        final StreamSubscription<T>? s = subscription;
        reset();
        return s?.cancel();
      };
    }, isBroadcast: true);
  }
}
