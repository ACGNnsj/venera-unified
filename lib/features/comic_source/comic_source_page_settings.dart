part of 'comic_source_page.dart';

class _CallbackSetting extends StatefulWidget {
  const _CallbackSetting({
    super.key,
    required this.setting,
    required this.source,
    required this.manager,
  });

  final MapEntry<String, Map<String, dynamic>> setting;

  final ComicSource source;
  final ComicSourceManager manager;

  @override
  State<_CallbackSetting> createState() => _CallbackSettingState();
}

class _CallbackSettingState extends State<_CallbackSetting> {
  String get key => widget.setting.key;

  String get buttonText => widget.setting.value['buttonText'] ?? "Click";

  String get title => widget.setting.value['title'] ?? key;

  bool isLoading = false;
  WindowSelectionTask? _task;

  @override
  void dispose() {
    _task?.cancel();
    super.dispose();
  }

  Future<void> onClick() async {
    if (!mounted || isLoading) return;
    final task = WindowSelectionTask(context);
    final source = widget.source;
    final manager = widget.manager;
    bool current() =>
        mounted &&
        identical(widget.source, source) &&
        identical(widget.manager, manager) &&
        !manager.isClosing &&
        identical(manager.find(source.key), source);
    if (!task.canPresent || !current()) return;
    final callback = widget.setting.value['callback'];
    _task = task;
    setState(() => isLoading = true);
    try {
      await task.run<void>((_) async {
        if (!current()) throw const SelectionCancelled();
        await invokeJsCallbackToCompletion(callback, []);
      });
    } on SelectionCancelled {
      // UI cancellation still joins the original accepted invocation.
    } catch (error, stack) {
      Log.error('Source setting callback', error, stack);
      if (mounted && current() && task.canPresent) {
        context.showMessage(message: error.toString());
      }
    } finally {
      _task = null;
      if (mounted && isLoading) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = buttonText.ts(widget.source.key);
    final translatedTitle = title.ts(widget.source.key);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final text = TextPainter(
          text: TextSpan(text: label, style: const TextStyle(fontSize: 14)),
          textScaler: scaler,
          textDirection: Directionality.of(context),
        )..layout();
        // Keep the usual tile padding and enough title space beside the button.
        final stacked =
            scaler.scale(14) > 14 ||
            text.width + 32 + 56 + 40 >= constraints.maxWidth;
        text.layout(
          maxWidth: (constraints.maxWidth - 64).clamp(1, double.infinity),
        );
        final height = (text.height + 16).clamp(48.0, double.infinity);
        text.dispose();
        final button = Semantics(
          button: true,
          enabled: !isLoading,
          label: isLoading ? label : null,
          child: Button.normal(
            onPressed: onClick,
            isLoading: isLoading,
            padding: stacked
                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
                : null,
            child: Text(label),
          ),
        );
        if (!stacked) {
          return ListTile(
            title: Text(translatedTitle),
            trailing: button.fixHeight(32),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                translatedTitle,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: height),
                child: button,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SourceSettingInput extends StatefulWidget {
  const _SourceSettingInput({
    required this.source,
    required this.settingKey,
    required this.title,
    required this.initialValue,
    this.validator,
  });
  final ComicSource source;
  final String settingKey;
  final String title;
  final String initialValue;
  final RegExp? validator;
  @override
  State<_SourceSettingInput> createState() => _SourceSettingInputState();
}

class _SourceSettingInputState extends SettingsSaveState<_SourceSettingInput> {
  late final input = TextEditingController(text: widget.initialValue);
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!acceptsSettingsChanges || savingSettings || hasSettingsSaveError) {
      return;
    }
    final value = input.text;
    if (widget.validator?.hasMatch(value) == false) {
      setState(() => error = 'Invalid input'.tl);
      return;
    }
    final target = widget.source;
    final key = widget.settingKey;
    SourceDataEdit? edit;
    await saveSetting(
      key,
      () => (edit ??= target.prepareDataEdit((draft) {
        (draft['settings'] ??= <String, dynamic>{})[key] = value;
      })).save(),
      onSaved: () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(leaveSettings());
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) => protectSettings(
    AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Semantics(
        label: widget.title,
        child: TextField(
          controller: input,
          autofocus: true,
          enabled:
              acceptsSettingsChanges &&
              !savingSettings &&
              !hasSettingsSaveError,
          decoration: InputDecoration(errorText: error),
          onSubmitted: (_) => save(),
        ),
      ),
      actions: [
        settingsSaveStatus,
        TextButton(onPressed: leaveSettings, child: Text('Cancel'.tl)),
        FilledButton(
          onPressed:
              acceptsSettingsChanges && !savingSettings && !hasSettingsSaveError
              ? save
              : null,
          child: Text('Save'.tl),
        ),
      ],
    ),
  );
}
