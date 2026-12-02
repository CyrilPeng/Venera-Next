/// Device-local reminder admission. A lease is persisted only after the first
/// visible dialog frame; failed checks and cancelled display delays consume none.
class ApplicationUpdateReminder {
  ApplicationUpdateReminder({
    required this.readDate,
    required this.writeDate,
    bool Function()? enabled,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       _enabled = enabled ?? (() => true);

  final String? Function() readDate;
  final Future<void> Function(String date) writeDate;
  final DateTime Function() _now;
  final bool Function() _enabled;
  ApplicationUpdateReminderLease? _lease;
  String? _shownDate;

  String get _today {
    final now = _now().toLocal();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  ApplicationUpdateReminderLease? reserve() {
    final today = _today;
    if (!_enabled() ||
        _lease != null ||
        _shownDate == today ||
        readDate() == today) {
      return null;
    }
    return _lease = ApplicationUpdateReminderLease._(this);
  }

  Future<void> markShown() {
    final today = _today;
    if (_shownDate == today || readDate() == today) return Future.value();
    _shownDate = today;
    return Future<void>.sync(() => writeDate(today));
  }
}

class ApplicationUpdateReminderLease {
  ApplicationUpdateReminderLease._(this._owner);
  final ApplicationUpdateReminder _owner;
  Future<void>? _written;
  bool _released = false;

  Future<void> markShown() {
    if (_released) return Future.value();
    return _written ??= _owner.markShown();
  }

  void release() {
    _released = true;
    if (identical(_owner._lease, this)) _owner._lease = null;
  }
}
