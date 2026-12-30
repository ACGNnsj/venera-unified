import 'package:flutter/material.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/comic_widgets/comic_widgets.dart';
import 'package:venera_unified/features/translated_comics/translated_comics_page.dart';
import 'package:venera_unified/foundation/comic_descriptor.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_translation/translation_service.dart';
import 'package:venera_unified/foundation/image_translation/translation_store.dart';
import 'package:venera_unified/foundation/translations.dart';

class TranslatedComicsSummary extends StatefulWidget {
  const TranslatedComicsSummary({super.key, this.showThumbnails = true});

  final bool showThumbnails;

  @override
  State<TranslatedComicsSummary> createState() =>
      _TranslatedComicsSummaryState();
}

class _TranslatedComicsSummaryState extends State<TranslatedComicsSummary> {
  final _heroIds = ComicCoverHeroIds();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        TranslationStore(),
        ImageTranslationService.instance,
      ]),
      builder: (context, _) {
        final translated = TranslationStore().isInitialized
            ? ImageTranslationService.translatedComics
            : const <StoredTranslationComic>[];
        final translatedKeys = {
          for (final item in translated)
            '${item.sourceKey}\u0000${item.comicId}',
        };
        final enabledOnly = ImageTranslationService.enabledComicKeys.where((
          key,
        ) {
          final separator = key.lastIndexOf('@');
          if (separator <= 0 || separator == key.length - 1) return false;
          final comicId = key.substring(0, separator);
          final sourceKey = key.substring(separator + 1);
          return !translatedKeys.contains('$sourceKey\u0000$comicId');
        }).length;
        final totalCount = translated.length + enabledOnly;
        final comics = [
          for (final item in translated.take(20))
            Comic(
              item.title.isEmpty ? item.comicId : item.title,
              item.cover,
              item.comicId,
              ComicSource.find(item.sourceKey)?.name,
              const [],
              '',
              item.sourceKey,
              null,
              null,
            ),
        ];
        _heroIds.retain(comics);

        return SliverToBoxAdapter(
          child: Container(
            margin: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
                width: 0.6,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.translate_rounded),
                  title: Text('${'Translation Library'.tl} · $totalCount'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.to(() => const TranslatedComicsPage()),
                ),
                if (comics.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Text('No translation entries'.tl),
                  )
                else if (widget.showThumbnails)
                  SizedBox(
                    height: 152,
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      scrollDirection: Axis.horizontal,
                      itemCount: comics.length,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: SimpleComicTile(
                          comic: comics[index],
                          heroID: _heroIds.forComic(comics[index]),
                          gaplessPlayback: true,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
