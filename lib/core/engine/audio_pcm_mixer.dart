import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/media_asset.dart';
import '../models/paradox_project.dart';
import 'sample_assets_generator.dart';

/// Pure-Dart multi-track 16-bit mono PCM audio mixer for MP4 video export.
///
/// Mixes all active unmuted/solo audio tracks (procedural WAV presets and
/// imported WAV files) with accurate clip timing, trim offsets, fade-in/out
/// envelopes, and soft clipping into a 44100Hz 16-bit signed PCM stream.
class AudioPcmMixer {
  const AudioPcmMixer._();

  static const int defaultSampleRate = 44100;

  /// Mixes active audio clips in `[startSeconds, endSeconds]` into 16-bit
  /// little-endian mono PCM bytes. Returns `null` when there is no audible
  /// audio in the exported range.
  static Future<Uint8List?> mixProjectAudio({
    required ParadoxProject project,
    required double startSeconds,
    required double endSeconds,
    int sampleRate = defaultSampleRate,
  }) async {
    final rangeDur = endSeconds - startSeconds;
    if (rangeDur <= 0.05 || project.audioTracks.isEmpty) return null;

    final hasSolo = project.audioTracks.any((t) => t.solo);
    final totalFrames = (rangeDur * sampleRate).ceil();
    if (totalFrames <= 0) return null;

    final mixBuf = Float32List(totalFrames);
    var anyAudioMixed = false;

    for (final track in project.audioTracks) {
      if (track.muted) continue;
      if (hasSolo && !track.solo) continue;

      for (final clip in track.clips) {
        final clipStart = clip.startTime;
        final clipEnd = clip.endTime;
        if (clipEnd <= startSeconds || clipStart >= endSeconds) continue;

        final asset = project.findAsset(clip.assetId);
        if (asset == null) continue;

        final decoded = await _loadAssetPcm(asset, minDuration: clip.duration);
        if (decoded == null || decoded.samples.isEmpty) continue;

        final srcSamples = decoded.samples;
        final srcRate = decoded.sampleRate;
        final srcRateRatio = srcRate / sampleRate;

        final overlapStart = math.max(clipStart, startSeconds);
        final overlapEnd = math.min(clipEnd, endSeconds);
        final outStartIdx =
            ((overlapStart - startSeconds) * sampleRate).floor().clamp(0, totalFrames);
        final outEndIdx =
            ((overlapEnd - startSeconds) * sampleRate).ceil().clamp(0, totalFrames);

        for (var i = outStartIdx; i < outEndIdx; i++) {
          final timelineSec = startSeconds + i / sampleRate;
          final clipLocalSec = timelineSec - clipStart;
          final sourceSec = clip.trimStart + clipLocalSec;
          final srcPos = sourceSec * srcRate;
          final srcIdx0 = srcPos.floor();
          if (srcIdx0 < 0 || srcIdx0 >= srcSamples.length) continue;

          // Linear interpolation resampling for smooth pitch & timing
          final frac = srcPos - srcIdx0;
          final s0 = srcSamples[srcIdx0];
          final s1 = (srcIdx0 + 1 < srcSamples.length)
              ? srcSamples[srcIdx0 + 1]
              : s0;
          final sample = s0 + (s1 - s0) * frac;

          final gain = (clip.gainAt(timelineSec) * track.volume).clamp(0.0, 1.5);
          mixBuf[i] += sample * gain;
          anyAudioMixed = true;
        }
        // Keep ratio referenced cleanly
        assert(srcRateRatio > 0);
      }
    }

    if (!anyAudioMixed) return null;

    // Convert float mix to 16-bit signed PCM with gentle soft limiting
    final outBytes = ByteData(totalFrames * 2);
    for (var i = 0; i < totalFrames; i++) {
      var v = mixBuf[i];
      if (v > 1.0 || v < -1.0) {
        // Soft limiter tanh approximation to prevent harsh digital clipping
        v = v / (1.0 + v.abs() * 0.25);
      }
      final pcm = (v.clamp(-1.0, 1.0) * 32767.0).round();
      outBytes.setInt16(i * 2, pcm, Endian.little);
    }
    return outBytes.buffer.asUint8List();
  }

  static Future<({Float32List samples, int sampleRate})?> _loadAssetPcm(
    MediaAsset asset, {
    required double minDuration,
  }) async {
    Uint8List? wavBytes;
    if (asset.filePath != null && asset.filePath!.isNotEmpty) {
      final f = File(asset.filePath!);
      if (await f.exists()) {
        wavBytes = await f.readAsBytes();
      }
    } else if (asset.embeddedBase64 != null) {
      wavBytes = asset.decodeEmbeddedBytes();
    } else if (asset.proceduralPreset != null) {
      wavBytes = SampleAssetsGenerator.generateProceduralWav(
        asset.proceduralPreset!,
        durationSeconds: math.max(minDuration, asset.durationSeconds),
      );
    }
    if (wavBytes == null || wavBytes.length < 44) return null;
    return _decodeWavToFloatMono(wavBytes);
  }

  static ({Float32List samples, int sampleRate})? _decodeWavToFloatMono(
    Uint8List bytes,
  ) {
    if (bytes.length < 44) return null;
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

    final bd = ByteData.sublistView(bytes);
    int channels = 1;
    int sampleRate = 22050;
    int bitsPerSample = 16;
    int? dataOffset;
    int dataLength = 0;

    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final dataStart = offset + 8;
      if (chunkId == 'fmt ' && dataStart + 16 <= bytes.length) {
        channels = bd.getUint16(dataStart + 2, Endian.little);
        sampleRate = bd.getUint32(dataStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(dataStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = dataStart;
        dataLength = math.min(chunkSize, bytes.length - dataStart);
        break;
      }
      offset = dataStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (dataOffset == null || dataLength <= 0 || channels <= 0 || sampleRate <= 0) {
      return null;
    }

    final bytesPerSample = (bitsPerSample ~/ 8).clamp(1, 4);
    final frameBytes = bytesPerSample * channels;
    final frameCount = dataLength ~/ frameBytes;
    if (frameCount <= 0) return null;

    final mono = Float32List(frameCount);
    for (var f = 0; f < frameCount; f++) {
      var sum = 0.0;
      for (var ch = 0; ch < channels; ch++) {
        final pos = dataOffset + f * frameBytes + ch * bytesPerSample;
        if (pos + bytesPerSample > bytes.length) break;
        if (bitsPerSample == 16) {
          sum += bd.getInt16(pos, Endian.little) / 32768.0;
        } else if (bitsPerSample == 8) {
          sum += (bytes[pos] - 128) / 128.0;
        } else if (bitsPerSample == 32) {
          sum += bd.getInt32(pos, Endian.little) / 2147483648.0;
        }
      }
      mono[f] = sum / channels;
    }
    return (samples: mono, sampleRate: sampleRate);
  }
}
