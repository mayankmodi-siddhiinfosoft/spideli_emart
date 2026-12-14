import 'dart:async';

import 'package:customer/utils/replay_latest.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// lib/utils/replay_latest.dart: a StreamBuilder built anew while the old one
/// still listens gets the latest snapshot at once (it showed "Loading" until
/// the data changed: the AVD test of 11 Dec 2026, a project's units).
void main() {
  late StreamController<int> source;
  late int listens, cancels;

  setUp(() {
    listens = 0;
    cancels = 0;
    // As a Firestore query: broadcast, listened again after everyone left.
    source = StreamController<int>.broadcast(onListen: () => listens++, onCancel: () => cancels++);
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('a new listener gets the latest event at once while the first still listens', () async {
    final Stream<int> s = source.stream.replayLatest();
    final List<int> first = [], second = [];
    final StreamSubscription<int> a = s.listen(first.add);
    source.add(1);
    source.add(2);
    await settle();
    final StreamSubscription<int> b = s.listen(second.add);
    await settle();
    expect(second, [2], reason: 'the latest, without waiting for a change');
    await a.cancel();
    source.add(3);
    await settle();
    expect(first, [1, 2]);
    expect(second, [2, 3]);
    expect(listens, 1, reason: 'one listen of the source for both');
    expect(cancels, 0);
    await b.cancel();
    expect(cancels, 1, reason: 'the source stops once nobody listens');
  });

  test('after everyone left, the next listener listens to the source again and gets no stale event', () async {
    final Stream<int> s = source.stream.replayLatest();
    final List<int> first = [], again = [];
    final StreamSubscription<int> a = s.listen(first.add);
    source.add(1);
    await settle();
    await a.cancel();
    final StreamSubscription<int> b = s.listen(again.add);
    await settle();
    expect(again, isEmpty, reason: 'nothing kept from the earlier listening');
    expect(listens, 2);
    source.add(5);
    await settle();
    expect(again, [5]);
    await b.cancel();
  });

  test('an error is replayed too, and a value after it replaces it', () async {
    final Stream<int> s = source.stream.replayLatest();
    final List<Object> errors = [];
    final StreamSubscription<int> a = s.listen((_) {}, onError: (Object e) => errors.add(e));
    source.addError(StateError('permission-denied'));
    await settle();
    final List<Object> lateErrors = [];
    final List<int> lateValues = [];
    final StreamSubscription<int> b = s.listen(lateValues.add, onError: (Object e) => lateErrors.add(e));
    await settle();
    expect(errors, hasLength(1));
    expect(lateErrors, hasLength(1));
    source.add(7);
    await settle();
    final List<int> third = [];
    final StreamSubscription<int> c = s.listen(third.add, onError: (Object e) => fail('no error after a value'));
    await settle();
    expect(third, [7]);
    expect(lateValues, [7]);
    await Future.wait([a.cancel(), b.cancel(), c.cancel()]);
  });

  test('the source ending ends every listener', () async {
    final Stream<int> s = source.stream.replayLatest();
    bool doneA = false, doneB = false;
    s.listen((_) {}, onDone: () => doneA = true);
    s.listen((_) {}, onDone: () => doneB = true);
    await source.close();
    await settle();
    expect(doneA && doneB, isTrue);
  });

  test('a single-subscription stream comes back as it is', () {
    final Stream<int> single = Stream<int>.value(1);
    expect(identical(single.replayLatest(), single), isTrue);
  });

  // The screens: a banner appears above a live list (the lease turns active,
  // "This is your own project."), so the list's StreamBuilder is built anew
  // in its new place before the old one stops listening.
  for (final bool replay in [false, true]) {
    testWidgets(replay ? 'with replayLatest the moved list keeps its data' : 'a Firestore-like stream alone leaves the moved list loading', (tester) async {
      final StreamController<String> units = StreamController<String>.broadcast();
      final Stream<String> stream = replay ? units.stream.replayLatest() : units.stream;
      final ValueNotifier<bool> banner = ValueNotifier<bool>(false);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: banner,
            builder: (context, shown, _) => ListView(children: [
              if (shown) const Text('This is your own project.'),
              StreamBuilder<String>(stream: stream, builder: (context, s) => Text(s.hasData ? s.data! : 'Loading')),
            ]),
          ),
        ),
      ));
      units.add('Duplex left');
      await tester.pump();
      expect(find.text('Duplex left'), findsOneWidget);
      banner.value = true;
      await tester.pump();
      await tester.pump();
      expect(find.text('This is your own project.'), findsOneWidget);
      expect(find.text(replay ? 'Duplex left' : 'Loading'), findsOneWidget);
      await units.close();
    });
  }
}
