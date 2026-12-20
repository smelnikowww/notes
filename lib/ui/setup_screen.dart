import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import 'archive_tool_screen.dart';
import 'file_actions.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _repoController = TextEditingController();
  final _branchController = TextEditingController(text: 'main');
  final _tokenController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordRepeatController = TextEditingController();
  final _pinController = TextEditingController();
  final _pinRepeatController = TextEditingController();
  bool _obscureToken = true;
  bool _obscurePassword = true;

  @override
  void dispose() {
    _repoController.dispose();
    _branchController.dispose();
    _tokenController.dispose();
    _passwordController.dispose();
    _passwordRepeatController.dispose();
    _pinController.dispose();
    _pinRepeatController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final ok = await widget.controller.setup(
      repoUrl: _repoController.text,
      branch: _branchController.text,
      token: _tokenController.text,
      password: _passwordController.text,
      pin: _pinController.text,
    );
    if (!ok && mounted) {
      setState(() {});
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
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const Text(
                'Первый запуск',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'Укажите приватный Git-репозиторий, пароль архива и PIN для входа в приложение.',
                style: TextStyle(color: Color(0xFF666666)),
              ),
              const SizedBox(height: 24),
              const _SectionTitle('Git'),
              TextFormField(
                controller: _repoController,
                decoration: const InputDecoration(
                  labelText: 'URL репозитория',
                  hintText: 'https://github.com/user/notes-personal.git',
                ),
                keyboardType: TextInputType.url,
                autocorrect: false,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Укажите URL репозитория';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _branchController,
                decoration: const InputDecoration(labelText: 'Ветка'),
                autocorrect: false,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Укажите ветку (по умолчанию main)';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _tokenController,
                obscureText: _obscureToken,
                decoration: InputDecoration(
                  labelText: 'PAT (токен GitHub)',
                  helperText:
                      'Fine-grained token с доступом Contents: Read and write',
                  suffixIcon: IconButton(
                    tooltip: 'Показать или скрыть',
                    icon: Icon(
                      _obscureToken ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () =>
                        setState(() => _obscureToken = !_obscureToken),
                  ),
                ),
                autocorrect: false,
                enableSuggestions: false,
              ),
              const SizedBox(height: 24),
              const _SectionTitle('Шифрование архива'),
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  labelText: 'Пароль архива Заметки.7z',
                  helperText:
                      'Этим же паролем архив открывается в любом 7z-клиенте',
                  suffixIcon: IconButton(
                    tooltip: 'Показать или скрыть',
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility
                          : Icons.visibility_off,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
                autocorrect: false,
                enableSuggestions: false,
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Введите пароль архива';
                  }
                  if (value.length < 12) {
                    return 'Слишком короткий пароль: минимум 12 символов';
                  }
                  if (value.contains('\n') || value.contains('\r')) {
                    return 'Пароль не должен содержать перевод строки';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _passwordRepeatController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Повторите пароль архива',
                ),
                autocorrect: false,
                enableSuggestions: false,
                validator: (value) {
                  if (value != _passwordController.text) {
                    return 'Пароли не совпадают';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 24),
              const _SectionTitle('Вход в приложение'),
              TextFormField(
                controller: _pinController,
                obscureText: true,
                maxLength: 4,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'PIN (4 цифры)',
                  counterText: '',
                ),
                validator: (value) {
                  if (value == null || !RegExp(r'^\d{4}$').hasMatch(value)) {
                    return 'PIN должен состоять из 4 цифр';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _pinRepeatController,
                obscureText: true,
                maxLength: 4,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Повторите PIN',
                  counterText: '',
                ),
                validator: (value) {
                  if (value != _pinController.text) {
                    return 'PIN не совпадает';
                  }
                  return null;
                },
              ),
              if (controller.lastError != null) ...[
                const SizedBox(height: 16),
                _ErrorCard(message: controller.lastError!),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: controller.busy ? null : _submit,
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
                    : const Text('Подключиться'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: Color(0xFF555555),
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFEBE8),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(message, style: const TextStyle(color: Color(0xFF9B2C1F))),
    );
  }
}
