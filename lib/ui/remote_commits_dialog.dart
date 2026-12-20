import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../core/sync/git_client.dart';
import '../core/sync/git_models.dart';

class RemoteCommitsDialog extends StatefulWidget {
  const RemoteCommitsDialog({super.key, required this.controller, this.loader});

  final AppController controller;
  final Future<List<GitCommit>> Function()? loader;

  @override
  State<RemoteCommitsDialog> createState() => _RemoteCommitsDialogState();
}

class _RemoteCommitsDialogState extends State<RemoteCommitsDialog> {
  List<GitCommit>? _commits;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final commits =
          await (widget.loader?.call() ??
              widget.controller.fetchRemoteCommits());
      if (!mounted) {
        return;
      }
      setState(() {
        _commits = commits;
        _loading = false;
      });
    } on GitException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = widget.controller.gitErrorMessage(error);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = 'Не удалось загрузить коммиты: $error';
        _loading = false;
      });
    }
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final branch = widget.controller.settings.branch;
    Widget content;
    if (_loading) {
      content = const SizedBox(
        height: 140,
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (_error != null) {
      content = SizedBox(
        height: 140,
        child: Center(
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF9B2C1F)),
          ),
        ),
      );
    } else if (_commits == null || _commits!.isEmpty) {
      content = const SizedBox(
        height: 120,
        child: Center(
          child: Text(
            'В ветке пока нет коммитов',
            style: TextStyle(color: Color(0xFF777777)),
          ),
        ),
      );
    } else {
      content = SizedBox(
        width: 560,
        height: 420,
        child: ListView.separated(
          itemCount: _commits!.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final commit = _commits![index];
            return ListTile(
              dense: true,
              leading: Text(
                commit.shortSha,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: Color(0xFF666666),
                ),
              ),
              title: Text(
                commit.subject.isEmpty ? '(без сообщения)' : commit.subject,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${_formatDate(commit.date)}'
                '${commit.author.isEmpty ? '' : ' · ${commit.author}'}',
                style: const TextStyle(fontSize: 12),
              ),
            );
          },
        ),
      );
    }
    return AlertDialog(
      title: Text('Последние коммиты в облаке ($branch)'),
      content: content,
      actions: [
        TextButton(
          onPressed: _loading ? null : _load,
          child: const Text('Обновить'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Закрыть'),
        ),
      ],
    );
  }
}
