import 'dart:convert';

/// Stable line prefix consumed by headless clients.
void cliPrint(Map<String, dynamic> data) {
  // The headless protocol requires one unthrottled line per JSON message.
  // ignore: avoid_print
  print('[CLI PRINT] ${jsonEncode(data)}');
}
