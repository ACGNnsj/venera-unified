import 'package:venera_unified/features/history/history_api.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Shared chapter/page caption for favorite list and gallery entries.
String imageFavoritePlaceText(ImageFavorite image) {
  if (image.page == firstPage) {
    return '@a Cover'.tlParams({'a': image.epName});
  }
  return '@a - @b'.tlParams({'a': image.epName, 'b': '${image.page}'});
}
