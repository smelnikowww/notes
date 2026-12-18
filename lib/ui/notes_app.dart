import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import 'file_actions.dart';
import 'home_screen.dart';
import 'lock_screen.dart';
import 'setup_screen.dart';
import 'theme.dart';

class NotesApp extends StatefulWidget {
  const NotesApp({
    super.key,
    required this.controller,
    this.fileActions = const PlatformFileActions(),
  });

  final AppController controller;
  final FileActions fileActions;

  @override
  State<NotesApp> createState() => _NotesAppState();
}

class _NotesAppState extends State<NotesApp> {
  @override
  void initState() {
    super.initState();
    widget.controller.bootstrap();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Заметки',
      debugShowCheckedModeBanner: false,
      theme: NotesTheme.light(),
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          switch (widget.controller.phase) {
            case AppPhase.loading:
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            case AppPhase.setup:
              return SetupScreen(controller: widget.controller);
            case AppPhase.locked:
              return LockScreen(controller: widget.controller);
            case AppPhase.unlocked:
              return HomeScreen(
                controller: widget.controller,
                fileActions: widget.fileActions,
              );
          }
        },
      ),
    );
  }
}
