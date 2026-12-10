// Writes the end card's jingle as a 3 s mono 16-bit WAV: a music box
// playing A, D, F sharp, A, D, one note as each letter of the app's name is
// typed, fading out over the last 0.7 s. Encode it for the app with:
//
//   dart run tool/end_card_jingle.dart jingle.wav
//   ffmpeg -i jingle.wav -c:a libopus -b:a 48k assets/audio/end_card.opus

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const rate = 48000;
const seconds = 3.0;

/// When each note starts, in seconds from the start of the card.
const onsets = [1.3, 1.5, 1.7, 1.9, 2.1];

/// A5, D6 and F sharp 6, in Hz.
const notes = [880.0, 1174.66, 1479.98];
const tune = [0, 1, 2, 0, 1];

/// Each partial as [multiple of the pitch, level, decay rate in exp(-k t)].
const partials = [
  [1.0, 0.75, 5.0],
  [2.0, 0.12, 9.0],
  [4.1, 0.08, 20.0],
  [6.3, 0.05, 30.0],
];
const level = 0.05;
const attack = 0.005;
const fadeStart = 2.3;

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/end_card_jingle.dart <out.wav>');
    exit(64);
  }
  final count = (seconds * rate).round();
  final samples = Int16List(count);
  for (var i = 0; i < count; i++) {
    final t = i / rate;
    var v = 0.0;
    for (var n = 0; n < onsets.length; n++) {
      final s = t - onsets[n];
      if (s < 0) continue;
      final pitch = notes[tune[n]];
      for (final [multiple, gain, k] in partials) {
        final decay = n == onsets.length - 1 ? k / 2 : k;
        final envelope = s < attack
            ? s / attack
            : math.exp(-(s - attack) * decay);
        v +=
            level *
            gain *
            envelope *
            math.sin(2 * math.pi * pitch * multiple * s);
      }
    }
    if (t > fadeStart) {
      v *= math.pow(1 - (t - fadeStart) / (seconds - fadeStart), 2);
    }
    samples[i] = (v.clamp(-1.0, 1.0) * 32767).round();
  }
  final data = samples.buffer.asUint8List();
  final header = ByteData(44)
    ..setUint32(0, 0x52494646) // RIFF
    ..setUint32(4, 36 + data.length, Endian.little)
    ..setUint32(8, 0x57415645) // WAVE
    ..setUint32(12, 0x666d7420) // fmt
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461) // data
    ..setUint32(40, data.length, Endian.little);
  File(args.single).writeAsBytesSync([...header.buffer.asUint8List(), ...data]);
}
