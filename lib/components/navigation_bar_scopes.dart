part of 'navigation_bar.dart';

class _NaviPopScope extends StatefulWidget {
  const _NaviPopScope({
    required this.child,
    this.popGesture = false,
    required this.action,
  });

  final Widget child;
  final bool popGesture;
  final VoidCallback action;

  @override
  State<_NaviPopScope> createState() => _NaviPopScopeState();
}

class _NaviPopScopeState extends State<_NaviPopScope> {
  double _progress = 0;

  @override
  Widget build(BuildContext context) {
    return EdgeBackGestureDetector(
      enabled: () => widget.popGesture,
      onStart: () => _progress = 0,
      onUpdate: (delta) => _progress = (_progress + delta).clamp(0, 1),
      onEnd: (velocity) {
        final shouldPop = velocity.abs() >= 1
            ? velocity > 0 && _progress >= 0.1
            : _progress >= 0.5;
        _progress = 0;
        if (shouldPop) widget.action();
      },
      onCancel: () => _progress = 0,
      child: widget.child,
    );
  }
}

class _NaviHeroScope extends StatefulWidget {
  const _NaviHeroScope({required this.child, super.key});

  final Widget child;

  @override
  State<_NaviHeroScope> createState() => _NaviHeroScopeState();
}

class _NaviHeroScopeState extends State<_NaviHeroScope> {
  // A flight must keep its observer through rebuilds and finish with its navigator.
  late final _controller = MaterialApp.createMaterialHeroController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      HeroControllerScope(controller: _controller, child: widget.child);
}
