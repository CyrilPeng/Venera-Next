import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/js_engine.dart';
import 'package:venera_next/foundation/js_html_documents.dart';

class _WarningLog {
  final entries = <({String title, String content})>[];

  void call(String title, String content) {
    entries.add((title: title, content: content));
  }
}

Object? _send(
  JsHtmlDocuments documents,
  String function, [
  Map<String, dynamic> fields = const {},
]) => documents.handleMessage({'function': function, ...fields});

void main() {
  group('document queries', () {
    test('parse and query return stable keys with real DOM values', () {
      final documents = JsHtmlDocuments(logWarning: _WarningLog().call);
      const source =
          '<div id="root" class="a b" data-x="1">'
          '<span>Hello</span><span>World</span></div>';

      expect(_send(documents, 'parse', {'key': 7, 'data': source}), isNull);

      expect(
        _send(documents, 'querySelector', {'key': 7, 'query': '#root'}),
        0,
      );
      expect(
        _send(documents, 'querySelector', {'key': 7, 'query': '.missing'}),
        isNull,
      );
      expect(
        _send(documents, 'querySelectorAll', {'key': 7, 'query': 'span'}),
        [1, 2],
      );
      expect(_send(documents, 'getText', {'doc': 7, 'key': 1}), 'Hello');
      expect(_send(documents, 'getAttributes', {'doc': 7, 'key': 0}), {
        'id': 'root',
        'class': 'a b',
        'data-x': '1',
      });
      expect(_send(documents, 'getClassNames', {'doc': 7, 'key': 0}), [
        'a',
        'b',
      ]);
      expect(_send(documents, 'getId', {'doc': 7, 'key': 0}), 'root');
      expect(_send(documents, 'getLocalName', {'doc': 7, 'key': 0}), 'div');
      expect(
        _send(documents, 'getInnerHTML', {'doc': 7, 'key': 0}),
        '<span>Hello</span><span>World</span>',
      );
      expect(_send(documents, 'getElementById', {'key': 7, 'id': 'root'}), 3);
      expect(_send(documents, 'getText', {'doc': 7, 'key': 3}), 'HelloWorld');
      expect(
        _send(documents, 'getElementById', {'key': 7, 'id': 'missing'}),
        isNull,
      );
      expect(_send(documents, 'unknown_function'), isNull);
    });

    test('element navigation keeps append-only element keys', () {
      final documents = JsHtmlDocuments(logWarning: _WarningLog().call);
      _send(documents, 'parse', {
        'key': 0,
        'data': '<ul><li>one</li><li>two</li><li>three</li></ul>',
      });
      expect(_send(documents, 'querySelector', {'key': 0, 'query': 'ul'}), 0);
      expect(_send(documents, 'getChildren', {'doc': 0, 'key': 0}), [1, 2, 3]);
      expect(
        _send(documents, 'dom_querySelector', {
          'doc': 0,
          'key': 0,
          'query': 'li',
        }),
        4,
      );
      expect(_send(documents, 'getText', {'doc': 0, 'key': 4}), 'one');
      expect(
        _send(documents, 'dom_querySelector', {
          'doc': 0,
          'key': 2,
          'query': 'li',
        }),
        isNull,
      );
      expect(
        _send(documents, 'dom_querySelectorAll', {
          'doc': 0,
          'key': 2,
          'query': 'li',
        }),
        isEmpty,
      );
      expect(_send(documents, 'getParent', {'doc': 0, 'key': 2}), 5);
      expect(_send(documents, 'getLocalName', {'doc': 0, 'key': 5}), 'ul');
      expect(_send(documents, 'getPreviousSibling', {'doc': 0, 'key': 2}), 6);
      expect(_send(documents, 'getText', {'doc': 0, 'key': 6}), 'one');
      expect(_send(documents, 'getNextSibling', {'doc': 0, 'key': 2}), 7);
      expect(_send(documents, 'getText', {'doc': 0, 'key': 7}), 'three');
      expect(
        _send(documents, 'getPreviousSibling', {'doc': 0, 'key': 1}),
        isNull,
      );
      expect(_send(documents, 'getNextSibling', {'doc': 0, 'key': 3}), isNull);
    });

    test('node references report type, text and element conversion', () {
      final documents = JsHtmlDocuments(logWarning: _WarningLog().call);
      _send(documents, 'parse', {
        'key': 0,
        'data': '<p>Hi<b>x</b><!--note--></p>',
      });
      _send(documents, 'querySelector', {'key': 0, 'query': 'p'});
      expect(_send(documents, 'getNodes', {'doc': 0, 'key': 0}), [0, 1, 2]);
      expect(_send(documents, 'node_type', {'doc': 0, 'key': 0}), 'text');
      expect(_send(documents, 'node_type', {'doc': 0, 'key': 1}), 'element');
      expect(_send(documents, 'node_type', {'doc': 0, 'key': 2}), 'comment');
      expect(_send(documents, 'node_text', {'doc': 0, 'key': 0}), 'Hi');
      expect(_send(documents, 'node_to_element', {'doc': 0, 'key': 0}), isNull);
      expect(_send(documents, 'node_to_element', {'doc': 0, 'key': 2}), isNull);
      expect(_send(documents, 'node_to_element', {'doc': 0, 'key': 1}), 1);
      expect(_send(documents, 'getText', {'doc': 0, 'key': 1}), 'x');
    });
  });

  group('ownership', () {
    test('same document key in separate registries stays isolated', () {
      final first = JsHtmlDocuments(logWarning: _WarningLog().call);
      final second = JsHtmlDocuments(logWarning: _WarningLog().call);
      _send(first, 'parse', {'key': 0, 'data': '<p>A</p>'});
      _send(second, 'parse', {'key': 0, 'data': '<p>B</p>'});

      expect(_send(first, 'querySelector', {'key': 0, 'query': 'p'}), 0);
      expect(_send(second, 'querySelector', {'key': 0, 'query': 'p'}), 0);
      expect(_send(first, 'getText', {'doc': 0, 'key': 0}), 'A');
      expect(_send(second, 'getText', {'doc': 0, 'key': 0}), 'B');

      expect(_send(first, 'dispose', {'key': 0}), isNull);
      expect(_send(second, 'getText', {'doc': 0, 'key': 0}), 'B');
      expect(
        () => _send(first, 'querySelector', {'key': 0, 'query': 'p'}),
        throwsA(isA<TypeError>()),
      );
    });

    test(
      'dispose removes only the requested document and tolerates repeats',
      () {
        final documents = JsHtmlDocuments(logWarning: _WarningLog().call);
        _send(documents, 'parse', {'key': 0, 'data': '<p>A</p>'});
        _send(documents, 'parse', {'key': 1, 'data': '<p>B</p>'});

        expect(_send(documents, 'dispose', {'key': 0}), isNull);
        expect(_send(documents, 'dispose', {'key': 0}), isNull);
        expect(_send(documents, 'dispose', {'key': 99}), isNull);
        expect(_send(documents, 'querySelector', {'key': 1, 'query': 'p'}), 0);
        expect(_send(documents, 'getText', {'doc': 1, 'key': 0}), 'B');
      },
    );

    test('clear releases every document reference', () {
      final documents = JsHtmlDocuments(logWarning: _WarningLog().call);
      _send(documents, 'parse', {'key': 0, 'data': '<p>A</p>'});
      _send(documents, 'parse', {'key': 1, 'data': '<p>B</p>'});

      documents.clear();

      expect(
        () => _send(documents, 'querySelector', {'key': 0, 'query': 'p'}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('capacity', () {
    test('a tenth document evicts the oldest with the original warning', () {
      final warnings = _WarningLog();
      final documents = JsHtmlDocuments(logWarning: warnings.call);
      for (var key = 0; key < 9; key++) {
        _send(documents, 'parse', {'key': key, 'data': '<p>$key</p>'});
      }
      expect(warnings.entries, isEmpty);

      _send(documents, 'parse', {'key': 9, 'data': '<p>9</p>'});

      expect(warnings.entries, hasLength(1));
      expect(warnings.entries.single.title, 'JS Engine');
      expect(
        warnings.entries.single.content,
        contains('deleting the oldest: 0'),
      );
      expect(
        () => _send(documents, 'querySelector', {'key': 0, 'query': 'p'}),
        throwsA(isA<TypeError>()),
      );
      expect(_send(documents, 'querySelector', {'key': 1, 'query': 'p'}), 0);
      expect(_send(documents, 'getText', {'doc': 1, 'key': 0}), '1');

      _send(documents, 'parse', {'key': 10, 'data': '<p>10</p>'});
      expect(warnings.entries, hasLength(2));
      expect(warnings.entries.last.content, contains('deleting the oldest: 1'));
    });

    test('reparsing an existing key at capacity still evicts the oldest', () {
      final warnings = _WarningLog();
      final documents = JsHtmlDocuments(logWarning: warnings.call);
      for (var key = 0; key < 9; key++) {
        _send(documents, 'parse', {'key': key, 'data': '<p>$key</p>'});
      }

      _send(documents, 'parse', {'key': 5, 'data': '<p>new</p>'});

      expect(warnings.entries, hasLength(1));
      expect(
        () => _send(documents, 'querySelector', {'key': 0, 'query': 'p'}),
        throwsA(isA<TypeError>()),
      );
      expect(_send(documents, 'querySelector', {'key': 5, 'query': 'p'}), 0);
      expect(_send(documents, 'getText', {'doc': 5, 'key': 0}), 'new');
    });
  });

  group('JsEngine forwarding', () {
    test(
      'closing one engine rejects late messages without disturbing another',
      () {
        final first = JsEngine.create();
        final second = JsEngine.create();
        addTearDown(second.dispose);

        first.handleHtmlCallback({
          'function': 'parse',
          'key': 0,
          'data': '<p>A</p>',
        });
        second.handleHtmlCallback({
          'function': 'parse',
          'key': 0,
          'data': '<p>B</p>',
        });

        expect(
          first.handleHtmlCallback({
            'function': 'querySelector',
            'key': 0,
            'query': 'p',
          }),
          0,
        );
        expect(
          second.handleHtmlCallback({
            'function': 'querySelector',
            'key': 0,
            'query': 'p',
          }),
          0,
        );
        expect(
          first.handleHtmlCallback({'function': 'getText', 'doc': 0, 'key': 0}),
          'A',
        );
        expect(
          second.handleHtmlCallback({
            'function': 'getText',
            'doc': 0,
            'key': 0,
          }),
          'B',
        );
        expect(
          first.handleHtmlCallback({'function': 'unknown_function'}),
          isNull,
        );

        first.dispose();
        first.dispose();
        expect(
          () => first.handleHtmlCallback({
            'function': 'parse',
            'key': 1,
            'data': '<p>late</p>',
          }),
          throwsStateError,
        );
        expect(
          second.handleHtmlCallback({
            'function': 'getText',
            'doc': 0,
            'key': 0,
          }),
          'B',
        );
      },
    );
  });
}
