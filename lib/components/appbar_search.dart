part of 'appbar.dart';

class SearchBarController {
  _SearchBarMixin? _state;

  final void Function(String text)? onSearch;

  String currentText;

  void setText(String text) {
    _state?.setText(text);
  }

  String get text => _state?.getText() ?? '';

  set text(String text) {
    setText(text);
  }

  SearchBarController({this.onSearch, this.currentText = ''});
}

abstract mixin class _SearchBarMixin {
  void setText(String text);

  String getText();
}

/// Each field owns its editing resource; an external controller targets only
/// its latest attached field. Retiring an older field cannot detach a newer one.
mixin _SearchBarBinding<W extends StatefulWidget> on State<W>
    implements _SearchBarMixin {
  late final TextEditingController _editingController;
  late SearchBarController _controller;
  SearchBarController get searchController;

  @override
  void initState() {
    super.initState();
    _controller = searchController;
    _editingController = TextEditingController(text: _controller.currentText);
    _controller._state = this;
  }

  @override
  void didUpdateWidget(covariant W oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = searchController;
    if (identical(next, _controller)) return;
    if (identical(_controller._state, this)) _controller._state = null;
    _controller = next;
    _editingController.text = next.currentText;
    next._state = this;
  }

  @override
  void dispose() {
    if (identical(_controller._state, this)) _controller._state = null;
    _editingController.dispose();
    super.dispose();
  }

  @override
  void setText(String text) => _editingController.text = text;

  @override
  String getText() => _editingController.text;
}

class SliverSearchBar extends StatefulWidget {
  const SliverSearchBar({
    super.key,
    required this.controller,
    this.onChanged,
    this.action,
    this.focusNode,
  });

  final SearchBarController controller;

  final void Function(String)? onChanged;

  final Widget? action;

  final FocusNode? focusNode;

  @override
  State<SliverSearchBar> createState() => _SliverSearchBarState();
}

class _SliverSearchBarState extends State<SliverSearchBar>
    with _SearchBarBinding<SliverSearchBar> {
  @override
  SearchBarController get searchController => widget.controller;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return SliverPersistentHeader(
      pinned: true,
      delegate: _SliverSearchBarDelegate(
        editingController: _editingController,
        controller: _controller,
        topPadding: padding.top,
        leftPadding: padding.left,
        rightPadding: padding.right,
        barHeight: _scaledAppBarHeight(context, baseFontSize: 16.0),
        onChanged: widget.onChanged,
        action: widget.action,
        focusNode: widget.focusNode,
      ),
    );
  }
}

class _SliverSearchBarDelegate extends SliverPersistentHeaderDelegate {
  final TextEditingController editingController;

  final SearchBarController controller;

  final double topPadding;

  final double leftPadding;

  final double rightPadding;

  final double barHeight;

  final void Function(String)? onChanged;

  final Widget? action;

  final FocusNode? focusNode;

  const _SliverSearchBarDelegate({
    required this.editingController,
    required this.controller,
    required this.topPadding,
    required this.leftPadding,
    required this.rightPadding,
    required this.barHeight,
    this.onChanged,
    this.action,
    this.focusNode,
  });

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      height: barHeight + topPadding,
      width: double.infinity,
      padding: EdgeInsets.only(
        top: topPadding,
        left: leftPadding,
        right: rightPadding,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Row(
        children: [
          const SizedBox(width: 8),
          const BackButton(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TextField(
                focusNode: focusNode,
                controller: editingController,
                decoration: InputDecoration(
                  hintText: "Search".tl,
                  border: InputBorder.none,
                ),
                onSubmitted: (text) {
                  controller.onSearch?.call(text);
                },
                onChanged: onChanged,
              ),
            ),
          ),
          ListenableBuilder(
            listenable: editingController,
            builder: (context, child) {
              return editingController.text.isEmpty
                  ? const SizedBox()
                  : IconButton(
                      iconSize: 20,
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        editingController.clear();
                        onChanged?.call("");
                      },
                    );
            },
          ),
          ?action,
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  @override
  double get maxExtent => barHeight + topPadding;

  @override
  double get minExtent => barHeight + topPadding;

  @override
  bool shouldRebuild(covariant SliverPersistentHeaderDelegate oldDelegate) {
    return oldDelegate is! _SliverSearchBarDelegate ||
        editingController != oldDelegate.editingController ||
        controller != oldDelegate.controller ||
        topPadding != oldDelegate.topPadding ||
        leftPadding != oldDelegate.leftPadding ||
        rightPadding != oldDelegate.rightPadding ||
        barHeight != oldDelegate.barHeight ||
        onChanged != oldDelegate.onChanged ||
        action != oldDelegate.action ||
        focusNode != oldDelegate.focusNode;
  }
}

/// Total height of a search bar including the top system inset.
///
/// Shared by the bar implementations and overlays anchored beneath them.
double searchBarHeight(BuildContext context) =>
    _scaledAppBarHeight(context, baseFontSize: 16.0) +
    MediaQuery.paddingOf(context).top;

class AppSearchBar extends StatefulWidget {
  const AppSearchBar({super.key, required this.controller, this.action});

  final SearchBarController controller;

  final Widget? action;

  @override
  State<AppSearchBar> createState() => _SearchBarState();
}

class _SearchBarState extends State<AppSearchBar>
    with _SearchBarBinding<AppSearchBar> {
  @override
  SearchBarController get searchController => widget.controller;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Container(
      height: searchBarHeight(context),
      width: double.infinity,
      padding: EdgeInsets.only(
        top: padding.top,
        left: padding.left,
        right: padding.right,
      ),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Row(
        children: [
          const SizedBox(width: 8),
          const BackButton(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TextField(
                controller: _editingController,
                decoration: InputDecoration(
                  hintText: "Search".tl,
                  border: InputBorder.none,
                ),
                onSubmitted: (text) {
                  _controller.onSearch?.call(text);
                },
              ),
            ),
          ),
          ListenableBuilder(
            listenable: _editingController,
            builder: (context, child) {
              return _editingController.text.isEmpty
                  ? const SizedBox()
                  : IconButton(
                      iconSize: 20,
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _editingController.clear();
                      },
                    );
            },
          ),
          if (widget.action != null) widget.action!,
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}
