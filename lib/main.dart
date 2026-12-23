import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import 'app.dart';
import 'core/constants/app_constants.dart';
import 'core/state/app_controller.dart';
import 'core/storage/local_paths.dart';
import 'core/storage/local_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Configure desktop window framing on Windows and Linux.
  if (Platform.isWindows || Platform.isLinux) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(1160, 760),
      minimumSize: Size(760, 560),
      center: true,
      title: AppConstants.appName,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  final paths = await LocalPaths.initDefault();
  final repository = LocalRepository(paths);
  final controller = AppController(repository);
  await controller.init();

  runApp(
    ChangeNotifierProvider.value(
      value: controller,
      child: const ArgonScannerApp(),
    ),
  );
}
