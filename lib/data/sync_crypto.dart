import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'secret_store.dart';

/// Frase errada ou dado corrompido.
class WrongPhraseException implements Exception {
  const WrongPhraseException();
  @override
  String toString() => 'Frase de criptografia diferente.';
}

/// Criptografia ponta a ponta do que sai do aparelho (cópia da
/// sincronização e anexos), com uma frase que só o usuário sabe.
///
/// - chave: PBKDF2-HMAC-SHA256 da frase com um sal aleatório de 16 bytes
///   (cada aparelho tem o seu; o sal e o número de rodadas vão junto com o
///   dado, então qualquer aparelho com a mesma frase consegue abrir);
/// - cifra: AES-256-GCM (confere a integridade: frase errada ou arquivo
///   mexido dá [WrongPhraseException]);
/// - a frase fica no cofre do sistema ([SecretStore]) e as chaves já
///   calculadas ficam em cache no cofre (calcular de novo leva segundos).
///
/// O Supabase e a pasta do Syncthing só veem bytes embaralhados.
class SyncCipher {
  SyncCipher(this._store, {this.iterations = defaultIterations});

  final SecretStore _store;

  /// Rodadas do PBKDF2 para o sal deste aparelho (testes usam poucas).
  final int iterations;

  static const defaultIterations = 600000;
  static const minPhraseLength = 8;
  static const _phraseKey = 'sync.frase';
  static const _saltKey = 'sync.sal';
  static const _cacheKey = 'sync.chaves';

  /// Começo de um arquivo (anexo, chave do banco) criptografado.
  static final magic = ascii.encode('TDAHC1');

  static final _aes = AesGcm.with256bits();

  String? _phrase;
  bool _loaded = false;
  final Map<String, Uint8List> _keys = {};

  Future<void> _load() async {
    if (_loaded) return;
    _phrase = await _store.read(_phraseKey);
    final cache = await _store.read(_cacheKey);
    if (cache != null) {
      try {
        final map = jsonDecode(cache) as Map<String, dynamic>;
        map.forEach((k, v) => _keys[k] = base64Decode(v as String));
      } on Object {
        // Cache estragado: calcula de novo.
      }
    }
    _loaded = true;
  }

  /// Já tem frase neste aparelho.
  Future<bool> hasPhrase() async {
    await _load();
    return _phrase != null;
  }

  /// A frase salva (para a cópia de recuperação da chave do banco).
  Future<String?> phrase() async {
    await _load();
    return _phrase;
  }

  /// Guarda a frase (e troca o sal deste aparelho: o que for gravado daqui
  /// em diante usa a frase nova).
  Future<void> setPhrase(String phrase) async {
    if (phrase.length < minPhraseLength) {
      throw ArgumentError(
        'A frase precisa de pelo menos $minPhraseLength '
        'caracteres.',
      );
    }
    await _load();
    await _store.write(_phraseKey, phrase);
    await _store.write(_saltKey, base64Encode(_random(16)));
    await _store.delete(_cacheKey);
    _phrase = phrase;
    _keys.clear();
  }

  /// A frase confere com um dado já criptografado (ex.: arquivo de
  /// recuperação da chave do banco)?
  static Future<Uint8List> openWithPhrase(String phrase, Uint8List data) async {
    final h = _Header.parse(data);
    final key = await _derive(phrase, h.salt, h.iterations);
    return _decrypt(key, h, data);
  }

  Future<Uint8List> _ownSalt() async {
    final saved = await _store.read(_saltKey);
    if (saved != null) return base64Decode(saved);
    final salt = _random(16);
    await _store.write(_saltKey, base64Encode(salt));
    return salt;
  }

  Future<Uint8List> _keyFor(Uint8List salt, int rounds) async {
    await _load();
    final phrase = _phrase;
    if (phrase == null) throw StateError('sem frase');
    final id = '${base64Encode(salt)}:$rounds';
    final cached = _keys[id];
    if (cached != null) return cached;
    final key = await _derive(phrase, salt, rounds);
    _keys[id] = key;
    await _store.write(
      _cacheKey,
      jsonEncode({for (final e in _keys.entries) e.key: base64Encode(e.value)}),
    );
    return key;
  }

  static Future<Uint8List> _derive(String phrase, Uint8List salt, int rounds) =>
      Isolate.run(() async {
        final kdf = Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: rounds,
          bits: 256,
        );
        final key = await kdf.deriveKeyFromPassword(
          password: phrase,
          nonce: salt,
        );
        return Uint8List.fromList(await key.extractBytes());
      });

  /// Criptografa bytes: `TDAHC1` + rodadas (4 bytes) + sal (16) + nonce (12)
  /// + dado + etiqueta (16).
  Future<Uint8List> encryptBytes(List<int> plain) async {
    final salt = await _ownSalt();
    final key = await _keyFor(salt, iterations);
    return _encrypt(key, salt, iterations, plain);
  }

  static Future<Uint8List> encryptWithPhrase(
    String phrase,
    List<int> plain, {
    int rounds = defaultIterations,
  }) async {
    final salt = _random(16);
    return _encrypt(await _derive(phrase, salt, rounds), salt, rounds, plain);
  }

  static Future<Uint8List> _encrypt(
    Uint8List key,
    Uint8List salt,
    int rounds,
    List<int> plain,
  ) => Isolate.run(() async {
    final nonce = _random(12);
    final box = await _aes.encrypt(
      plain,
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: magic,
    );
    final out = BytesBuilder(copy: false)
      ..add(magic)
      ..add((ByteData(4)..setUint32(0, rounds)).buffer.asUint8List())
      ..add(salt)
      ..add(nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    return out.toBytes();
  });

  /// É um dado criptografado por este app?
  static bool isEncrypted(List<int> data) {
    if (data.length < _Header.size + 16) return false;
    for (var i = 0; i < magic.length; i++) {
      if (data[i] != magic[i]) return false;
    }
    return true;
  }

  /// Abre bytes criptografados. Lança [WrongPhraseException].
  Future<Uint8List> decryptBytes(Uint8List data) async {
    final h = _Header.parse(data);
    final key = await _keyFor(h.salt, h.iterations);
    return _decrypt(key, h, data);
  }

  static Future<Uint8List> _decrypt(Uint8List key, _Header h, Uint8List data) =>
      Isolate.run(() async {
        final body = data.sublist(_Header.size, data.length - 16);
        final mac = data.sublist(data.length - 16);
        try {
          final plain = await _aes.decrypt(
            SecretBox(body, nonce: h.nonce, mac: Mac(mac)),
            secretKey: SecretKey(key),
            aad: magic,
          );
          return Uint8List.fromList(plain);
        } on SecretBoxAuthenticationError {
          throw const WrongPhraseException();
        }
      });

  /// Texto da sincronização (JSON) → envelope JSON criptografado (gzip
  /// antes, para a cópia ficar menor).
  Future<String> encryptText(String text) async {
    final data = await encryptBytes(gzip.encode(utf8.encode(text)));
    return jsonEncode({
      'formato': envelopeFormat,
      'cifrado': base64Encode(data),
    });
  }

  /// Formato do envelope: versões antigas do app (formato 1) avisam
  /// "feito por uma versão mais nova" em vez de tentar ler.
  static const envelopeFormat = 2;

  /// O JSON é um envelope criptografado?
  static bool isEnvelope(Map<String, dynamic> json) =>
      json['cifrado'] is String;

  /// Abre o envelope e devolve o JSON de dentro. Lança [WrongPhraseException].
  Future<String> decryptEnvelope(Map<String, dynamic> json) async {
    final data = base64Decode(json['cifrado'] as String);
    if (!isEncrypted(data)) throw const FormatException('envelope');
    final plain = await decryptBytes(data);
    return utf8.decode(gzip.decode(plain));
  }

  static Uint8List _random(int n) {
    final r = Random.secure();
    return Uint8List.fromList([for (var i = 0; i < n; i++) r.nextInt(256)]);
  }

  /// Bytes aleatórios (chave do banco local).
  static Uint8List randomBytes(int n) => _random(n);
}

class _Header {
  _Header(this.iterations, this.salt, this.nonce);

  static const size = 6 + 4 + 16 + 12;

  final int iterations;
  final Uint8List salt;
  final Uint8List nonce;

  static _Header parse(Uint8List data) {
    if (!SyncCipher.isEncrypted(data)) {
      throw const FormatException('não criptografado');
    }
    final rounds = ByteData.sublistView(data, 6, 10).getUint32(0);
    if (rounds < 1 || rounds > 10000000) {
      throw const FormatException('rodadas');
    }
    return _Header(rounds, data.sublist(10, 26), data.sublist(26, 38));
  }
}
