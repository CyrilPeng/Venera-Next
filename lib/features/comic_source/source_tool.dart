import 'dart:convert';

import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:venera_next/foundation/js_engine.dart';

/// The page keeps only validated Dart data. Source callbacks cross the bridge
/// with a JSON string so nested promises and functions cannot become UI state.
class SourceTool {
  SourceTool(this.title, this._load, this._onAction);

  final String title;
  final JsCallback _load;
  final JsCallback? _onAction;

  static bool isSetting(Map setting) {
    final title = setting['title'];
    return setting['type'] == 'tool' &&
        title is String &&
        title.length <= 120 &&
        title.trim().isNotEmpty &&
        setting['load'] is JSInvokable &&
        (setting['onAction'] == null || setting['onAction'] is JSInvokable);
  }

  Future<SourceToolData> load() async {
    late SourceToolData data;
    await _load([], consume: (result) => data = _parseData(_decode(result)));
    return data;
  }

  Future<({String? message, SourceToolData? data})> act(String id) async {
    String? message;
    SourceToolData? data;
    await _onAction!(
      [id],
      consume: (result) {
        if (result == null || result == 'null') return;
        final payload = _decode(result);
        message = _text(payload['message'], 'message');
        if (payload['data'] case final Object value) {
          data = _parseData(_object(value, 'data'));
        }
      },
    );
    return (message: message, data: data);
  }

  SourceToolData _parseData(Map data) {
    final parsed = SourceToolData.fromJson(data);
    if (parsed.actions.isNotEmpty && _onAction == null) {
      _invalid('actions require onAction');
    }
    return parsed;
  }
}

class SourceToolData {
  SourceToolData.fromJson(Map data)
    : profile = data['profile'] == null
          ? null
          : SourceToolProfile.fromJson(_object(data['profile'], 'profile')),
      fields = _rows(data['fields'], 'fields', 12),
      list = data['list'] == null
          ? null
          : SourceToolList.fromJson(_object(data['list'], 'list')),
      calendar = data['calendar'] == null
          ? null
          : SourceToolCalendar.fromJson(_object(data['calendar'], 'calendar')),
      actions = _actions(data['actions']);

  final SourceToolProfile? profile;
  final List<SourceToolRow> fields;
  final SourceToolList? list;
  final SourceToolCalendar? calendar;
  final List<SourceToolAction> actions;

  static List<SourceToolAction> _actions(Object? raw) {
    final seen = <String>{};
    return List.unmodifiable(
      _list(raw, 'actions', 3).map((entry) {
        final action = SourceToolAction.fromJson(_object(entry, 'action'));
        if (!seen.add(action.id)) _invalid('duplicate action ID');
        return action;
      }),
    );
  }
}

class SourceToolProfile {
  SourceToolProfile.fromJson(Map data)
    : name = _requiredText(data['name'], 'profile.name'),
      avatar = _avatar(data['avatar']);

  final String name;
  final Uri? avatar;

  static Uri? _avatar(Object? raw) {
    if (raw == null) return null;
    final url = Uri.tryParse(_requiredText(raw, 'profile.avatar', limit: 2048));
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      _invalid('profile.avatar must be an HTTPS URL');
    }
    return url;
  }
}

class SourceToolList {
  SourceToolList.fromJson(Map data)
    : title = _requiredText(data['title'], 'list.title'),
      items = _rows(data['items'], 'list.items', 60);

  final String title;
  final List<SourceToolRow> items;
}

class SourceToolRow {
  SourceToolRow.fromJson(Map data)
    : label = _requiredText(data['label'], 'row.label', limit: 120),
      value = _requiredText(data['value'], 'row.value'),
      detail = _text(data['detail'], 'row.detail');

  final String label;
  final String value;
  final String? detail;
}

enum SourceToolDay { checkedIn, missed }

class SourceToolCalendar {
  SourceToolCalendar._(this.today, this.days);

  factory SourceToolCalendar.fromJson(Map data) {
    final today = _date(data['today'], 'calendar.today');
    final days = <int, SourceToolDay>{};
    for (final raw in _list(data['days'], 'calendar.days', 31)) {
      final day = _object(raw, 'calendar day');
      final date = _date(day['date'], 'calendar day date');
      if (date.year != today.year ||
          date.month != today.month ||
          date.isAfter(today) ||
          days.containsKey(date.day)) {
        _invalid('calendar days must be distinct dates in the current month');
      }
      days[date.day] = switch (day['status']) {
        'checkedIn' => SourceToolDay.checkedIn,
        'missed' => SourceToolDay.missed,
        _ => _invalid('invalid calendar day status'),
      };
    }
    return SourceToolCalendar._(today, Map.unmodifiable(days));
  }

  /// A site calendar date with no time-of-day or device time zone conversion.
  final DateTime today;
  final Map<int, SourceToolDay> days;

  static final _dateFormat = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static DateTime _date(Object? raw, String field) {
    if (raw is! String || !_dateFormat.hasMatch(raw)) _invalid(field);
    final year = int.parse(raw.substring(0, 4));
    final month = int.parse(raw.substring(5, 7));
    final day = int.parse(raw.substring(8, 10));
    final date = DateTime.utc(year, month, day);
    if (year < 1 || date.month != month || date.day != day) _invalid(field);
    return date;
  }
}

class SourceToolAction {
  SourceToolAction.fromJson(Map data)
    : id = _actionId(data['id']),
      label = _requiredText(data['label'], 'action.label', limit: 120),
      enabled = switch (data['enabled']) {
        null => true,
        final bool value => value,
        _ => _invalid('action.enabled'),
      };

  final String id;
  final String label;
  final bool enabled;

  static final _idFormat = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{0,39}$');

  static String _actionId(Object? raw) {
    if (raw is! String || !_idFormat.hasMatch(raw)) _invalid('action.id');
    return raw;
  }
}

Map _decode(Object? raw) {
  if (raw is! String || raw.length > 128 * 1024) _invalid('tool JSON');
  try {
    return _object(jsonDecode(raw), 'result');
  } on FormatException {
    _invalid('tool result must be a JSON object');
  }
}

Map _object(Object? raw, String field) => raw is Map ? raw : _invalid(field);

List _list(Object? raw, String field, int limit) {
  if (raw == null) return const [];
  if (raw is! List || raw.length > limit) _invalid(field);
  return raw;
}

List<SourceToolRow> _rows(Object? raw, String field, int limit) =>
    List.unmodifiable(
      _list(
        raw,
        field,
        limit,
      ).map((row) => SourceToolRow.fromJson(_object(row, field))),
    );

String? _text(Object? raw, String field, {int limit = 512}) =>
    raw == null ? null : _requiredText(raw, field, limit: limit);

String _requiredText(Object? raw, String field, {int limit = 512}) {
  if (raw is! String || raw.length > limit || raw.trim().isEmpty) {
    _invalid(field);
  }
  return raw;
}

Never _invalid(String field) =>
    throw FormatException('Invalid source tool $field');
