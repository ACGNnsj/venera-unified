import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/app_data_sync_fields.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/volume_navigation.dart';

void main() {
  const channel = MethodChannel('venera/volume');
  const codec = StandardMethodCodec();
  late TestDefaultBinaryMessenger messenger;
  late List<MethodCall> calls;
  String? activeToken;

  Future<void> flushSync(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump();
      if (!VolumePageScope.debugSynchronizationPending) break;
    }
  }

  Future<void> sendVolumeEvent(int value) async {
    final token = activeToken;
    expect(token, isNotNull);
    final reply = Completer<void>();
    messenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(
        MethodCall('event', {'token': token, 'value': value}),
      ),
      (_) => reply.complete(),
    );
    await reply.future;
  }

  setUp(() {
    VolumePageScope.debugPlatformSupportedOverride = true;
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    calls = <MethodCall>[];
    activeToken = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final args = call.arguments as Map;
      final token = args['token'] as String;
      if (call.method == 'listen') {
        activeToken = token;
      } else if (call.method == 'cancel' && activeToken == token) {
        activeToken = null;
      }
      return null;
    });
  });

  tearDown(() {
    VolumePageScope.debugPlatformSupportedOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('preferences default to false and are marked device-only', () {
    expect(AppPreferences.interfaceVolumeKeys.storageDefault, isFalse);
    expect(AppPreferences.volumeUpLongPressBack.storageDefault, isFalse);
    expect(AppPreferences.all, contains(AppPreferences.interfaceVolumeKeys));
    expect(AppPreferences.all, contains(AppPreferences.volumeUpLongPressBack));
    expect(appDataDeviceOnlyFields, contains('interfaceVolumeKeys'));
    expect(appDataDeviceOnlyFields, contains('volumeUpLongPressBack'));
  });

  testWidgets(
    'VolumeKeyScrollScope scrolls active vertical list on volume keys',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        VolumeKeyScrollScope(
          enabled: true,
          child: MaterialApp(
            navigatorObservers: [VolumeNavigationObserver()],
            home: Scaffold(
              body: ListView.builder(
                controller: controller,
                itemCount: 40,
                itemBuilder: (_, index) =>
                    SizedBox(height: 80, child: Text('$index')),
              ),
            ),
          ),
        ),
      );
      await flushSync(tester);
      expect(calls.map((c) => c.method), ['listen']);
      expect(
        (calls.single.arguments as Map).containsKey('longPressUpBack'),
        isFalse,
      );

      await sendVolumeEvent(2);
      await tester.pump();
      expect(controller.offset, greaterThan(0));

      final scrolledDown = controller.offset;
      await sendVolumeEvent(1);
      await tester.pump();
      expect(controller.offset, lessThan(scrolledDown));
    },
  );

  testWidgets('VolumeKeyScrollScope pops route on hold-Volume-Up back event', (
    tester,
  ) async {
    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      VolumeKeyScrollScope(
        enabled: true,
        longPressUpBack: true,
        child: MaterialApp(
          navigatorKey: navKey,
          navigatorObservers: [VolumeNavigationObserver()],
          home: const Scaffold(body: Text('Home')),
        ),
      ),
    );
    await flushSync(tester);
    expect((calls.last.arguments as Map)['longPressUpBack'], isTrue);

    unawaited(
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Detail')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await flushSync(tester);
    expect(find.text('Detail'), findsOneWidget);

    await sendVolumeEvent(3);
    await tester.pumpAndSettle();
    expect(find.text('Detail'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets(
    'VolumePageScope.suppress disables interface fallback while current',
    (tester) async {
      await tester.pumpWidget(
        VolumeKeyScrollScope(
          enabled: true,
          longPressUpBack: true,
          child: MaterialApp(
            navigatorObservers: [VolumeNavigationObserver()],
            home: const VolumePageScope.suppress(
              child: Scaffold(body: Text('Reader')),
            ),
          ),
        ),
      );
      await flushSync(tester);
      expect(activeToken, isNull);
    },
  );

  testWidgets('EditableText focus releases interface volume subscription', (
    tester,
  ) async {
    await tester.pumpWidget(
      VolumeKeyScrollScope(
        enabled: true,
        child: MaterialApp(
          navigatorObservers: [VolumeNavigationObserver()],
          home: const Scaffold(body: TextField()),
        ),
      ),
    );
    await flushSync(tester);
    expect(activeToken, isNotNull);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    await flushSync(tester);
    expect(activeToken, isNull);
  });
}
