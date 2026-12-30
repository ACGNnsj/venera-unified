import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/routing/webview.dart';
import 'package:venera_unified/routing/windows_webview_environment.dart';

void main() {
  test('system and direct proxies return no manual ProxyRule', () {
    for (final proxy in ['system', ' direct ', 'direct']) {
      expect(webviewProxyRule(proxy, isAndroid: true, isApple: false), isNull);
      expect(webviewProxyRule(proxy, isAndroid: false, isApple: true), isNull);
    }
  });

  test('Android normalizes bare host:port and preserves explicit schemes', () {
    final bare = webviewProxyRule(
      '127.0.0.1:7890',
      isAndroid: true,
      isApple: false,
    );
    expect(bare?.url, 'http://127.0.0.1:7890');

    final socks = webviewProxyRule(
      'socks5://127.0.0.1:1080',
      isAndroid: true,
      isApple: false,
    );
    expect(socks?.url, 'socks5://127.0.0.1:1080');
  });

  test(
    'Apple validates proxy URL, defaults ports, and decodes credentials',
    () {
      final httpDefault = webviewProxyRule(
        'proxy.example.com',
        isAndroid: false,
        isApple: true,
      );
      expect(httpDefault?.url, 'http://proxy.example.com:80');
      expect(httpDefault?.username, isNull);
      expect(httpDefault?.password, isNull);

      final socksDefault = webviewProxyRule(
        'socks5://proxy.example.com',
        isAndroid: false,
        isApple: true,
      );
      expect(socksDefault?.url, 'socks5://proxy.example.com:1080');

      final auth = webviewProxyRule(
        'http://alice:p%40ss%3A1@127.0.0.1:8080/',
        isAndroid: false,
        isApple: true,
      );
      expect(auth?.url, 'http://127.0.0.1:8080');
      expect(auth?.username, 'alice');
      expect(auth?.password, 'p@ss:1');
    },
  );

  test('Apple rejects malformed or unsupported proxy URLs', () {
    for (final invalid in [
      'socks4://127.0.0.1:1080',
      'http://127.0.0.1:0',
      'http://127.0.0.1:7890/path',
      'http://127.0.0.1:7890?a=1',
      'http://127.0.0.1:7890#frag',
    ]) {
      expect(
        () => webviewProxyRule(invalid, isAndroid: false, isApple: true),
        throwsA(isA<WebviewEnvironmentException>()),
        reason: 'expected $invalid to fail validation',
      );
    }
  });
}
