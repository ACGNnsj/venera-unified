import 'package:venera_unified/foundation/operation_failure.dart';
import "package:flutter/material.dart";
import "package:venera_unified/components/appbar.dart";
import "package:venera_unified/components/select.dart";
import "package:venera_unified/features/comic_widgets/comic_widgets.dart";
import 'package:venera_unified/foundation/comic_descriptor.dart';
import 'package:venera_unified/foundation/discovery_source_catalog.dart';
import "package:venera_unified/foundation/context.dart";
import "package:venera_unified/foundation/translations.dart";
import "package:venera_unified/foundation/widget_utils.dart";

class RankingPage extends StatefulWidget {
  const RankingPage({required this.categoryKey, super.key});

  final String categoryKey;

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  late final CategoryComicsData data;
  late final Map<String, String> options;
  late String optionValue;

  void findData() {
    for (final source in discoverySources().sources) {
      if (source.categoryData?.key == widget.categoryKey) {
        data = source.categoryComicsData!;
        options = data.rankingData!.options;
        optionValue = options.keys.first;
        return;
      }
    }
    throw OperationFailure.message("${widget.categoryKey} Not found");
  }

  @override
  void initState() {
    findData();
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    var topPadding = context.padding.top + 56;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: Appbar(title: Text("Ranking".tl)),
      body: ComicList(
        key: Key(optionValue),
        errorLeading: SizedBox(height: topPadding),
        leadingSliver: buildOptions().sliverPadding(
          EdgeInsets.only(top: topPadding),
        ),
        loadPage: data.rankingData!.load == null
            ? null
            : (i) => data.rankingData!.load!(optionValue, i),
        loadNext: data.rankingData!.loadWithNext == null
            ? null
            : (i) => data.rankingData!.loadWithNext!(optionValue, i),
      ),
    );
  }

  Widget buildOptionItem(String text, String value, BuildContext context) {
    return OptionChip(
      text: text,
      isSelected: value == optionValue,
      onTap: () {
        if (value == optionValue) return;
        setState(() {
          optionValue = value;
        });
      },
    );
  }

  Widget buildOptions() {
    List<Widget> children = [];
    children.add(
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var option in options.entries)
            buildOptionItem(option.value.tl, option.key, context),
        ],
      ),
    );
    return SliverToBoxAdapter(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [...children, const Divider()],
      ).paddingLeft(8).paddingRight(8),
    );
  }
}
