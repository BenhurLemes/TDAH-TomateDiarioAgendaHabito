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

  test(
    'computador: fixar deixa só o botão clicável e desfixar volta',
    () async {
      const channel = MethodChannel('tdah/janela-teste-4');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      final w = FloatingWindow(channel: channel, android: false, desktop: true);
      // Só dá para fixar com a janelinha flutuando.
      await w.pin();
      expect(w.isPinned, isFalse);
      expect(calls, isEmpty);

      await w.enter();
      await w.pin();
      expect(w.isPinned, isTrue);
      expect(calls.last.method, 'fixar');
      expect(calls.last.arguments, {'ligar': true});

      await w.setHitArea(const Rect.fromLTWH(250, 0, 48, 48));
      await w.setHitArea(const Rect.fromLTWH(250, 0, 48, 48));
      expect(calls.where((c) => c.method == 'areaClicavel'), hasLength(1));
      expect(calls.last.arguments, {
        'x': 250.0,
        'y': 0.0,
        'largura': 48.0,
        'altura': 48.0,
      });

      // Voltar ao app desfixa antes.
      await w.exit();
      expect(w.isPinned, isFalse);
      expect(w.isFloating, isFalse);
      expect(calls.map((c) => c.method).skip(calls.length - 2), [
        'fixar',
        'flutuar',
      ]);
      w.dispose();
    },
  );

  test('Android: fixa por janelinha sobreposta e pede a permissão', () async {
    const channel = MethodChannel('tdah/janela-teste-5');
    final calls = <MethodCall>[];
    Object? answer = 'permissao';
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'fixar' ? answer : null;
    });
    final w = FloatingWindow(channel: channel, android: true, desktop: false);
    expect(w.canPin, isTrue);
    // Sem a permissão: o app abre o ajuste e não fica fixado.
    expect(
      await w.pin(label: 'Foco', clock: '25:00'),
      PinResult.needsPermission,
    );
    expect(w.isPinned, isFalse);

    answer = true;
    expect(
      await w.pin(background: 1, foreground: 2, label: 'Foco', clock: '25:00'),
      PinResult.ok,
    );
    expect(w.isPinned, isTrue);
    expect(calls.last.arguments, {
      'ligar': true,
      'cor': 1,
      'corTexto': 2,
      'rotulo': 'Foco',
      'relogio': '25:00',
    });

    // Tocaram em "Desfixar" na janelinha.
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('desfixou'),
      ),
      (_) {},
    );
    expect(w.isPinned, isFalse);
    w.dispose();
  });
}
