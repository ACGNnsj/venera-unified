part of 'comic_source_page.dart';

class _LoginPage extends StatefulWidget {
  const _LoginPage({required this.config, required this.source});

  final AccountConfig config;

  final ComicSource source;

  @override
  State<_LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends SettingsSaveState<_LoginPage> {
  String username = "";
  String password = "";
  bool get loading => savingSettings;
  String? _loginError;

  final Map<String, String> _cookies = {};

  @override
  Widget build(BuildContext context) {
    return protectSettings(
      Scaffold(
        appBar: _sourceAppbar(context, 'Login'.tl),
        body: SafeArea(
          child: SingleChildScrollView(
            child: Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                constraints: const BoxConstraints(maxWidth: 400),
                child: AutofillGroup(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text("Login".tl, style: const TextStyle(fontSize: 24)),
                      const SizedBox(height: 32),
                      if (widget.config.cookieFields == null)
                        TextField(
                          decoration: InputDecoration(
                            labelText: "Username".tl,
                            border: const OutlineInputBorder(),
                          ),
                          enabled:
                              widget.config.login != null &&
                              !loading &&
                              !hasSettingsSaveError &&
                              acceptsSettingsChanges,
                          onChanged: (s) {
                            username = s;
                          },
                          autofillHints: const [AutofillHints.username],
                        ).paddingBottom(16),
                      if (widget.config.cookieFields == null)
                        TextField(
                          decoration: InputDecoration(
                            labelText: "Password".tl,
                            border: const OutlineInputBorder(),
                          ),
                          obscureText: true,
                          enabled:
                              widget.config.login != null &&
                              !loading &&
                              !hasSettingsSaveError &&
                              acceptsSettingsChanges,
                          onChanged: (s) {
                            password = s;
                          },
                          onSubmitted: (s) => login(),
                          autofillHints: const [AutofillHints.password],
                        ).paddingBottom(16),
                      for (var field
                          in widget.config.cookieFields ?? <String>[])
                        TextField(
                          decoration: InputDecoration(
                            labelText: field,
                            border: const OutlineInputBorder(),
                          ),
                          obscureText: true,
                          enabled:
                              widget.config.validateCookies != null &&
                              !loading &&
                              !hasSettingsSaveError &&
                              acceptsSettingsChanges,
                          onChanged: (s) {
                            _cookies[field] = s;
                          },
                        ).paddingBottom(16),
                      if (widget.config.login == null &&
                          widget.config.cookieFields == null)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.error_outline),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text("Login with password is disabled".tl),
                            ),
                          ],
                        )
                      else
                        FilledButton(
                          onPressed:
                              loading ||
                                  hasSettingsSaveError ||
                                  !acceptsSettingsChanges
                              ? null
                              : login,
                          child: Text("Continue".tl),
                        ),
                      const SizedBox(height: 24),
                      if (_loginError != null)
                        Text(
                          _loginError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      settingsSaveStatus,
                      if (widget.config.loginWebsite != null)
                        TextButton(
                          onPressed:
                              loading ||
                                  hasSettingsSaveError ||
                                  !acceptsSettingsChanges
                              ? null
                              : () {
                                  unawaited(loginWithWebview());
                                },
                          child: Text("Login with webview".tl),
                        ),
                      const SizedBox(height: 8),
                      if (widget.config.registerWebsite != null)
                        TextButton(
                          onPressed: () =>
                              launchUrlString(widget.config.registerWebsite!),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.link),
                              const SizedBox(width: 8),
                              Flexible(child: Text("Create Account".tl)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> login() async {
    if (loading || hasSettingsSaveError || !acceptsSettingsChanges) return;
    final config = widget.config;
    if (config.login != null && (username.isEmpty || password.isEmpty)) {
      showToast(
        message: 'Cannot be empty'.tl,
        icon: const Icon(Icons.error_outline),
        context: context,
      );
      return;
    }
    if (config.login == null && config.validateCookies == null) return;
    final target = widget.source;
    final attempt = config.login != null
        ? SourceLoginAttempt.password(target, username, password)
        : SourceLoginAttempt.cookies(
            target,
            config.cookieFields!.map((e) => _cookies[e] ?? '').toList(),
          );
    bool success = false;
    _loginError = null;
    await saveSetting(
      'login',
      () async {
        final result = await attempt.save();
        success = !result.error && result.data;
        if (!success && mounted) {
          setState(
            () => _loginError = result.errorMessage ?? 'Invalid cookies'.tl,
          );
        }
      },
      onSaved: () {
        if (success) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(leaveSettings());
          });
        }
      },
    );
  }

  Future<void> loginWithWebview() async {
    if (savingSettings || hasSettingsSaveError || !acceptsSettingsChanges) {
      return;
    }
    final target = widget.source;
    CookieJarSql? cookieJar;
    await saveSetting('web-capture', () async {
      cookieJar = await SingleInstanceCookieJar.captureInstance();
    });
    if (cookieJar == null ||
        !mounted ||
        !acceptsSettingsChanges ||
        ModalRoute.of(context)?.isCurrent != true ||
        !NavigationAdmission.allows(context) ||
        !identical(ComicSource.find(target.key), target)) {
      return;
    }
    await context.to(
      () => _SourceWebLoginPage(source: target, cookieJar: cookieJar!),
    );
    if (mounted &&
        target.isLogged &&
        identical(ComicSource.find(target.key), target)) {
      await leaveSettings();
    }
  }
}

class _SourceWebLoginPage extends StatefulWidget {
  const _SourceWebLoginPage({required this.source, required this.cookieJar});
  final ComicSource source;
  final CookieJarSql cookieJar;
  @override
  State<_SourceWebLoginPage> createState() => _SourceWebLoginPageState();
}

class _SourceWebLoginPageState extends SettingsSaveState<_SourceWebLoginPage> {
  late String url = widget.source.account!.loginWebsite!;
  String title = '';
  DesktopWebview? _desktop;
  bool _finished = false;
  String? _error;
  WindowFrameController? _window;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _window = context
        .dependOnInheritedWidgetOfExactType<WindowFrameController>();
  }

  @override
  void initState() {
    super.initState();
    if (App.isLinux) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openDesktop());
      });
    }
  }

  Future<void> _openDesktop() async {
    await saveSetting('web-open', () async {
      if (!await DesktopWebview.isAvailable()) {
        throw StateError('Webview is not available'.tl);
      }
      if (!mounted || !acceptsSettingsChanges) return;
      final desktop = _desktop = DesktopWebview(
        initialUrl: url,
        onTitleChange: (value, controller) {
          title = value;
          _validateDesktop(controller);
        },
        onNavigation: (value, controller) {
          url = value;
          _validateDesktop(controller);
        },
        onClose: () {
          if (mounted && !_finished) unawaited(leaveSettings());
        },
      );
      await desktop.open();
    });
  }

  void _validateDesktop(DesktopWebview controller) {
    final capturedUrl = url;
    unawaited(
      _validate(capturedUrl, title, () async {
        final values = await controller.getCookies(capturedUrl);
        final cookies = [
          for (final entry in values.entries) io.Cookie(entry.key, entry.value),
        ];
        final raw = await controller.evaluateJavascript(
          'JSON.stringify(window.localStorage);',
        );
        final decoded = jsonDecode(raw ?? '{}');
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Invalid localStorage');
        }
        return (cookies: cookies, storage: decoded);
      }),
    );
  }

  void _validateEmbedded(InAppWebViewController controller) {
    final capturedUrl = url;
    unawaited(
      _validate(capturedUrl, title, () async {
        final cookies = await controller.getCookies(capturedUrl) ?? [];
        final items = await controller.webStorage.localStorage.getItems();
        return (
          cookies: cookies,
          storage: <String, dynamic>{
            for (final item in items)
              if (item.key != null) item.key!: item.value,
          },
        );
      }),
    );
  }

  Future<void> _validate(
    String capturedUrl,
    String capturedTitle,
    Future<({List<io.Cookie> cookies, Map<String, dynamic> storage})> Function()
    read,
  ) async {
    if (!mounted ||
        _finished ||
        savingSettings ||
        hasSettingsSaveError ||
        !acceptsSettingsChanges ||
        ModalRoute.of(context)?.isCurrent != true ||
        !NavigationAdmission.allows(context)) {
      return;
    }
    final source = widget.source;
    try {
      if (source.account!.checkLoginStatus?.call(capturedUrl, capturedTitle) !=
          true) {
        return;
      }
    } catch (error, stack) {
      Log.error('Source web login', error, stack);
      setState(() => _error = error.toString());
      return;
    }
    ({List<io.Cookie> cookies, Map<String, dynamic> storage})? captured;
    SourceDataEdit? edit;
    Future<void>? callback;
    bool cookiesSaved = false;
    await saveSetting(
      'web-login',
      () async {
        edit ??= source.prepareDataEdit((draft) {
          draft['_localStorage'] = captured!.storage;
          draft['account'] = 'ok';
        });
        edit!.checkCurrent();
        captured ??= await read();
        edit!.checkCurrent();
        if (!cookiesSaved) {
          await AppDataOperations.instance.access(() async {
            edit!.checkCurrent();
            await widget.cookieJar.saveFromResponseAsync(
              Uri.parse(capturedUrl),
              captured!.cookies,
            );
          });
          cookiesSaved = true;
        }
        await edit!.save();
        callback ??= Future<void>.sync(
          () => source.account!.onLoginWithWebviewSuccess?.call(),
        );
        await callback;
        // Include writes accepted by the success callback before reporting login.
        await source.saveData();
      },
      onSaved: () {
        _finished = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(leaveSettings());
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) => protectSettings(
    Column(
      children: [
        if (savingSettings || hasSettingsSaveError || _error != null)
          Material(
            child: SafeArea(
              bottom: false,
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  settingsSaveStatus,
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_error!),
                    ),
                ],
              ),
            ),
          ),
        Expanded(
          child: App.isLinux
              ? Scaffold(
                  appBar: Appbar(title: Text('Login with webview'.tl)),
                  body: Center(child: Text('Login with webview'.tl)),
                )
              : AbsorbPointer(
                  absorbing: savingSettings || hasSettingsSaveError,
                  child: AppWebview(
                    initialUrl: widget.source.account!.loginWebsite!,
                    onNavigation: (value, controller) {
                      url = value;
                      _validateEmbedded(controller);
                      return false;
                    },
                    onTitleChange: (value, controller) {
                      title = value;
                      _validateEmbedded(controller);
                    },
                  ),
                ),
        ),
      ],
    ),
  );

  @override
  void dispose() {
    final desktop = _desktop;
    if (desktop != null) {
      final closing = desktop.close();
      _window?.trackExitTask(closing);
      unawaited(
        closing.catchError((Object error, StackTrace stack) {
          Log.error('Source webview close', error, stack);
        }),
      );
    }
    super.dispose();
  }
}
