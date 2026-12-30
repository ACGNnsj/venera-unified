import 'package:flutter/services.dart';
import 'package:venera_unified/foundation/comic_type.dart';

/// Custom deep-link scheme and host for home-screen reading widgets.
const readingWidgetScheme = 'venera-unified';
const readingWidgetHost = 'reading-widget';
const readingWidgetHistoryUri =
    '$readingWidgetScheme://$readingWidgetHost/history';
const readingWidgetChannel = MethodChannel('venera/reading_widget');

enum ReadingWidgetKind { history, following, updates, local }

typedef ReadingWidgetTarget = ({ReadingWidgetKind kind, String? id, int? type});

String readingWidgetListUri(ReadingWidgetKind kind) =>
    '$readingWidgetScheme://$readingWidgetHost/${kind.name}';

String readingWidgetComicUriFor({
  required String id,
  required ComicType type,
  ReadingWidgetKind kind = ReadingWidgetKind.history,
}) => Uri(
  scheme: readingWidgetScheme,
  host: readingWidgetHost,
  path: kind == ReadingWidgetKind.history ? '/read' : '/${kind.name}/read',
  queryParameters: {'id': id, 'type': '${type.value}'},
).toString();

ReadingWidgetTarget? resolveReadingWidgetLink(Uri uri) {
  if (uri.scheme != readingWidgetScheme ||
      uri.host != readingWidgetHost ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.toString().length > 4096) {
    return null;
  }
  final kind = uri.path == '/read'
      ? ReadingWidgetKind.history
      : ReadingWidgetKind.values
            .where(
              (kind) =>
                  uri.path == '/${kind.name}' ||
                  uri.path == '/${kind.name}/read',
            )
            .firstOrNull;
  if (kind == null) return null;
  if (uri.path == '/${kind.name}' && !uri.hasQuery) {
    return (kind: kind, id: null, type: null);
  }
  if (!(uri.path == '/read' || uri.path == '/${kind.name}/read') ||
      uri.queryParametersAll.length != 2 ||
      uri.queryParametersAll['id']?.length != 1 ||
      uri.queryParametersAll['type']?.length != 1) {
    return null;
  }
  final id = uri.queryParameters['id'];
  final type = int.tryParse(uri.queryParameters['type'] ?? '');
  if (id == null || id.isEmpty || type == null) return null;
  return (kind: kind, id: id, type: type);
}
