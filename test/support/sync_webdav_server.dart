import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef WebDavTestRequest = ({
  String method,
  String name,
  String? ifNoneMatch,
  String? ifMatch,
});
typedef WebDavStoredFile = ({Uint8List bytes, String etag});

class SyncWebDavServer {
  SyncWebDavServer(this.server);
  final HttpServer server;
  final files = <String, WebDavStoredFile>{};
  final requests = <WebDavTestRequest>[];
  final errors = <Object>[];
  String? failure;
  void Function()? onRead;

  /// Awaited after the PUT body is read and recorded, before files are
  /// written; useful as a write barrier between two participants.
  Future<void> Function()? beforePut;
  void snapshot(
    int version,
    String data, {
    int day = 20731,
    String suffix = '',
  }) {
    store(
      '$day-$version$suffix.venera',
      utf8.encode(jsonEncode({'version': version, 'data': data})),
    );
  }

  bool loseNextPutResponse = false;
  bool requireConditions = true;
  bool emitEtags = true;
  bool redirectDownloads = false;
  bool requireAuthentication = false;
  final downloadQueries = <String>[];
  var _revision = 0;
  static const path = '/dav/MixedRoot/';

  String get url =>
      'http://127.0.0.1:${server.port}${path.substring(0, path.length - 1)}';
  List<WebDavTestRequest> byMethod(String method) =>
      requests.where((request) => request.method == method).toList();

  static Future<SyncWebDavServer> start() async {
    final fixture = SyncWebDavServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fixture.server.listen(fixture._handle);
    return fixture;
  }

  void store(String name, List<int> bytes) => files[name] = (
    bytes: Uint8List.fromList(bytes),
    etag: '"revision-${++_revision}"',
  );

  Future<void> _handle(HttpRequest request) async {
    var detached = false;
    try {
      final downloading = request.uri.path.startsWith('/download/');
      final name = downloading
          ? request.uri.path.substring('/download/'.length)
          : request.uri.path.startsWith(path)
          ? request.uri.path.substring(path.length)
          : 'invalid-root';
      requests.add((
        method: request.method,
        name: name,
        ifNoneMatch: request.headers.value(HttpHeaders.ifNoneMatchHeader),
        ifMatch: request.headers.value(HttpHeaders.ifMatchHeader),
      ));
      final body = await request.fold<BytesBuilder>(
        BytesBuilder(),
        (all, chunk) => all..add(chunk),
      );
      if (requireAuthentication &&
          request.headers.value(HttpHeaders.authorizationHeader) !=
              'Basic dXNlcjpwYXNzd29yZA==') {
        request.response.statusCode = HttpStatus.unauthorized;
        request.response.headers.set(
          HttpHeaders.wwwAuthenticateHeader,
          'Basic realm="VeneraNext"',
        );
        return;
      }
      switch (request.method) {
        case 'OPTIONS':
          request.response.statusCode = HttpStatus.ok;
        case 'PROPFIND':
          if (failure == 'listing') {
            request.response.statusCode = 503;
            return;
          }
          if (name.isNotEmpty) throw StateError('Wrong listing root');
          request.response.statusCode = HttpStatus.multiStatus;
          request.response.headers.contentType = ContentType(
            'application',
            'xml',
          );
          request.response.write(_listing());
        case 'GET':
          onRead?.call();
          final entry = files[name];
          if (entry == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else if (redirectDownloads && !downloading) {
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              '/download/$name?sign=Mixed%20Token',
            );
          } else {
            if (downloading) downloadQueries.add(request.uri.query);
            if (emitEtags) {
              request.response.headers.set(HttpHeaders.etagHeader, entry.etag);
            }
            request.response.contentLength = entry.bytes.length;
            request.response.add(entry.bytes);
          }
        case 'PUT':
          await beforePut?.call();
          if (failure == 'rejected') {
            request.response.statusCode = 507;
            return;
          }
          if (requireConditions &&
              request.headers.value(HttpHeaders.ifNoneMatchHeader) != '*') {
            throw StateError('Unconditional PUT is forbidden');
          }
          if (files.containsKey(name) && requireConditions) {
            request.response.statusCode = HttpStatus.preconditionFailed;
          } else {
            store(name, failure == 'tampered' ? [1, 2, 3] : body.takeBytes());
            if (failure == 'concurrent') snapshot(9, 'other', suffix: '-other');
            if (loseNextPutResponse) {
              loseNextPutResponse = false;
              final socket = await request.response.detachSocket(
                writeHeaders: false,
              );
              detached = true;
              socket.destroy();
            } else {
              request.response.statusCode = HttpStatus.created;
            }
          }
        case 'DELETE':
          if (failure == 'refused') {
            request.response.statusCode = HttpStatus.preconditionFailed;
            return;
          }
          final condition = request.headers.value(HttpHeaders.ifMatchHeader);
          if (requireConditions && (condition == null || condition == '*')) {
            throw StateError('Unconditional DELETE is forbidden');
          }
          final entry = files[name];
          if (entry == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else if (requireConditions && condition != entry.etag) {
            request.response.statusCode = HttpStatus.preconditionFailed;
          } else {
            files.remove(name);
            request.response.statusCode = HttpStatus.noContent;
          }
        default:
          throw StateError('Unexpected HTTP ${request.method}');
      }
    } catch (error) {
      errors.add(error);
      if (!detached) {
        request.response.statusCode = HttpStatus.internalServerError;
      }
    } finally {
      if (!detached) await request.response.close();
    }
  }

  String _listing() =>
      '''<?xml version="1.0"?>
<D:multistatus xmlns:D="DAV:">
<D:response><D:href>$path</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
${files.entries.map((entry) => '<D:response><D:href>$path${entry.key}</D:href><D:propstat><D:prop><D:resourcetype/>${emitEtags ? '<D:getetag>${entry.value.etag}</D:getetag>' : ''}<D:getcontentlength>${entry.value.bytes.length}</D:getcontentlength></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>').join()}
</D:multistatus>''';

  Future<void> close() => server.close(force: true);
}
