import 'dart:io';

/// The folder where VOXPHONE keeps its logs and generated ringtones: %LOCALAPPDATA%\\VOXPHONE on Windows,
/// ~/Library/Application Support/VOXPHONE on macOS. Null when it cannot be determined.
String? appDataDir() {
  if (Platform.isMacOS) {
    final home = Platform.environment['HOME'];
    return home == null ? null : '$home/Library/Application Support/VOXPHONE';
  }
  final base = Platform.environment['LOCALAPPDATA'];
  return base == null ? null : '$base${Platform.pathSeparator}VOXPHONE';
}
