import 'package:flutter/material.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/network/cache.dart';

enum NetworkFavoriteBatchItemStatus {
  success,
  alreadyAdded,
  failed,
  requiresLogin,
}

class NetworkFavoriteBatchItemResult {
  const NetworkFavoriteBatchItemResult(this.comic, this.status, [this.error]);
  final Comic comic;
  final NetworkFavoriteBatchItemStatus status;
  final String? error;

  bool get done =>
      status == NetworkFavoriteBatchItemStatus.success ||
      status == NetworkFavoriteBatchItemStatus.alreadyAdded;
}

class NetworkFavoriteBatchResult {
  const NetworkFavoriteBatchResult(this.items);
  final List<NetworkFavoriteBatchItemResult> items;

  int _count(NetworkFavoriteBatchItemStatus status) =>
      items.where((item) => item.status == status).length;
  int get successCount => _count(NetworkFavoriteBatchItemStatus.success);
  int get alreadyAddedCount =>
      _count(NetworkFavoriteBatchItemStatus.alreadyAdded);
  int get failedCount => _count(NetworkFavoriteBatchItemStatus.failed);
  int get requiresLoginCount =>
      _count(NetworkFavoriteBatchItemStatus.requiresLogin);
}

bool supportsNetworkFavoriteBatch(FavoriteData? data) =>
    data != null &&
    data.addOrDelFavorite != null &&
    (!data.multiFolder || data.loadFolders != null);

bool _needsLogin(String? error) =>
    error == 'Not login' || (error?.contains('Login expired') ?? false);

/// Keep calls sequential and check the session after every async boundary.
/// A comic already held in a different exclusive folder must never be moved.
Future<NetworkFavoriteBatchResult> addComicsToNetworkFavorite({
  required FavoriteData data,
  required bool Function() isLogged,
  required String folderId,
  required List<Comic> comics,
  bool Function()? isCurrent,
  ValueChanged<int>? onProgress,
}) async {
  final results = <NetworkFavoriteBatchItemResult>[];
  final add = data.addOrDelFavorite;
  if (!supportsNetworkFavoriteBatch(data) ||
      add == null ||
      comics.any((comic) => comic.sourceKey != data.key)) {
    return NetworkFavoriteBatchResult([
      for (final comic in comics)
        NetworkFavoriteBatchItemResult(
          comic,
          NetworkFavoriteBatchItemStatus.failed,
          'Network favorites are not supported'.tl,
        ),
    ]);
  }
  var signedOut = false;
  for (final comic in comics.toSet()) {
    if (isCurrent?.call() == false) break;
    void record(NetworkFavoriteBatchItemStatus status, [String? error]) {
      results.add(NetworkFavoriteBatchItemResult(comic, status, error));
      onProgress?.call(results.length);
    }

    void fail(String? message) {
      signedOut = !isLogged() || _needsLogin(message);
      record(
        signedOut
            ? NetworkFavoriteBatchItemStatus.requiresLogin
            : NetworkFavoriteBatchItemStatus.failed,
        message,
      );
    }

    if (signedOut || !isLogged()) {
      signedOut = true;
      record(NetworkFavoriteBatchItemStatus.requiresLogin);
      continue;
    }
    try {
      if (data.multiFolder && data.singleFolderForSingleComic) {
        final folders = await data.loadFolders!(comic.id);
        if (isCurrent?.call() == false) break;
        if (!isLogged() || folders.error) {
          fail(folders.errorMessage);
          continue;
        }
        final current = folders.subData;
        if (current is! List ||
            current.any((id) => id is! String) ||
            folders.dataOrNull?.containsKey(folderId) != true) {
          fail('Could not verify the current folder'.tl);
          continue;
        }
        if (current.contains(folderId)) {
          record(NetworkFavoriteBatchItemStatus.alreadyAdded);
          continue;
        }
        if (current.isNotEmpty) {
          fail('Already in another folder'.tl);
          continue;
        }
      }
      final response = await add(
        comic.id,
        data.multiFolder ? folderId : '',
        true,
        null,
      );
      if (response.error || response.dataOrNull != true) {
        fail(response.errorMessage);
      } else {
        record(NetworkFavoriteBatchItemStatus.success);
      }
    } catch (error) {
      fail(error.toString());
    }
  }
  final result = NetworkFavoriteBatchResult(List.unmodifiable(results));
  if (result.successCount > 0) NetworkCacheManager().clear();
  return result;
}

Future<Set<Comic>> showNetworkFavoriteBatchDialog(
  BuildContext context, {
  required ComicSource source,
  required List<Comic> comics,
  required bool Function() isCurrent,
  ValueChanged<int>? onProgress,
}) async {
  final data = source.favoriteData;
  final account = source.accountRevision;
  bool valid() =>
      context.mounted &&
      isCurrent() &&
      identical(ComicSource.find(source.key), source) &&
      (ModalRoute.of(context)?.isCurrent ?? true);
  bool logged() => source.isLogged && source.accountRevision == account;
  if (!valid() || comics.isEmpty) return {};
  if (!logged()) {
    context.showMessage(message: 'Please login first'.tl);
    return {};
  }
  if (data == null ||
      !supportsNetworkFavoriteBatch(data) ||
      comics.any((comic) => comic.sourceKey != source.key)) {
    context.showMessage(message: 'Network favorites are not supported'.tl);
    return {};
  }
  final String? folderId;
  if (data.multiFolder) {
    Res<Map<String, String>> folders;
    try {
      folders = await data.loadFolders!();
    } catch (error, stack) {
      folders = Res.fromException(error, stack);
    }
    if (!context.mounted || !valid()) return {};
    if (!logged() || _needsLogin(folders.errorMessage)) {
      context.showMessage(message: 'Please login first'.tl);
      return {};
    }
    if (folders.error) {
      context.showMessage(
        message: folders.errorMessage ?? 'Failed to load folders'.tl,
      );
      return {};
    }
    final available = folders.dataOrNull;
    if (available == null || available.isEmpty) {
      context.showMessage(message: 'No folders found'.tl);
      return {};
    }
    folderId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('Select a folder'.tl),
        children: [
          for (final entry in available.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(entry.key),
              child: Text(entry.value),
            ),
        ],
      ),
    );
  } else {
    folderId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Add to network favorites'.tl),
        scrollable: true,
        content: Text(
          'Add @count comics to @source?'.tlParams({
            'count': comics.length,
            'source': source.name,
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('Cancel'.tl),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(''),
            child: Text('Add'.tl),
          ),
        ],
      ),
    );
  }
  if (folderId == null || !valid()) return {};
  final result = await addComicsToNetworkFavorite(
    data: data,
    isLogged: logged,
    isCurrent: valid,
    onProgress: onProgress,
    folderId: folderId,
    comics: comics,
  );
  if (!context.mounted || !valid() || result.items.isEmpty) return {};
  await _showResult(context, result);
  // The dialog can outlive this account, source or selection. Its successes
  // must never clear the selection in the replacement session.
  if (!valid() || !logged()) return {};
  return {
    for (final item in result.items)
      if (item.done) item.comic,
  };
}

Future<void> _showResult(
  BuildContext context,
  NetworkFavoriteBatchResult result,
) {
  final summary = [
    if (result.successCount > 0)
      '@a comics added'.tlParams({'a': result.successCount}),
    if (result.alreadyAddedCount > 0)
      'Already added: @a'.tlParams({'a': result.alreadyAddedCount}),
    if (result.failedCount > 0)
      '@a comics failed'.tlParams({'a': result.failedCount}),
    if (result.requiresLoginCount > 0)
      '@a comics require login'.tlParams({'a': result.requiresLoginCount}),
  ].join('\n');
  final failed = result.items.where((item) => !item.done).toList();
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Network Favorites'.tl),
      content: SizedBox(
        width: 380,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: failed.length + 1,
          itemBuilder: (_, index) {
            if (index == 0) return Text(summary);
            final item = failed[index - 1];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item.comic.title),
              subtitle: Text(
                item.status == NetworkFavoriteBatchItemStatus.requiresLogin
                    ? 'Please login first'.tl
                    : item.error ?? 'Failed'.tl,
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text('OK'.tl),
        ),
      ],
    ),
  );
}
