import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/features/pomodoro/floating_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('computador: liga o flutuar ao sair e ouve quando flutuou', () async {
    const channel = MethodChannel('tdah/janela-teste-2');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    final w = FloatingWindow(channel: channel, android: false, desktop: true);
    await w.setAutoEnter(true);
    expect(calls.single.method, 'flutuarAoSair');
    expect(calls.single.arguments, true);

    // O lado nativo avisa que minimizaram e a janela flutuou.
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('flutuou')),
      (_) {},
    );
    expect(w.isFloating, isTrue);
    w.dispose();
  });

  test('Android: entra sozinho pelo picture-in-picture', () async {
    const channel = MethodChannel('tdah/janela-teste-3');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    final w = FloatingWindow(channel: channel, android: true, desktop: false);
    await w.setAutoEnter(true);
    await w.setAutoEnter(true);
    expect(calls.map((c) => c.method), ['pipAutomatico']);
    w.dispose();
  });
}
