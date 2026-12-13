import 'dart:math' as math;
import 'dart:typed_data';

/// Extracts normalized `[0..1]` amplitude envelope peaks from PCM WAV audio
/// bytes for crisp timeline waveform rendering, with a deterministic fallback
/// envelope for compressed audio formats (MP3/M4A/OGG).
class WavWaveformExtractor {
  const WavWaveformExtractor._();

  static ({List<double> peaks, double? durationSeconds}) extractFromBytes(
    Uint8List bytes, {
    int bucketCount = 72,
    String fallbackSeed = 'audio',
  }) {
    final parsed = _tryParseWav(bytes, bucketCount: bucketCount);
    if (parsed != null) return parsed;
    return (
      peaks: generateFallbackWaveform(
        bytes.isNotEmpty ? bytes.sublist(0, math.min(bytes.length, 4096)) : null,
        bucketCount: bucketCount,
        seed: fallbackSeed,
      ),
      durationSeconds: null,
    );
  }

  static ({List<double> peaks, double? durationSeconds})? _tryParseWav(
    Uint8List bytes, {
    required int bucketCount,
  }) {
    if (bytes.length < 44) return null;
    final bd = ByteData.sublistView(bytes);
    // Check "RIFF" and "WAVE"
    if (bytes[0] != 0x52 ||
        bytes[1] != 0x49 ||
        bytes[2] != 0x46 ||
        bytes[3] != 0x46 ||
        bytes[8] != 0x57 ||
        bytes[9] != 0x41 ||
        bytes[10] != 0x56 ||
        bytes[11] != 0x45) {
      return null;
    }

    int channels = 1;
    int sampleRate = 22050;
    int bitsPerSample = 16;
    int? dataOffset;
    int dataLength = 0;

    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final chunkDataStart = offset + 8;
      if (chunkId == 'fmt ' && chunkDataStart + 16 <= bytes.length) {
        channels = bd.getUint16(chunkDataStart + 2, Endian.little);
        sampleRate = bd.getUint32(chunkDataStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(chunkDataStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = chunkDataStart;
        dataLength = math.min(chunkSize, bytes.length - chunkDataStart);
        break;
      }
      offset = chunkDataStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (dataOffset == null || dataLength <= 0 || sampleRate <= 0 || channels <= 0) {
      return null;
    }

    final bytesPerSample = (bitsPerSample ~/ 8).clamp(1, 4);
    final frameBytes = bytesPerSample * channels;
    final totalFrames = dataLength ~/ frameBytes;
    if (totalFrames <= 0) return null;

    final durationSec = totalFrames / sampleRate;
    final peaks = List<double>.filled(bucketCount, 0.0);
    final framesPerBucket = math.max(1, totalFrames ~/ bucketCount);

    for (var b = 0; b < bucketCount; b++) {
      final startFrame = (b * totalFrames) ~/ bucketCount;
      final endFrame = math.min(totalFrames, startFrame + framesPerBucket);
      final step = math.max(1, (endFrame - startFrame) ~/ 64);
      var maxAmp = 0.0;
      for (var f = startFrame; f < endFrame; f += step) {
        final pos = dataOffset + f * frameBytes;
        if (pos + bytesPerSample > bytes.length) break;
        double sampleNorm = 0.0;
        if (bitsPerSample == 16) {
          sampleNorm = bd.getInt16(pos, Endian.little).abs() / 32768.0;
        } else if (bitsPerSample == 8) {
          sampleNorm = ((bytes[pos] - 128).abs()) / 128.0;
        } else if (bitsPerSample == 32) {
          sampleNorm = bd.getInt32(pos, Endian.little).abs() / 2147483648.0;
        }
        if (sampleNorm > maxAmp) maxAmp = sampleNorm;
      }
      peaks[b] = maxAmp.clamp(0.05, 1.0);
    }

    return (peaks: peaks, durationSeconds: durationSec);
  }

  /// Generates a stable, natural-looking audio waveform from compressed bytes
  /// or seed when full codec decoding isn't run in-process.
  static List<double> generateFallbackWaveform(
    Uint8List? sampleBytes, {
    int bucketCount = 72,
    String seed = 'audio',
  }) {
    final hash = seed.codeUnits.fold<int>(17, (acc, c) => acc * 31 + c);
    final rng = math.Random(hash);
    return List<double>.generate(bucketCount, (i) {
      final t = i / math.max(1, bucketCount - 1);
      final envelope = math.sin(t * math.pi).clamp(0.25, 1.0);
      final byteInfluence = (sampleBytes != null && sampleBytes.isNotEmpty)
          ? (sampleBytes[(i * sampleBytes.length) ~/ bucketCount] / 255.0)
          : rng.nextDouble();
      final wave = 0.25 + 0.55 * byteInfluence + 0.2 * math.sin(i * 0.7).abs();
      return (wave * envelope).clamp(0.08, 0.96);
    });
  }
}
