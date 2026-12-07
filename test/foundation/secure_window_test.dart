import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/secure_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('venera/method_channel-test');
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('locks the window when enabled', () async {
    await applySecureWindow(
      channel: channel,
      isAndroid: () => true,
      enabled: true,
    );

    expect(calls, hasLength(1));
    expect(calls.single.method, 'setSecureWindow');
    expect(calls.single.arguments, {'set': true});
  });

  test('unlocks the window when disabled', () async {
    await applySecureWindow(
      channel: channel,
      isAndroid: () => true,
      enabled: false,
    );

    expect(calls.single.arguments, {'set': false});
  });

  test('skips platforms without a screen capture lock', () async {
    await applySecureWindow(
      channel: channel,
      isAndroid: () => false,
      enabled: true,
    );

    expect(calls, isEmpty);
  });
}
