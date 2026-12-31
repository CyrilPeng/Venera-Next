import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/application_update_download.dart';
import 'package:venera_next/foundation/application_update_service.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/foundation/selection_operation.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/network/request_scope.dart';

import 'changelog_markdown.dart';

class ApplicationUpdateInstallRequest {
  const ApplicationUpdateInstallRequest(this.package, this.file);
  final ApplicationUpdatePackage package;
  final File file;
}

class ApplicationUpdateDialog extends StatefulWidget {
  const ApplicationUpdateDialog({
    required this.release,
    required this.service,
    required this.packages,
    required this.scope,
    required this.onShown,
    required this.onCloseTask,
    super.key,
  });

  final ApplicationRelease release;
  final ApplicationUpdateService service;
  final List<ApplicationUpdatePackage> packages;
  final RequestScope scope;
  final VoidCallback onShown;
  final void Function(Future<void> Function()) onCloseTask;

  @override
  State<ApplicationUpdateDialog> createState() =>
      _ApplicationUpdateDialogState();
}

class _ApplicationUpdateDialogState extends State<ApplicationUpdateDialog> {
  late final _scope = RequestScope(parent: widget.scope);
  late final _lines = const LineSplitter().convert(widget.release.notes);
  final _scroll = ScrollController();
  ApplicationUpdatePackage? _package;
  ApplicationUpdateDownloadProgress? _progress;
  File? _file;
  bool _expanded = false;
  bool _busy = false;
  String? _error;
  String? _notice;
  Future<void>? _work;
  Future<void>? _closing;
  Animation<double>? _showAnimation;
  bool _shown = false;
  bool _shownFrameQueued = false;

  bool get _active =>
      mounted &&
      !_scope.isCancelled &&
      ModalRoute.of(context)?.isCurrent == true &&
      NavigationAdmission.allows(context);

  @override
  void initState() {
    super.initState();
    _package = widget.packages.isEmpty ? null : widget.packages.first;
    widget.onCloseTask(closeAndWait);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showAnimation = ModalRoute.of(context)?.animation;
      if ((_showAnimation?.value ?? 1) > 0) {
        _markShown();
      } else {
        _showAnimation?.addListener(_waitForVisibleFrame);
      }
    });
  }

  void _waitForVisibleFrame() {
    if (_shownFrameQueued || (_showAnimation?.value ?? 0) <= 0) return;
    _shownFrameQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shownFrameQueued = false;
      if (_active && (_showAnimation?.value ?? 0) > 0) _markShown();
    });
  }

  void _markShown() {
    if (_shown || !_active) return;
    _shown = true;
    _showAnimation?.removeListener(_waitForVisibleFrame);
    widget.onShown();
  }

  Future<void> closeAndWait() => _closing ??= () async {
    _scope.cancel();
    try {
      await _work;
    } finally {
      _scope.dispose();
    }
  }();

  @override
  void dispose() {
    _showAnimation?.removeListener(_waitForVisibleFrame);
    unawaited(
      closeAndWait().catchError((Object error, StackTrace stack) {
        Log.error('Close application update dialog', error, stack);
      }),
    );
    _scroll.dispose();
    super.dispose();
  }

  void _start({bool exportOnly = false}) {
    if (_busy || !_active) return;
    final done = Completer<void>();
    _work = done.future;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    Future<void>.sync(
      () => _execute(exportOnly),
    ).then(done.complete, onError: done.completeError).whenComplete(() {
      if (mounted && !_scope.isCancelled) setState(() => _busy = false);
    });
  }

  Future<void> _execute(bool exportOnly) async {
    try {
      final package = _package;
      if (package == null ||
          !package.asset.canVerify ||
          widget.service.installation == null) {
        if (!await launchUrlString(widget.release.pageUrl)) {
          throw StateError('The release page could not be opened');
        }
        if (mounted && _active) Navigator.of(context).pop();
        return;
      }
      if (_file == null) {
        final file = await widget.service.download(
          package.asset,
          scope: _scope,
          onProgress: (progress) {
            if (mounted && !_scope.isCancelled) {
              setState(() => _progress = progress);
            }
          },
        );
        _scope.check();
        if (mounted) {
          setState(() {
            _file = file;
            _progress = null;
            _notice = 'Download verified'.tl;
          });
        }
        return;
      }
      setState(
        () => _progress = ApplicationUpdateDownloadProgress(
          stage: ApplicationUpdateDownloadStage.verifying,
          received: package.asset.size,
          total: package.asset.size,
          source: '',
        ),
      );
      await widget.service.verifyPackage(_file!, package.asset, scope: _scope);
      _scope.check();
      if (!mounted || !_active) return;
      if (exportOnly || !package.canInstall) {
        final saved = await widget.service.installation!.export(
          _file!,
          checkActive: () {
            _scope.check();
            if (!_active) throw const SelectionCancelled();
          },
        );
        if (_active && saved) {
          setState(() => _notice = 'Installation package saved'.tl);
        }
      } else if (package.requiresExit) {
        if (mounted && _active) {
          Navigator.of(
            context,
          ).pop(ApplicationUpdateInstallRequest(package, _file!));
        }
      } else {
        await widget.service.installPackage(package, _file!, scope: _scope);
        if (_active) {
          setState(
            () => _notice =
                'Installer opened. Follow the system instructions.'.tl,
          );
        }
      }
    } on RequestCancelled {
      // Cancellation keeps a partial download available for a later retry.
    } on SelectionCancelled {
      // The picker owner still releases an export that returned after closing.
    } catch (error, stack) {
      Log.error('Application update package', error, stack);
      if (_active) {
        setState(() => _error = applicationUpdateOperationMessage(error));
      }
    } finally {
      if (mounted && !_scope.isCancelled) setState(() => _progress = null);
    }
  }

  String get _primaryLabel {
    final package = _package;
    if (package == null ||
        !package.asset.canVerify ||
        widget.service.installation == null) {
      return 'Open release page'.tl;
    }
    if (_file == null) {
      return _error == null ? 'Download update'.tl : 'Retry download'.tl;
    }
    if (package.requiresExit) return 'Exit and install'.tl;
    if (package.kind == ApplicationUpdatePackageKind.apk) {
      return 'Install update'.tl;
    }
    return package.canInstall
        ? 'Open installation package'.tl
        : 'Save installation package'.tl;
  }

  Widget _bodyHeader(BuildContext context) {
    final theme = Theme.of(context);
    final package = _package;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.service.forHarmonyOS
              ? 'A new HarmonyOS version @v is available.'.tlParams({
                  'v': widget.release.version,
                })
              : widget.service.forAndroidTv
              ? 'A new TV version @v is available.'.tlParams({
                  'v': widget.release.version,
                })
              : 'A new version @v is available.'.tlParams({
                  'v': widget.release.version,
                }),
        ),
        if (widget.release.greeting.isNotEmpty) ...[
          const SizedBox(height: 16),
          ChangelogGreeting(widget.release.greeting),
        ],
        if (widget.packages.length > 1) ...[
          const SizedBox(height: 16),
          DropdownButtonFormField<ApplicationUpdatePackage>(
            key: const ValueKey('application-update-package'),
            initialValue: _package,
            isExpanded: true,
            decoration: InputDecoration(labelText: 'Installation package'.tl),
            items: [
              for (final item in widget.packages)
                DropdownMenuItem(
                  value: item,
                  child: Text(applicationUpdatePackageLabel(item.kind)),
                ),
            ],
            onChanged: _busy
                ? null
                : (package) => setState(() {
                    _package = package;
                    _file = null;
                    _error = null;
                    _notice = null;
                    _progress = null;
                  }),
          ),
        ],
        if (package != null) ...[
          const SizedBox(height: 12),
          Text(
            'Package size: @size'.tlParams({
              'size': _bytes(package.asset.size),
            }),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Text(
            _installationHint(package.kind),
            style: theme.textTheme.bodyMedium,
          ),
          if (!package.asset.canVerify) ...[
            const SizedBox(height: 8),
            Text(
              'This release has no package checksum. Download it from the official release page.'
                  .tl,
            ),
          ],
        ] else ...[
          const SizedBox(height: 12),
          Text(
            widget.service.forHarmonyOS
                ? _installationHint(ApplicationUpdatePackageKind.hap)
                : 'A compatible package could not be selected. Choose a package on the official release page.'
                      .tl,
          ),
        ],
        if (_progress case final progress?) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: progress.stage == ApplicationUpdateDownloadStage.downloading
                ? progress.received / progress.total
                : null,
            semanticsLabel: _progressLabel(progress.stage),
          ),
          const SizedBox(height: 8),
          Text(_progressLabel(progress.stage)),
          if (progress.stage == ApplicationUpdateDownloadStage.downloading)
            Text(
              '${_bytes(progress.received)} / ${_bytes(progress.total)}'
              '${progress.bytesPerSecond > 0 ? ' · ${_bytes(progress.bytesPerSecond)}/s' : ''}',
              style: theme.textTheme.bodySmall,
            ),
        ],
        if (_notice != null) ...[
          const SizedBox(height: 12),
          Semantics(liveRegion: true, child: Text(_notice!)),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (_lines.isNotEmpty)
          Semantics(
            expanded: _expanded,
            child: ListTile(
              key: const ValueKey('application-update-notes-toggle'),
              contentPadding: EdgeInsets.zero,
              title: Text("What's new".tl),
              trailing: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
              onTap: () => setState(() => _expanded = !_expanded),
            ),
          )
        else
          Text(
            'No release notes available'.tl,
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keep the scrollbar in the dialog's horizontal margin, outside the text.
    const contentPadding = EdgeInsets.symmetric(horizontal: 20);
    final media = MediaQuery.of(context);
    final available =
        media.size.height -
        media.viewInsets.vertical -
        media.padding.vertical -
        32;
    final theme = Theme.of(context);
    final primary = FilledButton.icon(
      onPressed: _busy ? null : _start,
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
      icon: _busy
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(_file == null ? Icons.download : Icons.system_update_alt),
      label: Text(_primaryLabel, textAlign: TextAlign.center),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: available.clamp(0, double.infinity),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: Padding(
                    padding: contentPadding,
                    child: CustomScrollView(
                      key: const ValueKey('application-update-content'),
                      controller: _scroll,
                      scrollBehavior: ScrollConfiguration.of(
                        context,
                      ).copyWith(scrollbars: false),
                      shrinkWrap: true,
                      slivers: [
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: 2,
                                      right: 12,
                                    ),
                                    child: Icon(
                                      Icons.system_update_alt,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                  Expanded(
                                    child: Semantics(
                                      namesRoute: true,
                                      child: Text(
                                        'New version available'.tl,
                                        style: theme.textTheme.titleLarge,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              _bodyHeader(context),
                            ],
                          ),
                        ),
                        if (_expanded)
                          SliverList.builder(
                            itemCount: _lines.length,
                            itemBuilder: (_, index) =>
                                ChangelogMarkdownBlock(_lines[index]),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_expanded)
                const Divider(height: 16, indent: 20, endIndent: 20)
              else
                const SizedBox(height: 16),
              Padding(
                padding: contentPadding,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () {
                        if (_active) Navigator.of(context).pop();
                      },
                      child: Text('Cancel'.tl),
                    ),
                    if (_file != null && _package?.canInstall == true)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _start(exportOnly: true),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        child: Text('Save as'.tl),
                      ),
                    primary,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _bytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
}

String _progressLabel(ApplicationUpdateDownloadStage stage) => switch (stage) {
  ApplicationUpdateDownloadStage.connecting =>
    'Connecting to download server'.tl,
  ApplicationUpdateDownloadStage.downloading => 'Downloading update'.tl,
  ApplicationUpdateDownloadStage.verifying =>
    'Verifying installation package'.tl,
};

String applicationUpdatePackageLabel(ApplicationUpdatePackageKind kind) =>
    switch (kind) {
      ApplicationUpdatePackageKind.apk => 'APK',
      ApplicationUpdatePackageKind.windowsInstaller => 'Windows installer'.tl,
      ApplicationUpdatePackageKind.windowsZip => 'Portable ZIP'.tl,
      ApplicationUpdatePackageKind.dmg => 'DMG',
      ApplicationUpdatePackageKind.ipa => 'IPA',
      ApplicationUpdatePackageKind.hap => 'Unsigned HAP'.tl,
      ApplicationUpdatePackageKind.appImage => 'AppImage',
      ApplicationUpdatePackageKind.deb => 'DEB',
      ApplicationUpdatePackageKind.rpm => 'RPM',
      ApplicationUpdatePackageKind.arch => 'Arch package'.tl,
    };

String _installationHint(ApplicationUpdatePackageKind kind) => switch (kind) {
  ApplicationUpdatePackageKind.apk =>
    'After downloading, Android will ask you to confirm installation. Your library and settings are kept.'
        .tl,
  ApplicationUpdatePackageKind.windowsInstaller =>
    'The app will save your data and exit before opening the installer. Install into the existing directory.'
        .tl,
  ApplicationUpdatePackageKind.windowsZip =>
    'Save the ZIP, exit the app, then extract it into the existing application directory.'
        .tl,
  ApplicationUpdatePackageKind.dmg =>
    'Open the DMG, quit the app, then replace it in Applications.'.tl,
  ApplicationUpdatePackageKind.ipa =>
    'Save the IPA and install it with AltStore or your signing tool. Keep the same signing identity to preserve app data.'
        .tl,
  ApplicationUpdatePackageKind.hap =>
    'Save the unsigned HAP and sign it with your existing key before upgrading. Keep the same signing identity to preserve app data.'
        .tl,
  ApplicationUpdatePackageKind.appImage =>
    'Save the AppImage, make it executable, then quit the app and replace the previous file.'
        .tl,
  ApplicationUpdatePackageKind.deb || ApplicationUpdatePackageKind.rpm =>
    'Open the package with your system installer and confirm the upgrade.'.tl,
  ApplicationUpdatePackageKind.arch =>
    'Save the package and upgrade it with pacman -U.'.tl,
};

String applicationUpdateOperationMessage(Object error) {
  final cause = error is ApplicationUpdateDownloadFailure ? error.cause : error;
  if (cause is FileSystemException) {
    return 'Could not save the update package. Check free space and cache folder permissions.'
        .tl;
  }
  if (cause is ApplicationUpdateIntegrityFailure) {
    return 'Package verification failed. The file will not be installed. Please retry the download.'
        .tl;
  }
  if (error is PlatformException) {
    return switch (error.code) {
      'signature_mismatch' =>
        'This package has a different signature and cannot update the current app. Use a package signed with the same key.'
            .tl,
      'version_mismatch' || 'version_downgrade' || 'package_mismatch' =>
        'This package does not match the current app or release. It will not be installed.'
            .tl,
      'installation_permission_denied' =>
        'Allow this app to install updates in Android settings, then try again.'
            .tl,
      _ =>
        'Could not open the installer. Save the package and install it manually.'
            .tl,
    };
  }
  return 'Could not download the update. Check your network and retry; downloaded progress is kept.'
      .tl;
}
