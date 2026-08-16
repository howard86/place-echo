import 'package:flutter/material.dart';

import 'core/app_state.dart';
import 'core/local_backend.dart';
import 'core/widgets.dart';
import 'shell.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final backend = await LocalBackend.open();
    final state = AppState(backend);
    await state.refresh();
    runApp(PlaceEchoApp(state: state));
  } on Object catch (error) {
    // Should not happen on any supported platform (native storage opens via
    // path_provider; web keeps its store in memory), but if it ever does,
    // say so instead of leaving a blank page — see docs/KNOWN_LIMITATIONS.md.
    runApp(BackendUnavailableApp(error: error));
  }
}

/// Shown when the backend cannot be opened at all, so the failure is legible
/// rather than a white screen.
class BackendUnavailableApp extends StatelessWidget {
  const BackendUnavailableApp({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '地方記憶地圖',
      debugShowCheckedModeBanner: false,
      theme: wallTheme(),
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.storage_outlined,
                    size: 40,
                    color: wallScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  const Text('無法開啟本機資料儲存', style: WallText.sectionTitle),
                  const SizedBox(height: 12),
                  const Text(
                    '資料儲存初始化失敗，請重新整理頁面或重新啟動應用程式後再試一次。',
                    textAlign: TextAlign.center,
                    style: WallText.body,
                  ),
                  const SizedBox(height: 16),
                  Panel(child: Text('$error', style: WallText.secondary)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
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
        theme: wallTheme(),
        home: const AppShell(),
      ),
    );
  }
}
