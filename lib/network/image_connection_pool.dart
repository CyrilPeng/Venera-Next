import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:rhttp/rhttp.dart' as http;
// The public API exposes the settings factories but not their concrete values.
// ignore: implementation_imports
import 'package:rhttp/src/model/settings.dart'
    show LimitedRedirects, NoProxy, NoRedirectSetting, StaticDnsSettings;

/// Only transport state is shared. Never retain a request URL, headers, a Dio
/// instance, a cookie jar or an individual request's cancellation token.
class ImageConnectionPool {
  ImageConnectionPool({
    this.capacity = 8,
    this.idle = const Duration(seconds: 30),
  }) : assert(capacity > 0);

  static final shared = ImageConnectionPool();
  final int capacity;
  final Duration idle;
  final _entries = <_Key, _Entry>{};

  Future<ImageConnectionLease?> acquire(
    String source,
    RequestOptions request,
    http.ClientSettings settings,
  ) async {
    final key = _key(source, request, settings);
    if (key == null) return null;
    var entry = _entries.remove(key);
    if (entry == null) {
      if (_entries.length >= capacity) {
        final oldest = _entries.keys.first;
        _entries.remove(oldest)!.retire();
      }
      entry = _Entry(http.RhttpClient.create(settings: settings));
    }
    final current = _entries[key] = entry;
    current.timer?.cancel();
    current.users++;
    try {
      final client = current.client ??= await current.creating;
      return ImageConnectionLease._(client, () {
        if (--current.users != 0) return;
        if (!identical(_entries[key], current)) {
          current.retire();
          return;
        }
        current.timer = Timer(idle, () {
          if (identical(_entries[key], current)) _entries.remove(key)!.retire();
        });
      });
    } catch (_) {
      current.users--;
      if (identical(_entries[key], current)) _entries.remove(key);
      rethrow;
    }
  }

  /// Disconnect idle clients and retire busy ones when their last call exits.
  void clear() {
    for (final entry in _entries.values) {
      entry.retire();
    }
    _entries.clear();
  }
}

class ImageConnectionLease {
  ImageConnectionLease._(this.client, this._release);
  final http.RhttpClient client;
  void Function()? _release;

  void release() {
    final release = _release;
    _release = null;
    release?.call();
  }
}

class _Entry {
  _Entry(this.creating);
  final Future<http.RhttpClient> creating;
  http.RhttpClient? client;
  int users = 0;
  Timer? timer;

  void retire() {
    timer?.cancel();
    if (users == 0) client?.dispose();
  }
}

typedef _Key = ({
  String source,
  String origin,
  String? proxy,
  String dns,
  bool sni,
  int? redirects,
  (Duration?, Duration?, Duration?, Duration?) timeouts,
});

// Only the stateless configuration used by the app is eligible. Unknown or
// stateful settings take the original one-shot path, including HTTP/3 fallback.
_Key? _key(
  String source,
  RequestOptions request,
  http.ClientSettings settings,
) {
  final uri = request.uri;
  final tls = settings.tlsSettings;
  final dns = settings.dnsSettings;
  final proxy = settings.proxySettings;
  final redirects = settings.redirectSettings;
  final timeouts = settings.timeoutSettings;
  if (request.method.toUpperCase() != 'GET' ||
      request.data != null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !request.persistentConnection ||
      request.headers.keys.any(
        (name) => const {
          'authorization',
          'proxy-authorization',
          'cookie',
          'host',
          'connection',
        }.contains(name.toLowerCase()),
      ) ||
      settings.httpVersionPref != http.HttpVersionPref.all ||
      settings.baseUrl != null ||
      settings.userAgent != null ||
      settings.cookieSettings?.storeCookies == true ||
      settings.throwOnStatusCode ||
      tls == null ||
      !tls.verifyCertificates ||
      !tls.trustRootCertificates ||
      tls.trustedRootCertificates.isNotEmpty ||
      tls.clientCertificate != null ||
      tls.minTlsVersion != null ||
      tls.maxTlsVersion != null ||
      dns is! StaticDnsSettings ||
      dns.fallback != null ||
      (proxy is! NoProxy &&
          !(proxy is http.StaticProxy &&
              proxy.condition == http.ProxyCondition.all &&
              !proxy.url.contains('@'))) ||
      (redirects is! NoRedirectSetting && redirects is! LimitedRedirects)) {
    return null;
  }
  return (
    source: source,
    origin: uri.origin,
    proxy: proxy is http.StaticProxy ? proxy.url : null,
    dns: jsonEncode(dns.overrides),
    sni: tls.sni,
    redirects: redirects is LimitedRedirects ? redirects.maxRedirects : null,
    timeouts: (
      timeouts?.timeout,
      timeouts?.connectTimeout,
      timeouts?.keepAliveTimeout,
      timeouts?.keepAlivePing,
    ),
  );
}
