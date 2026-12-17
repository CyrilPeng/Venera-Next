import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_update_completion.dart';
import 'package:venera_next/foundation/log.dart';

ApplicationUpdateCompletion createApplicationUpdateCompletion() =>
    ApplicationUpdateCompletion(
      currentVersion: App.version,
      hadExistingData: appdata.hadExistingData,
      storedState: appdata.implicitData[ApplicationUpdateCompletion.storageKey],
      writeState: (state) => appdata.updateImplicit<void>((data) {
        data[ApplicationUpdateCompletion.storageKey] = state;
      }, publishAfterPersist: true),
    );

/// A fresh installation may open directly into a comic and quit before its
/// main page is visible. Establish its baseline during core startup so that
/// the next launch cannot be mistaken for a legacy-user upgrade.
Future<void> initializeApplicationUpdateBaseline() async {
  if (appdata.hadExistingData) return;
  final completion = createApplicationUpdateCompletion();
  try {
    await completion.initialize();
  } catch (error, stack) {
    // The upgrade notice is auxiliary; an unavailable marker must not turn
    // otherwise successful core startup into an application failure.
    Log.error('Initialize upgrade baseline', error, stack);
  } finally {
    await completion.closeAndWait();
  }
}
