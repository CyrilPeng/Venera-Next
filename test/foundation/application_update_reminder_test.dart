import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/application_update_reminder.dart';

void main() {
  test(
    'failed or cancelled presentation does not consume the daily reminder',
    () async {
      String? stored;
      var writes = 0;
      final reminder = ApplicationUpdateReminder(
        readDate: () => stored,
        writeDate: (date) async {
          stored = date;
          writes++;
        },
        now: () => DateTime(2026, 12, 2, 23, 59),
      );
      final cancelled = reminder.reserve()!;
      expect(reminder.reserve(), isNull);
      cancelled.release();
      expect(stored, isNull);
      final shown = reminder.reserve()!;
      await shown.markShown();
      await shown.markShown();
      shown.release();
      expect(writes, 1);
      expect(stored, '2026-12-02');
      expect(reminder.reserve(), isNull);
    },
  );

  test(
    'a new local calendar day allows a reminder even one minute later',
    () async {
      var now = DateTime(2026, 12, 2, 23, 59);
      String? stored;
      ApplicationUpdateReminder create() => ApplicationUpdateReminder(
        readDate: () => stored,
        writeDate: (date) async => stored = date,
        now: () => now,
      );
      final first = create().reserve()!;
      await first.markShown();
      first.release();
      expect(create().reserve(), isNull);
      now = DateTime(2026, 12, 3);
      final next = create().reserve()!;
      await next.markShown();
      next.release();
      expect(stored, '2026-12-03');
    },
  );

  test(
    'presentation crossing midnight records the day actually shown',
    () async {
      var now = DateTime(2026, 12, 2, 23, 59);
      String? stored;
      final reminder = ApplicationUpdateReminder(
        readDate: () => stored,
        writeDate: (date) async => stored = date,
        now: () => now,
      );
      final lease = reminder.reserve()!;
      now = DateTime(2026, 12, 3);
      await lease.markShown();
      lease.release();
      expect(stored, '2026-12-03');
    },
  );

  test(
    'muting automatic reminders does not restrict manually shown updates',
    () async {
      String? stored;
      var enabled = false;
      final reminder = ApplicationUpdateReminder(
        enabled: () => enabled,
        readDate: () => stored,
        writeDate: (date) async => stored = date,
        now: () => DateTime(2026, 12, 2),
      );
      expect(reminder.reserve(), isNull);
      await reminder.markShown();
      expect(stored, '2026-12-02');
      enabled = true;
      expect(reminder.reserve(), isNull);
    },
  );
}
