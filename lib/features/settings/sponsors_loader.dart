import 'dart:convert';

import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/network/app_dio.dart';

import 'sponsor_catalog.dart';

const _sources = [
  "https://cyrilpeng.github.io/Venera-Next/sponsors-v4.json",
  "https://cyrilpeng.github.io/Venera-Next/sponsors-v3.json",
  "https://cyrilpeng.github.io/Venera-Next/sponsors.json",
  "https://cdn.jsdelivr.net/gh/CyrilPeng/venera-next@main/sponsors.json",
  "https://raw.githubusercontent.com/CyrilPeng/venera-next/main/sponsors.json",
];

typedef SponsorsLoader = Future<SponsorCatalog> Function();

SponsorCatalog? _lastLoadedSponsors;
int _loadGeneration = 0;
SponsorCatalog? get lastLoadedSponsors => _lastLoadedSponsors;

Future<SponsorCatalog> fetchSponsors({Dio? client}) async {
  final generation = ++_loadGeneration;
  final dio = client ?? AppDio();
  Object? lastError;
  try {
    for (var url in _sources) {
      if (url != _sources.first &&
          _lastLoadedSponsors?.hasRecentContributionOrder == true) {
        throw lastError ??
            const FormatException('Could not refresh the sponsor list');
      }
      try {
        var res = await dio.get(
          url,
          options: Options(headers: {"cache-time": "no"}),
        );
        if (res.statusCode == 200) {
          var data = res.data is String ? jsonDecode(res.data) : res.data;
          final catalog = SponsorCatalog.fromJson(data);
          if (url == _sources.first && !catalog.hasRecentContributionOrder) {
            throw const FormatException(
              'The latest sponsor feed requires version 4',
            );
          }
          if (generation == _loadGeneration) _lastLoadedSponsors = catalog;
          return catalog;
        }
        throw const FormatException(
          'Sponsor source did not return a valid response',
        );
      } catch (error, stackTrace) {
        lastError = error;
        Log.error(
          "Sponsors",
          "Failed to fetch sponsors from $url: $error",
          stackTrace,
        );
      }
    }
    if (lastError != null) {
      throw lastError;
    }
    throw const FormatException("No sponsor source returned a valid response");
  } finally {
    if (client == null) dio.close();
  }
}
