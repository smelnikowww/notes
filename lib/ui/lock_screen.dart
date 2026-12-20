import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import 'archive_tool_screen.dart';
import 'file_actions.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _pinController = TextEditingController();
  final _passwordController = TextEditingController();
  final _tokenController = TextEditingController();
  bool _obscurePassword = true;

  @override
  void dispose() {
    _pinController.dispose();
    _passwordController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final controller = widget.controller;
    final ok = await controller.unlock(
      pin: _pinController.text,
      archivePassword: controller.fallbackRequired
          ? _passwordController.text
          : null,
      gitToken: controller.fallbackRequired ? _tokenController.text : null,
    );
    if (ok && mounted) {
      _pinController.clear();
      _passwordController.clear();
      _tokenController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Заметки'),
        actions: [
          IconButton(
            tooltip: '7z-архивы',
            icon: const Icon(Icons.archive_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ArchiveToolScreen(
                    controller: controller,
                    fileActions: const PlatformFileActions(),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(
                    Icons.lock_outline,
                    size: 48,
                    color: Color(0xFFD94F3D),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Заметки',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Введите PIN, чтобы открыть заметки',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF666666)),
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _pinController,
                    obscureText: true,
                    maxLength: 4,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 24, letterSpacing: 12),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      counterText: '',
                      hintText: '••••',
                    ),
                    onSubmitted: (_) => _unlock(),
                  ),
                  if (controller.fallbackRequired) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF6E5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Системное хранилище секретов недоступно. Введите пароль архива и PAT — они будут использованы только в этой сессии.\n'
                        'Linux: установите и запустите keyring (gnome-keyring, libsecret-1-0).',
                        style: TextStyle(
                          color: Color(0xFF7A5200),
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      decoration: InputDecoration(
                        labelText: 'Пароль архива',
                        suffixIcon: IconButton(
                          tooltip: 'Показать или скрыть',
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _tokenController,
                      decoration: const InputDecoration(
                        labelText: 'PAT (токен GitHub)',
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                  ],
                  if (controller.lastError != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFEBE8),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        controller.lastError!,
                        style: const TextStyle(color: Color(0xFF9B2C1F)),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: controller.busy ? null : _unlock,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: controller.busy
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Открыть'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
