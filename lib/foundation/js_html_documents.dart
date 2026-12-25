import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// Per-engine HTML document registry and script message dispatch. Each owner
/// keeps its own instance; documents and element keys never cross engines.
class JsHtmlDocuments {
  JsHtmlDocuments({
    required void Function(String title, String content) logWarning,
  }) : _logWarning = logWarning;

  static const _capacity = 9;
  final void Function(String title, String content) _logWarning;
  final _documents = <int, DocumentWrapper>{};

  Object? handleMessage(Map<String, dynamic> data) {
    switch (data["function"]) {
      case "parse":
        if (_documents.length >= _capacity) {
          final shouldDelete = _documents.keys.first;
          _logWarning(
            "JS Engine",
            "Too many documents, deleting the oldest: $shouldDelete\n"
                "Current documents: ${_documents.keys}",
          );
          _documents.remove(shouldDelete);
        }
        _documents[data["key"]] = DocumentWrapper.parse(data["data"]);
        return null;
      case "querySelector":
        var key = data["key"];
        return _documents[key]!.querySelector(data["query"]);
      case "querySelectorAll":
        var key = data["key"];
        return _documents[key]!.querySelectorAll(data["query"]);
      case "getText":
        return _documents[data["doc"]]!.elementGetText(data["key"]);
      case "getAttributes":
        return _documents[data["doc"]]!.elementGetAttributes(data["key"]);
      case "dom_querySelector":
        var doc = _documents[data["doc"]]!;
        return doc.elementQuerySelector(data["key"], data["query"]);
      case "dom_querySelectorAll":
        var doc = _documents[data["doc"]]!;
        return doc.elementQuerySelectorAll(data["key"], data["query"]);
      case "getChildren":
        var doc = _documents[data["doc"]]!;
        return doc.elementGetChildren(data["key"]);
      case "getNodes":
        var doc = _documents[data["doc"]]!;
        return doc.elementGetNodes(data["key"]);
      case "getInnerHTML":
        var doc = _documents[data["doc"]]!;
        return doc.elementGetInnerHTML(data["key"]);
      case "getParent":
        var doc = _documents[data["doc"]]!;
        return doc.elementGetParent(data["key"]);
      case "node_text":
        return _documents[data["doc"]]!.nodeGetText(data["key"]);
      case "node_type":
        return _documents[data["doc"]]!.nodeType(data["key"]);
      case "node_to_element":
        return _documents[data["doc"]]!.nodeToElement(data["key"]);
      case "dispose":
        var docKey = data["key"];
        _documents.remove(docKey);
        return null;
      case "getClassNames":
        return _documents[data["doc"]]!.getClassNames(data["key"]);
      case "getId":
        return _documents[data["doc"]]!.getId(data["key"]);
      case "getLocalName":
        return _documents[data["doc"]]!.getLocalName(data["key"]);
      case "getElementById":
        return _documents[data["key"]]!.getElementById(data["id"]);
      case "getPreviousSibling":
        return _documents[data["doc"]]!.getPreviousSibling(data["key"]);
      case "getNextSibling":
        return _documents[data["doc"]]!.getNextSibling(data["key"]);
    }
    return null;
  }

  void clear() => _documents.clear();
}

class DocumentWrapper {
  final dom.Document doc;

  DocumentWrapper.parse(String doc) : doc = html.parse(doc);

  var elements = <dom.Element>[];

  var nodes = <dom.Node>[];

  // Script handles are stable indices for the lifetime of this document.
  int? _remember(dom.Element? element) {
    if (element == null) return null;
    elements.add(element);
    return elements.length - 1;
  }

  List<int> _rememberAll(Iterable<dom.Element> matches) {
    final start = elements.length;
    elements.addAll(matches);
    return List.generate(elements.length - start, (index) => start + index);
  }

  int? querySelector(String query) => _remember(doc.querySelector(query));

  List<int> querySelectorAll(String query) =>
      _rememberAll(doc.querySelectorAll(query));

  String? elementGetText(int key) {
    return elements[key].text;
  }

  Map<String, String> elementGetAttributes(int key) {
    return elements[key].attributes.map(
      (key, value) => MapEntry(key.toString(), value),
    );
  }

  String? elementGetInnerHTML(int key) {
    return elements[key].innerHtml;
  }

  int? elementGetParent(int key) => _remember(elements[key].parent);

  int? elementQuerySelector(int key, String query) =>
      _remember(elements[key].querySelector(query));

  List<int> elementQuerySelectorAll(int key, String query) =>
      _rememberAll(elements[key].querySelectorAll(query));

  List<int> elementGetChildren(int key) => _rememberAll(elements[key].children);

  List<int> elementGetNodes(int key) {
    var res = elements[key].nodes;
    var keys = <int>[];
    for (var node in res) {
      nodes.add(node);
      keys.add(nodes.length - 1);
    }
    return keys;
  }

  String? nodeGetText(int key) {
    return nodes[key].text;
  }

  String nodeType(int key) {
    return switch (nodes[key].nodeType) {
      dom.Node.ELEMENT_NODE => "element",
      dom.Node.TEXT_NODE => "text",
      dom.Node.COMMENT_NODE => "comment",
      dom.Node.DOCUMENT_NODE => "document",
      _ => "unknown",
    };
  }

  int? nodeToElement(int key) {
    final node = nodes[key];
    return node is dom.Element ? _remember(node) : null;
  }

  List<String> getClassNames(int key) {
    return (elements[key]).classes.toList();
  }

  String? getId(int key) {
    return (elements[key]).id;
  }

  String? getLocalName(int key) {
    return (elements[key]).localName;
  }

  int? getElementById(String id) => _remember(doc.getElementById(id));

  int? getPreviousSibling(int key) =>
      _remember(elements[key].previousElementSibling);

  int? getNextSibling(int key) => _remember(elements[key].nextElementSibling);
}
