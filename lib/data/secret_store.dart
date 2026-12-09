import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Cofre do sistema para segredos pequenos (chave do banco, frase da
/// sincronização, senha da nuvem).
///
/// - Android: Android Keystore;
/// - Windows: arquivo protegido pelo DPAPI (só a conta do Windows abre);
/// - Linux: Secret Service (KWallet ou GNOME Keyring), via libsecret.
///
/// `read` devolve nulo quando o segredo não existe e lança erro quando o
/// cofre não pode ser usado agora (ex.: chaveiro trancado no Linux). Quem
/// usa precisa tratar os dois casos de forma diferente: nunca criar uma
/// chave nova só porque a leitura falhou.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SystemSecretStore implements SecretStore {
  SystemSecretStore()
    : _storage = const FlutterSecureStorage(
        aOptions: AndroidOptions(),
        lOptions: LinuxOptions(),
        wOptions: WindowsOptions(),
      );

  final FlutterSecureStorage _storage;
  static const _prefix = 'tdah.';

  @override
  Future<String?> read(String key) => _storage.read(key: '$_prefix$key');

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: '$_prefix$key', value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: '$_prefix$key');
}

/// Cofre só na memória (testes).
class MemorySecretStore implements SecretStore {
  final Map<String, String> values = {};

  /// Simula cofre indisponível (chaveiro trancado).
  bool broken = false;

  void _check() {
    if (broken) throw StateError('cofre indisponível');
  }

  @override
  Future<String?> read(String key) async {
    _check();
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    _check();
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _check();
    values.remove(key);
  }
}
