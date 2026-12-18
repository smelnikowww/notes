import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app/app_controller.dart';
import 'core/app/notes_service.dart';
import 'core/editor/draft_store.dart';
import 'core/security/pin_service.dart';
import 'ui/notes_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final Directory supportDir = await getApplicationSupportDirectory();
  final appDataDir = Directory('${supportDir.path}/notes_data');
  await appDataDir.create(recursive: true);
  final service = await NotesService.open(appDataDir: appDataDir);
  final controller = AppController(
    service: service,
    pinService: PinService(settingsStore: service.settingsStore),
    drafts: DraftStore(service.draftsDir),
  );
  runApp(NotesApp(controller: controller));
}
