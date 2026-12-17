import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/app_profile.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/global_preference_store.dart';
import 'package:venera_next/foundation/application_update_service.dart';
import 'package:venera_next/foundation/application_update_reminder.dart';
import 'package:venera_next/foundation/startup_update_check.dart';
import 'package:venera_next/network/app_dio.dart';
import 'package:venera_next/network/request_scope.dart';

import 'application_update_installation.dart';

ApplicationUpdateService createApplicationUpdates() => ApplicationUpdateService(
  // Update verification must stay enabled with any comic source configuration.
  createClient: () =>
      Dio()..httpClientAdapter = RHttpAdapter(requireVerifiedTls: true),
  currentVersion: () => App.version,
  forAndroidTv: AppProfile.current.isTv,
  forHarmonyOS: App.isHarmonyOS,
  installation: PlatformApplicationUpdateInstallation(),
  reminder: ApplicationUpdateReminder(
    enabled: () => GlobalPreferenceStore(
      appdata.settings,
    ).read(AppPreferences.notifyUpdateOnStart),
    readDate: () {
      final value = appdata.implicitData['lastApplicationUpdateReminderDate'];
      return value is String ? value : null;
    },
    writeDate: (date) => appdata.updateImplicit((data) {
      data['lastApplicationUpdateReminderDate'] = date;
    }),
  ),
);

StartupUpdateCheck createStartupUpdateCheck({
  required SourceUpdateService sources,
  required Future<void> Function(RequestScope) checkApplication,
}) => StartupUpdateCheck(
  reserveCheck: () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    const interval = 24 * 60 * 60 * 1000;
    final stored = appdata.implicitData['lastCheckUpdate'];
    final last = stored is int ? stored : 0;
    if (now - last < interval) return false;
    return appdata.updateImplicit((data) {
      final stored = data['lastCheckUpdate'];
      final latest = stored is int ? stored : 0;
      if (now - latest < interval) return false;
      data['lastCheckUpdate'] = now;
      return true;
    });
  },
  checkSources: () async {
    await sources.checkUpdates();
  },
  applicationCheckEnabled: () => !AppProfile.current.subtitleTest,
  checkApplication: checkApplication,
);
