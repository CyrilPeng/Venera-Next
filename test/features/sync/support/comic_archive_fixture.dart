import 'package:venera_next/features/sync/comic_backup.dart';

class ArchiveListingFakeOps implements ComicBackupWebDavOps {
  List<BackupFile> files = [];
  Future<List<BackupFile>> Function(BackupConfig)? onList;
  Future<void> Function()? onDelete;
  Future<void> Function()? onUpload;
  int listCalls = 0, deleteCalls = 0, downloadCalls = 0, uploadCalls = 0;

  @override
  Future<List<BackupFile>> list(BackupConfig config) async {
    listCalls++;
    return onList == null ? List.of(files) : onList!(config);
  }

  @override
  Future<void> deleteFile(BackupConfig config, String remotePath) async {
    deleteCalls++;
    await onDelete?.call();
    files.removeWhere((file) => config.remoteFilePath(file.name) == remotePath);
  }

  @override
  Future<void> uploadFile(
    BackupConfig config,
    String localPath,
    String remotePath,
  ) async {
    uploadCalls++;
    await onUpload?.call();
  }

  @override
  Future<void> downloadFile(
    BackupConfig config,
    String remotePath,
    String localPath,
  ) async {
    downloadCalls++;
    throw UnsupportedError('A download was not expected in this fixture');
  }

  @override
  Future<bool> exists(BackupConfig config, String remotePath) async =>
      files.any((file) => config.remoteFilePath(file.name) == remotePath);

  @override
  Future<void> ensureDirectory(BackupConfig config) async {}

  @override
  Future<void> test(BackupConfig config) async {}
}

BackupConfig archiveFixtureConfig({
  String url = 'https://archive.example.invalid/dav',
  String user = 'fixture',
  String pass = 'fixture-password',
  String path = '/archive/',
}) => BackupConfig(url: url, user: user, pass: pass, remotePath: path);

BackupFile archiveFixtureFile(String name, {int size = 100}) =>
    BackupFile(name: name, size: size, modified: DateTime(2026, 12, 1));
