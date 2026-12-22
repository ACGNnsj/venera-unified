import 'package:flutter/widgets.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/discovery/discovery.dart';
import 'package:venera_unified/features/search/search.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/log.dart';

/// Opens the explore page for the for [title].
/// Translates [text] with the strings of the source identified by
/// [sourceKey], falling back to [text] itself when unavailable.
String translateForSource(String sourceKey, String text) => text.ts(sourceKey);

void openSingleExplorePage(BuildContext context, String title) {
  context.to(() => SingleExplorePage(title));
}

/// Opens the comic source management page.
void openComicSourcePage(BuildContext context) {
  context.to(() => const ComicSourcePage());
}

extension PageJumpTargetNavigation on PageJumpTarget {
  void jump(BuildContext context) {
    if (page == "search") {
      context.to(
        () => SearchResultPage(
          text: attributes?["text"] ?? attributes?["keyword"] ?? "",
          sourceKey: sourceKey,
          options: List.from(attributes?["options"] ?? []),
        ),
      );
    } else if (page == "category") {
      var key = ComicSource.find(sourceKey)!.categoryData!.key;
      final category =
          attributes?["category"] ??
          (throw ArgumentError("Category name is required"));
      final param = attributes?["param"];
      context.to(
        () => CategoryComicsPage(
          categoryKey: key,
          category: category,
          options: List.from(attributes?["options"] ?? []),
          param: param,
          extraActions: [
            CategoryShortcutPinButton(
              sourceKey: sourceKey,
              categoryKey: key,
              category: category,
              param: param,
            ),
          ],
        ),
      );
    } else {
      Log.error("Page Jump", "Unknown page: $page");
    }
  }
}
