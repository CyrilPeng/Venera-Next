import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/application_update_completion.dart';

void main() {
  test(
    'fresh installation establishes a baseline; a later upgrade needs acknowledgment',
    () async {
      Map<String, Object?>? stored;
      ApplicationUpdateCompletion create(String version) =>
          ApplicationUpdateCompletion(
            currentVersion: version,
            hadExistingData: false,
            storedState: stored,
            writeState: (state) async => stored = Map.of(state),
          );
      final fresh = create('1.19.0+256');
      expect(fresh.hasPendingAcknowledgment, isFalse);
      expect(fresh.suppressesAutomaticReminder, isFalse);
      await fresh.initialize();
      expect(stored, {'version': '1.19.0', 'pending': null});
      expect(create('1.19.0+300').hasPendingAcknowledgment, isFalse);
      final upgrade = create('1.20.0+301');
      expect(upgrade.hasPendingAcknowledgment, isTrue);
      await upgrade.initialize();
      expect(stored, {'version': '1.20.0', 'pending': '1.20.0'});
    },
  );

  test(
    'migration and an unclosed notice survive restart; explicit dismissal is final for this version',
    () async {
      Map<String, Object?>? stored;
      ApplicationUpdateCompletion create() => ApplicationUpdateCompletion(
        currentVersion: '1.20.0',
        hadExistingData: true,
        storedState: stored,
        writeState: (state) async => stored = Map.of(state),
      );
      final migration = create();
      expect(migration.hasPendingAcknowledgment, isTrue);
      await migration.initialize();
      await migration.closeAndWait();
      final restarted = create();
      expect(restarted.hasPendingAcknowledgment, isTrue);
      await restarted.acknowledge();
      expect(restarted.hasPendingAcknowledgment, isFalse);
      expect(restarted.suppressesAutomaticReminder, isTrue);
      expect(create().hasPendingAcknowledgment, isFalse);
      expect(create().suppressesAutomaticReminder, isFalse);
    },
  );

  for (final pending in [null, '1.20.0']) {
    test(
      'downgrade retains the high-water mark and pending state ($pending)',
      () async {
        final stored = {'version': '1.20.0', 'pending': pending};
        var writes = 0;
        final older = ApplicationUpdateCompletion(
          currentVersion: '1.19.9+900',
          hadExistingData: true,
          storedState: stored,
          writeState: (_) async => writes++,
        );
        expect(older.hasPendingAcknowledgment, isFalse);
        expect(older.suppressesAutomaticReminder, isFalse);
        await older.initialize();
        expect(writes, 0);
        final restored = ApplicationUpdateCompletion(
          currentVersion: '1.20.0+901',
          hadExistingData: true,
          storedState: stored,
          writeState: (_) async => writes++,
        );
        expect(restored.hasPendingAcknowledgment, pending != null);
      },
    );
  }

  test(
    'stable installation after a prerelease advances the visible version',
    () async {
      final completion = ApplicationUpdateCompletion(
        currentVersion: 'v1.20.0+302',
        hadExistingData: true,
        storedState: {'version': '1.20.0-rc.2', 'pending': null},
        writeState: (state) async {
          expect(state, {'version': '1.20.0', 'pending': '1.20.0'});
        },
      );
      expect(completion.hasPendingAcknowledgment, isTrue);
      await completion.initialize();
    },
  );

  test(
    'missing or invalid app metadata never claims that an update was installed',
    () async {
      for (final version in ['0.0.0', '', 'broken+256']) {
        final completion = ApplicationUpdateCompletion(
          currentVersion: version,
          hadExistingData: true,
          storedState: null,
          writeState: (_) async => fail('Invalid version cannot be persisted'),
        );
        expect(completion.hasPendingAcknowledgment, isFalse);
        await completion.initialize();
      }
      final recovered = ApplicationUpdateCompletion(
        currentVersion: '1.20.0',
        hadExistingData: true,
        storedState: {'version': 20, 'pending': true},
        writeState: (_) async {},
      );
      expect(recovered.hasPendingAcknowledgment, isTrue);
    },
  );

  test(
    'failed initialization remains retryable and concurrent callers share admitted persistence',
    () async {
      final released = Completer<void>();
      var writes = 0;
      final completion = ApplicationUpdateCompletion(
        currentVersion: '1.20.0',
        hadExistingData: true,
        storedState: null,
        writeState: (_) async {
          if (++writes == 1) throw StateError('disk unavailable');
          await released.future;
        },
      );
      await expectLater(completion.initialize(), throwsStateError);
      final retry = completion.initialize();
      expect(completion.initialize(), same(retry));
      expect(completion.hasPendingAcknowledgment, isTrue);
      released.complete();
      await retry;
      await completion.initialize();
      expect(writes, 2);
    },
  );

  test(
    'failed dismissal cannot consume acknowledgment even if an adapter publishes before failing',
    () async {
      var writes = 0;
      Map<String, Object?>? stored;
      final completion = ApplicationUpdateCompletion(
        currentVersion: '1.20.0',
        hadExistingData: true,
        storedState: null,
        writeState: (state) async {
          stored = Map.of(state);
          if (++writes == 2) throw StateError('disk unavailable');
        },
      );
      await completion.initialize();
      await expectLater(completion.acknowledge(), throwsStateError);
      expect(stored!['pending'], isNull);
      expect(completion.hasPendingAcknowledgment, isTrue);
      await completion.acknowledge();
      expect(writes, 3);
      expect(completion.hasPendingAcknowledgment, isFalse);
    },
  );

  test(
    'shutdown joins an admitted dismissal and prevents new state writes',
    () async {
      final released = Completer<void>();
      final entered = Completer<void>();
      var closed = false;
      final completion = ApplicationUpdateCompletion(
        currentVersion: '1.20.0',
        hadExistingData: true,
        storedState: {'version': '1.20.0', 'pending': '1.20.0'},
        writeState: (_) async {
          entered.complete();
          await released.future;
        },
      );
      final acknowledged = completion.acknowledge();
      await entered.future;
      expect(completion.acknowledge(), same(acknowledged));
      final closing = completion.closeAndWait().then((_) => closed = true);
      await pumpEventQueue();
      expect(closed, isFalse);
      await expectLater(completion.initialize(), throwsStateError);
      await expectLater(completion.acknowledge(), throwsStateError);
      released.complete();
      await Future.wait([acknowledged, closing]);
      expect(completion.hasPendingAcknowledgment, isFalse);
    },
  );
}
