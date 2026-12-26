import 'dart:async';
import 'dart:io' show Platform, exit;

import 'package:local_notifier/local_notifier.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'app_state.dart';

/// Windows desktop behaviour: a tray icon, closing the window keeps VOXPHONE running (so calls can still arrive),
/// and a Windows alert for incoming and missed calls while the window is hidden or in the background.
/// Everything here is best effort: if a part is not available the phone itself keeps working.
class DesktopIntegration with WindowListener, TrayListener {
  DesktopIntegration(this.app);
  final AppState app;
  bool _quitting = false;
  bool _hintShown = false;
  String _tip = '';
  // Set when an incoming call opened the window from the tray (or from minimized): it goes back there when the
  // call is over, as a desk phone would. Opening VOXPHONE yourself (tray icon, alert) clears it.
  String? _restoreTo; // 'hidden' | 'minimized'
  Timer? _restoreTimer;

  Future<void> init() async {
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    try {
      await localNotifier.setup(appName: 'VOXPHONE', shortcutPolicy: ShortcutPolicy.requireCreate);
    } catch (_) {}
    try {
      await trayManager.setIcon(Platform.isMacOS ? 'assets/logo_mark.png' : 'assets/app_icon.ico');
      trayManager.addListener(this);
      await _menu();
    } catch (_) {}
    app.onNotify = _notify;
    app.addListener(_refresh);
    _refresh();
  }

  Future<void> _menu() async {
    await trayManager.setContextMenu(Menu(items: [
      MenuItem(key: 'show', label: 'Open VOXPHONE'),
      MenuItem(key: 'dnd', label: app.dnd ? 'Do not disturb: turn off' : 'Do not disturb: turn on'),
      MenuItem.separator(),
      MenuItem(key: 'quit', label: 'Quit VOXPHONE'),
    ]));
  }

  bool _lastDnd = false;
  void _refresh() {
    if (_restoreTo != null && app.calls.isEmpty && (_restoreTimer == null || !_restoreTimer!.isActive)) {
      final to = _restoreTo!;
      _restoreTimer = Timer(const Duration(seconds: 2), () async {
        if (_restoreTo == null || app.calls.isNotEmpty) return; // a new call arrived or the user took over
        _restoreTo = null;
        try {
          if (to == 'hidden') {
            await windowManager.hide();
          } else {
            await windowManager.minimize();
          }
        } catch (_) {}
      });
    }
    final a = app.activeAccount;
    final tip = a == null ? 'VOXPHONE' : 'VOXPHONE - ${a.user}${app.dnd ? ' (do not disturb)' : ''}';
    if (tip != _tip) {
      _tip = tip;
      trayManager.setToolTip(tip).catchError((_) {});
    }
    if (_lastDnd != app.dnd) {
      _lastDnd = app.dnd;
      _menu().catchError((_) {});
    }
  }

  Future<void> showWindow({bool manual = true}) async {
    if (manual) {
      _restoreTo = null;
      _restoreTimer?.cancel();
    }
    try {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {}
  }

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    _restoreTimer?.cancel();
    // Last resort: whatever is still holding on (SIP engine thread, plugin) must not keep the process alive, or
    // Windows and the installer would still see VOXPHONE as running.
    Timer(const Duration(seconds: 3), () => exit(0));
    try {
      await trayManager.destroy();
    } catch (_) {}
    try {
      await app.engine.dispose().timeout(const Duration(seconds: 2)); // hangs up and unregisters
    } catch (_) {}
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (_) {}
    exit(0);
  }

  Future<void> _notify(String title, String body, bool incoming) async {
    if (!app.alertsEnabled) return;
    try {
      final hidden = !await windowManager.isVisible() || await windowManager.isMinimized();
      final focused = !hidden && await windowManager.isFocused();
      if (focused) return; // the user is looking at the phone
      final n = LocalNotification(title: title, body: body, silent: true); // the ring tone is already playing
      n.onClick = () => showWindow();
      await n.show();
      // an incoming call brings the phone forward so it can be answered, and it goes back afterwards
      if (incoming && hidden) {
        _restoreTo = !await windowManager.isVisible() ? 'hidden' : 'minimized';
        await showWindow(manual: false);
      }
    } catch (_) {}
  }

  // ---- window
  @override
  void onWindowClose() async {
    if (_quitting) return;
    if (app.trayEnabled) {
      await windowManager.hide();
      if (!_hintShown) {
        _hintShown = true;
        try {
          final n = LocalNotification(title: 'VOXPHONE is still running', body: 'Calls will still ring. Use the tray icon to open or quit.', silent: true);
          await n.show();
        } catch (_) {}
      }
    } else {
      await quit();
    }
  }

  // ---- tray
  @override
  void onTrayIconMouseDown() => showWindow();  // manual: the user takes over

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem item) {
    switch (item.key) {
      case 'show':
        showWindow();
      case 'dnd':
        app.setDnd(!app.dnd);
      case 'quit':
        quit();
    }
  }
}
