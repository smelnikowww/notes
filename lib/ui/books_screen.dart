import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../core/books/book_models.dart';
import '../core/state/book_meta.dart';
import '../core/state/workspace.dart';
import 'file_actions.dart';
import 'reader_screen.dart';

class BooksScreen extends StatefulWidget {
  const BooksScreen({
    super.key,
    required this.controller,
    required this.fileActions,
  });

  final AppController controller;
  final FileActions fileActions;

  @override
  State<BooksScreen> createState() => _BooksScreenState();
}

class _BooksScreenState extends State<BooksScreen> {
  bool _busy = false;

  AppController get controller => widget.controller;

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _importBook() async {
    final path = await widget.fileActions.pickFileToImport();
    if (path == null || path.isEmpty) return;
    setState(() => _busy = true);
    try {
      await controller.importBook(File(path));
    } on BookParseException catch (error) {
      _showMessage(error.message);
    } on WorkspaceException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      _showMessage('Не удалось добавить книгу: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openBook(BookMeta book) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(controller: controller, meta: book),
      ),
    );
  }

  Future<void> _deleteBook(BookMeta book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить книгу?'),
        content: Text(
          'Книга «${book.title}» будет удалена вместе с обложкой и прогрессом чтения.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB3261E),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await controller.removeBook(book.id);
    } catch (error) {
      _showMessage('Не удалось удалить книгу: $error');
    }
  }

  Future<void> _resetProgress(BookMeta book) async {
    try {
      await controller.resetBookProgress(book.id);
      _showMessage('Прогресс чтения сброшен');
    } catch (error) {
      _showMessage('Не удалось сбросить прогресс: $error');
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes Б';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} КБ';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Книги'),
        actions: [
          IconButton(
            tooltip: 'Добавить книгу',
            icon: const Icon(Icons.add),
            onPressed: _busy ? null : _importBook,
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final books = controller.books;
          if (_busy) {
            return const Center(child: CircularProgressIndicator());
          }
          if (books.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.menu_book_outlined,
                      size: 56,
                      color: Color(0xFF999999),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Книг пока нет',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Добавьте книгу в формате FB2, FB2.ZIP или EPUB',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF777777)),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _busy ? null : _importBook,
                      icon: const Icon(Icons.add),
                      label: const Text('Добавить книгу'),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: books.length,
            separatorBuilder: (_, _) => const Divider(height: 1, indent: 88),
            itemBuilder: (context, index) {
              final book = books[index];
              final percent = (book.progress.percent * 100)
                  .clamp(0, 100)
                  .toStringAsFixed(0);
              return ListTile(
                contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                leading: _BookCover(controller: controller, book: book),
                title: Text(
                  book.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 2),
                    Text(
                      book.author.isEmpty ? 'Автор не указан' : book.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: book.progress.percent.clamp(0.0, 1.0),
                              minHeight: 5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$percent%',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF666666),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${book.format.toUpperCase()} · ${_formatSize(book.size)}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF999999),
                      ),
                    ),
                  ],
                ),
                onTap: () => _openBook(book),
                trailing: PopupMenuButton<String>(
                  tooltip: 'Действия с книгой',
                  onSelected: (value) {
                    if (value == 'reset') {
                      _resetProgress(book);
                    } else if (value == 'delete') {
                      _deleteBook(book);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'reset', child: Text('Начать заново')),
                    PopupMenuItem(value: 'delete', child: Text('Удалить')),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _BookCover extends StatefulWidget {
  const _BookCover({required this.controller, required this.book});

  final AppController controller;
  final BookMeta book;

  @override
  State<_BookCover> createState() => _BookCoverState();
}

class _BookCoverState extends State<_BookCover> {
  late Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant _BookCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book.id != widget.book.id ||
        oldWidget.book.coverExt != widget.book.coverExt) {
      _future = _load();
    }
  }

  Future<Uint8List?> _load() async {
    final file = await widget.controller.workspace.coverFileFor(widget.book);
    if (file == null || !await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 56,
      height: 76,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: FutureBuilder<Uint8List?>(
          future: _future,
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            if (bytes != null && bytes.isNotEmpty) {
              return Image.memory(
                bytes,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => Container(
                  color: const Color(0xFFE8EBEF),
                  child: const Icon(
                    Icons.menu_book_outlined,
                    color: Color(0xFF8A8A8A),
                  ),
                ),
              );
            }
            return Container(
              color: const Color(0xFFE8EBEF),
              child: const Icon(
                Icons.menu_book_outlined,
                color: Color(0xFF8A8A8A),
              ),
            );
          },
        ),
      ),
    );
  }
}
