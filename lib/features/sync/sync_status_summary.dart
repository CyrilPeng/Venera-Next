import 'package:flutter/material.dart';
import 'package:sliver_tools/sliver_tools.dart';
import 'package:venera_next/components/gesture.dart';
import 'package:venera_next/components/message.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

import 'data_sync_controller.dart';
import 'data_sync_scope.dart';
import 'data_sync_snapshot.dart';

Future<bool> confirmSyncDirection(
  BuildContext context, {
  required bool upload,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(
            upload ? 'Use local data?'.tl : 'Overwrite local data?'.tl,
          ),
          content: Text(
            upload
                ? 'This device will provide the latest cloud backup. Changes from other devices will not be merged.'
                      .tl
                : 'Local changes will be overwritten by the downloaded backup. Continue?'
                      .tl,
          ),
          actions: [
            TextButton(onPressed: context.pop, child: Text('Cancel'.tl)),
            FilledButton(
              onPressed: () => context.pop(true),
              child: Text(upload ? 'Upload'.tl : 'Download'.tl),
            ),
          ],
        ),
      ) ==
      true;
}

class SyncStatusSummary extends StatelessWidget {
  const SyncStatusSummary({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = DataSyncScope.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => buildSummary(context, controller),
    );
  }

  Widget buildSummary(BuildContext context, DataSyncController controller) {
    final syncStatus = controller.statusSnapshot;
    Future<void> transfer(bool upload) async {
      if (!await confirmSyncDirection(context, upload: upload) ||
          !context.mounted ||
          !identical(controller, DataSyncScope.of(context)) ||
          controller.statusSnapshot.isSyncing) {
        return;
      }
      if (upload) {
        await controller.uploadData();
      } else {
        await controller.downloadData(force: true);
      }
    }

    Widget child;
    if (!syncStatus.shouldShow) {
      child = const SliverPadding(padding: EdgeInsets.zero);
    } else if (syncStatus.conflict case final conflict?) {
      final colors = Theme.of(context).colorScheme;
      child = SliverToBoxAdapter(
        child: Container(
          margin: const EdgeInsets.all(8),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          decoration: BoxDecoration(
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.sync_problem, color: colors.error),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Sync paused'.tl,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(conflict.message.tl),
              const SizedBox(height: 4),
              Wrap(
                spacing: 12,
                children: [
                  TextButton.icon(
                    onPressed: () => transfer(true),
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text('Upload'.tl),
                  ),
                  TextButton.icon(
                    onPressed: () => transfer(false),
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: Text('Download'.tl),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    } else if (syncStatus.isSyncing) {
      child = SliverToBoxAdapter(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.primary),
            borderRadius: BorderRadius.circular(8),
          ),
          child: ListTile(
            leading: const Icon(Icons.sync),
            title: Text(syncStatus.title.tl),
            subtitle: buildSyncStatusSubtitle(syncStatus),
            trailing: const CircularProgressIndicator(
              strokeWidth: 2,
            ).fixWidth(18).fixHeight(18),
          ),
        ),
      );
    } else {
      child = SliverToBoxAdapter(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: ListTile(
            leading: const Icon(Icons.sync),
            title: Text(syncStatus.title.tl),
            subtitle: buildSyncStatusSubtitle(syncStatus),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (syncStatus.lastError != null)
                  ClickInkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      showDialogMessage(
                        context,
                        'Error'.tl,
                        syncStatus.lastError!.tl,
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: context.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline,
                            color: Colors.red,
                            size: 18,
                          ),
                          const SizedBox(width: 4),
                          Text('Error'.tl, style: ts.s12),
                        ],
                      ),
                    ),
                  ).paddingRight(4),
                IconButton(
                  icon: const Icon(Icons.cloud_upload_outlined),
                  tooltip: 'Upload'.tl,
                  onPressed: () => transfer(true),
                ),
                IconButton(
                  icon: const Icon(Icons.cloud_download_outlined),
                  tooltip: 'Download'.tl,
                  onPressed: () => transfer(false),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return SliverAnimatedPaintExtent(
      duration: const Duration(milliseconds: 200),
      child: child,
    );
  }

  String buildSyncStatusDetail(DataSyncStatusSnapshot status) {
    if (status.conflict != null) return status.conflict!.message.tl;
    if (status.phase == SyncPhase.checking) return 'Checking cloud data...'.tl;
    if (status.phase == SyncPhase.current) return 'Data is up to date.'.tl;
    if (status.phase == SyncPhase.uploading) return 'Uploading data...'.tl;
    if (status.phase == SyncPhase.downloading) return 'Downloading data...'.tl;
    if (status.isUploading) return 'Uploading data...'.tl;
    if (status.isDownloading) return 'Downloading data...'.tl;
    if (status.lastError != null) {
      return '${'Last sync failed'.tl}: ${status.lastError}';
    }
    if (status.lastSyncTime <= 0) return 'Not synced yet'.tl;
    return '${'Last synced'.tl}: ${status.formattedLastSyncTime}';
  }

  Widget buildSyncStatusSubtitle(DataSyncStatusSnapshot status) {
    return Text(
      buildSyncStatusDetail(status),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
