import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart';
import 'package:window_manager/window_manager.dart';

import 'sip/sip_engine.dart';
import 'state/app_scope.dart';
import 'state/app_state.dart';
import 'state/desktop.dart';
import 'state/store.dart';
import 'state/window_size.dart';
import 'state/paths.dart';
import 'theme/glass.dart';
import 'ui/shell.dart';

/// Appends an error to %LOCALAPPDATA%\\VOXPHONE\\error.log (kept small). Never logs account data.
void _logError(String text) {
  try {
    final base = appDataDir();
    if (base == null) return;
    final dir = Directory(base)..createSync(recursive: true);
    final f = File('${dir.path}${Platform.pathSeparator}error.log');
    if (f.existsSync() && f.lengthSync() > 200000) f.writeAsStringSync('');
    f.writeAsStringSync('${DateTime.now().toIso8601String()}\n$text\n\n', mode: FileMode.append);
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // A screen that fails to draw shows its error text instead of a blank grey box, and the error is logged.
  FlutterError.onError = (d) {
    FlutterError.presentError(d);
    _logError('${d.exceptionAsString()}\n${d.stack}');
  };
  PlatformDispatcher.instance.onError = (e, st) {
    _logError('$e\n$st');
    return true;
  };
  ErrorWidget.builder = (d) => Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xFF3B1F24),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              'Display error:\n${d.exceptionAsString()}',
              maxLines: 14,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 11, decoration: TextDecoration.none, fontWeight: FontWeight.normal),
            ),
          ),
        ),
      );

  // Frosted window material. If the OS does not support it the app still looks right
  // because the gradient background is drawn by Flutter itself.
  if (Platform.isWindows) try {
    await Window.initialize();
    await Window.setEffect(effect: WindowEffect.acrylic, color: const Color(0x22000000), dark: true);
  } catch (_) {}

  await windowManager.ensureInitialized();
  final store = await Store.open();
  final preset = WindowPresets.byId(store.sizeId);
  final options = WindowOptions(
    size: preset.size,
    minimumSize: WindowPresets.compact.size,
    center: true,
    title: 'VOXPHONE',
    titleBarStyle: TitleBarStyle.hidden,
    backgroundColor: Colors.transparent,
  );
  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  const mock = bool.fromEnvironment('MOCK');
  final SipEngine engine = mock ? MockSipEngine() : NativeSipEngine();
  final state = AppState(engine, store);
  runApp(VoxPhoneApp(state: state));
  state.start().then((_) async {
    // tray icon, hide-on-close and call alerts; the phone works without them if this fails
    try {
      await DesktopIntegration(state).init();
    } catch (e, st) {
      _logError('desktop integration: $e\n$st');
    }
  });
}

final Map<String, ThemeData> _themeCache = {};
ThemeData _themeFor(VoxStyle s) => _themeCache.putIfAbsent(s.id, () => buildTheme(s));

class VoxPhoneApp extends StatelessWidget {
  const VoxPhoneApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => AppScope(
        state: state,
        child: MaterialApp(
          title: 'VOXPHONE',
          debugShowCheckedModeBanner: false,
          theme: _themeFor(state.style),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(WindowPresets.byId(state.sizeId).textScale)),
            child: child ?? const SizedBox.shrink(),
          ),
          home: const GlassBackground(child: Shell()),
        ),
      ),
    );
  }
}
