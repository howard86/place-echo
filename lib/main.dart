import 'package:flutter/material.dart';

import 'core/app_state.dart';
import 'core/local_backend.dart';
import 'shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final backend = await LocalBackend.open();
  final state = AppState(backend);
  await state.refresh();
  runApp(PlaceEchoApp(state: state));
}

class PlaceEchoApp extends StatelessWidget {
  const PlaceEchoApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      notifier: state,
      child: MaterialApp(
        title: '地方記憶地圖',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7A5C3E)),
          useMaterial3: true,
        ),
        home: const AppShell(),
      ),
    );
  }
}
