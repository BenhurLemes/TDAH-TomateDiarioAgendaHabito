import 'package:material_ui/material_ui.dart';

import '../../data/local_database.dart';
import '../../data/sync_crypto.dart';
import '../../ui/app_theme.dart';
import 'sync_controller.dart';

/// Cartão "Criptografia" nos Ajustes: frase da sincronização e situação do
/// banco deste aparelho.
class EncryptionCard extends StatelessWidget {
  const EncryptionCard({super.key, required this.controller});

  final SyncController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final localOn = c.local?.status != LocalEncryption.noVault;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                c.hasPhrase ? Icons.lock_outline : Icons.lock_open_outlined,
                color: c.hasPhrase ? null : theme.colorScheme.error,
              ),
              title: const Text('Frase de criptografia'),
              subtitle: Text(
                c.vaultError
                    ? 'O cofre do sistema não respondeu. No Linux, confira se '
                          'o KWallet ou o GNOME Keyring está destravado.'
                    : c.hasPhrase
                    ? 'Criada. Tudo o que vai para a nuvem ou para a pasta '
                          'sai daqui criptografado (diário, tasks, quadros e '
                          'anexos).'
                    : 'Crie uma frase para sincronizar. Sem ela nada sai '
                          'deste aparelho.',
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                localOn ? Icons.phonelink_lock : Icons.warning_amber_outlined,
                color: localOn ? null : theme.colorScheme.error,
              ),
              title: const Text('Dados neste aparelho'),
              subtitle: Text(
                localOn
                    ? 'Banco criptografado. A chave fica no cofre do sistema '
                          'e o app abre sozinho.'
                    : 'Ainda sem criptografia: o cofre do sistema não '
                          'respondeu. O app tenta de novo ao abrir.',
              ),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PhrasePage(controller: controller),
                ),
              ),
              icon: const Icon(Icons.key),
              label: Text(c.hasPhrase ? 'Trocar frase' : 'Criar frase'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Criar ou trocar a frase de criptografia.
class PhrasePage extends StatefulWidget {
  const PhrasePage({super.key, required this.controller});

  final SyncController controller;

  @override
  State<PhrasePage> createState() => _PhrasePageState();
}

class _PhrasePageState extends State<PhrasePage> {
  final _phrase = TextEditingController();
  final _again = TextEditingController();
  bool _show = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phrase.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final phrase = _phrase.text;
    if (phrase.length < SyncCipher.minPhraseLength) {
      setState(
        () => _error =
            'Use pelo menos ${SyncCipher.minPhraseLength} caracteres '
            '(uma frase comprida é melhor que uma senha difícil).',
      );
      return;
    }
    if (phrase != _again.text) {
      setState(() => _error = 'As duas frases não são iguais.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.setPhrase(phrase);
      if (mounted) Navigator.of(context).pop();
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error =
              'Não consegui guardar a frase no cofre do sistema. No Linux, '
              'confira se o KWallet ou o GNOME Keyring está destravado.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final changing = widget.controller.hasPhrase;
    return Scaffold(
      appBar: AppBar(title: Text(changing ? 'Trocar frase' : 'Criar frase')),
      body: ListView(
        padding: const EdgeInsets.all(Space.lg),
        children: [
          Text(
            'Use a mesma frase em todos os aparelhos (celular, Windows e '
            'Linux). Ela fica guardada no cofre do sistema e você só digita '
            'uma vez em cada aparelho.\n\n'
            'Nem o Supabase nem quem abrir a pasta do Syncthing consegue ler '
            'seus dados sem ela.\n\n'
            'Se esquecer a frase, seus dados continuam nos aparelhos. Crie '
            'uma frase nova em todos eles e a nuvem é regravada.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (changing) ...[
            const SizedBox(height: Space.md),
            Text(
              'Ao trocar, troque também nos outros aparelhos: até lá eles não '
              'conseguem ler o que sair deste.',
              style: theme.textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: Space.lg),
          TextField(
            controller: _phrase,
            obscureText: !_show,
            enabled: !_busy,
            autofillHints: const [AutofillHints.newPassword],
            decoration: InputDecoration(
              labelText: 'Frase',
              hintText: 'ex.: tomate azul dança no quintal',
              suffixIcon: IconButton(
                tooltip: _show ? 'Esconder' : 'Mostrar',
                onPressed: () => setState(() => _show = !_show),
                icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
              ),
            ),
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _again,
            obscureText: !_show,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Repita a frase'),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: Space.md),
            Text(
              _error!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: Space.lg),
          FilledButton.icon(
            onPressed: _busy ? null : _save,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.lock_outline),
            label: Text(_busy ? 'Calculando a chave…' : 'Salvar frase'),
          ),
        ],
      ),
    );
  }
}

/// Tela que aparece ao abrir o app quando o banco está criptografado e a
/// chave não está no cofre: destrava com a frase, tenta o cofre de novo ou
/// começa do zero (guardando o banco antigo, nada é apagado).
class UnlockScreen extends StatefulWidget {
  const UnlockScreen({
    super.key,
    required this.local,
    required this.locked,
    required this.onDone,
  });

  final LocalDatabase local;
  final DatabaseLockedException locked;

  /// Chamado para tentar abrir o banco de novo.
  final VoidCallback onDone;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final _phrase = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.local.unlockWithPhrase(_phrase.text);
      widget.onDone();
    } on WrongPhraseException {
      setState(() => _error = 'Frase incorreta.');
    } on Object {
      setState(
        () => _error = 'Não consegui guardar a chave no cofre do sistema.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startOver() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Começar com o app vazio?'),
        content: const Text(
          'O banco trancado fica guardado na mesma pasta (com "trancado" no '
          'nome), nada é apagado. Se você sincroniza, entre na nuvem ou '
          'escolha a pasta e crie a mesma frase: os dados voltam dos outros '
          'aparelhos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Começar vazio'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.local.setAsideLocked();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = widget.locked;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(Space.xl),
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 48,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: Space.lg),
                Text(
                  'Seus dados estão trancados',
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: Space.md),
                Text(
                  l.vaultError
                      ? 'O cofre do sistema não respondeu (no Linux: KWallet '
                            'ou GNOME Keyring trancado). Destrave e toque em '
                            'Tentar de novo, ou use a frase de criptografia.'
                      : 'A chave do banco sumiu do cofre do sistema. Digite a '
                            'frase de criptografia para destravar.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (l.canRecover) ...[
                  const SizedBox(height: Space.lg),
                  TextField(
                    controller: _phrase,
                    obscureText: true,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Frase de criptografia',
                    ),
                    onSubmitted: (_) => _unlock(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: Space.sm),
                    Text(
                      _error!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: Space.md),
                  FilledButton(
                    onPressed: _busy ? null : _unlock,
                    child: Text(_busy ? 'Conferindo…' : 'Destravar'),
                  ),
                ],
                const SizedBox(height: Space.sm),
                OutlinedButton(
                  onPressed: _busy ? null : widget.onDone,
                  child: const Text('Tentar de novo'),
                ),
                const SizedBox(height: Space.sm),
                TextButton(
                  onPressed: _busy ? null : _startOver,
                  child: const Text('Começar com o app vazio'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
