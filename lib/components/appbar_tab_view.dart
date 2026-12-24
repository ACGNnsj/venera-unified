part of 'appbar.dart';

class TabViewBody extends StatefulWidget {
  /// Create a tab view body, which will show the child at the current tab index.
  const TabViewBody({super.key, required this.children, this.controller});

  final List<Widget> children;

  final TabController? controller;

  @override
  State<TabViewBody> createState() => _TabViewBodyState();
}

class _TabViewBodyState extends State<TabViewBody> {
  TabController? _controller;
  bool _active = true;

  int _currentIndex = 0;

  void updateIndex() {
    if (mounted && _active && _controller!.index != _currentIndex) {
      setState(() {
        _currentIndex = _controller!.index;
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindController();
  }

  void _bindController() {
    final next = widget.controller ?? DefaultTabController.of(context);
    if (!identical(next, _controller)) {
      _controller?.removeListener(updateIndex);
      _controller = next;
      next.addListener(updateIndex);
    }
    _currentIndex = next.index;
  }

  @override
  void didUpdateWidget(covariant TabViewBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindController();
  }

  @override
  void deactivate() {
    _active = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
    _currentIndex = _controller!.index;
  }

  @override
  void dispose() {
    _controller?.removeListener(updateIndex);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.children.isEmpty
        ? const SizedBox.shrink()
        : widget.children[_currentIndex];
  }
}
