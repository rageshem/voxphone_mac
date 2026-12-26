import 'paths.dart';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

class RingtoneOption {
  const RingtoneOption(this.id, this.label, this.note);
  final String id;
  final String label;
  final String note;
}

class _Note {
  const _Note(this.at, this.freq, this.dur,
      {this.partials = const [
        [1.0, 1.0]
      ],
      this.decay = 0,
      this.attack = 0.006,
      this.trem = 0,
      this.amp = 1.0});
  final double at; // start, seconds
  final double freq;
  final double dur; // length, seconds
  final List<List<double>> partials; // [multiple of freq, level]
  final double decay; // 0 = steady, larger = dies away faster
  final double attack;
  final double trem; // amplitude flutter in Hz (traditional bell), 0 = none
  final double amp;
}

/// Built-in ringtones. They are synthesised here as small WAV files (no third-party audio is bundled)
/// and written once to the user's local app-data folder; the native plugin loops the file.
class Ringtones {
  static const options = [
    RingtoneOption('classic', 'Classic', 'Traditional office telephone'),
    RingtoneOption('executive', 'Executive', 'Two calm rising notes'),
    RingtoneOption('crystal', 'Crystal', 'Bright bell arpeggio'),
    RingtoneOption('marimba', 'Marimba', 'Warm, soft and friendly'),
    RingtoneOption('reception', 'Reception', 'Gentle two-note chime'),
    RingtoneOption('pulse', 'Digital pulse', 'Clean modern beeps'),
  ];

  // Names used by earlier versions keep working.
  static const _legacy = {'chime': 'crystal', 'digital': 'pulse', 'office': 'executive'};

  /// 'off', 'custom' or the id of a built-in tone; anything unknown becomes the default.
  static String canonical(String id) {
    if (id == 'off' || id == 'custom') return id;
    final m = _legacy[id] ?? id;
    return options.any((o) => o.id == m) ? m : 'classic';
  }

  static const _rate = 22050;

  static Future<String> pathFor(String id) async {
    var safe = canonical(id);
    if (safe == 'off' || safe == 'custom') safe = 'classic';
    final sep = Platform.pathSeparator;
    final base = appDataDir() ?? '${Directory.systemTemp.path}${sep}VOXPHONE';
    final dir = Directory('$base${sep}ringtones');
    await dir.create(recursive: true);
    final f = File('${dir.path}$sep$safe-v2.wav');
    if (!await f.exists()) await f.writeAsBytes(_wav(safe), flush: true);
    return f.path;
  }

  static const _bell = [
    [1.0, 1.0],
    [2.0, 0.25],
    [3.0, 0.08]
  ];

  static Uint8List _wav(String id) {
    final notes = <_Note>[];
    double len;
    switch (id) {
      case 'executive': // E5 -> B5, twice
        len = 3.6;
        for (final b in const [0.0, 1.7]) {
          notes.add(_Note(b, 659.25, 1.5, partials: _bell, decay: 4));
          notes.add(_Note(b + 0.3, 987.77, 1.5, partials: _bell, decay: 4));
        }
        break;
      case 'crystal': // C6 E6 G6 C7 with a glassy overtone
        len = 3.8;
        const fc = [1046.5, 1318.5, 1567.98, 2093.0];
        for (var i = 0; i < fc.length; i++) {
          notes.add(_Note(i * 0.16, fc[i], 1.6, partials: const [
            [1.0, 1.0],
            [2.76, 0.2]
          ], decay: 4.5));
        }
        break;
      case 'marimba': // soft wooden notes
        len = 3.2;
        const fm = [783.99, 659.25, 783.99, 1046.5];
        for (final b in const [0.0, 1.5]) {
          for (var i = 0; i < fm.length; i++) {
            notes.add(_Note(b + i * 0.2, fm[i], 0.6, partials: const [
              [1.0, 1.0],
              [4.0, 0.3]
            ], decay: 9));
          }
        }
        break;
      case 'reception': // E5 then C5, like a doorbell
        len = 3.4;
        notes.add(_Note(0, 659.25, 1.9, partials: _bell, decay: 2.8));
        notes.add(_Note(0.55, 523.25, 1.9, partials: _bell, decay: 2.8));
        break;
      case 'pulse': // three beeps and a longer rising one
        len = 3.0;
        for (final b in const [0.0, 1.5]) {
          for (var i = 0; i < 3; i++) {
            notes.add(_Note(b + i * 0.18, 1200, 0.09, attack: 0.01, amp: 0.8));
          }
          notes.add(_Note(b + 0.66, 1600, 0.22, attack: 0.01, amp: 0.8));
        }
        break;
      default: // classic: two bursts of the familiar two-tone bell
        len = 4.0;
        for (final b in const [0.0, 1.1]) {
          notes.add(_Note(b, 440, 0.9, trem: 20));
          notes.add(_Note(b, 480, 0.9, trem: 20));
        }
    }

    final n = (len * _rate).round();
    final mix = List<double>.filled(n, 0.0);
    for (final nt in notes) {
      final start = (nt.at * _rate).round();
      final cnt = (nt.dur * _rate).round();
      final rel = math.max(1.0, math.min(0.02 * _rate, cnt / 4)); // short fade-out: no click at the end
      for (var i = 0; i < cnt && start + i < n; i++) {
        final t = i / _rate;
        var v = 0.0;
        for (final p in nt.partials) {
          v += p[1] * math.sin(2 * math.pi * nt.freq * p[0] * t);
        }
        var env = nt.decay > 0 ? math.exp(-nt.decay * t) : 1.0;
        env *= math.min(1.0, t / nt.attack);
        env *= math.min(1.0, (cnt - 1 - i) / rel);
        if (nt.trem > 0) env *= 0.25 + 0.75 * (0.5 + 0.5 * math.sin(2 * math.pi * nt.trem * t));
        mix[start + i] += v * env * nt.amp;
      }
    }
    var peak = 0.0;
    for (final x in mix) {
      peak = math.max(peak, x.abs());
    }
    final gain = peak > 0 ? 0.7 / peak : 0.0; // every tone has the same loudness

    final data = ByteData(44 + n * 2);
    void str(int o, String t) {
      for (var i = 0; i < t.length; i++) {
        data.setUint8(o + i, t.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    data.setUint32(4, 36 + n * 2, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); // PCM
    data.setUint16(22, 1, Endian.little); // mono
    data.setUint32(24, _rate, Endian.little);
    data.setUint32(28, _rate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    str(36, 'data');
    data.setUint32(40, n * 2, Endian.little);
    for (var i = 0; i < n; i++) {
      data.setInt16(44 + i * 2, ((mix[i] * gain).clamp(-1.0, 1.0) * 32767).round(), Endian.little);
    }
    return data.buffer.asUint8List();
  }
}
