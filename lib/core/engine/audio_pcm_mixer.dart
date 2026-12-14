import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/audio_track.dart';
import '../models/media_asset.dart';
import '../models/paradox_project.dart';
import 'sample_assets_generator.dart';

class ActiveAudioClipRef {
  const ActiveAudioClipRef({
    required this.track,
    required this.clip,
    required this.asset,
    required this.combinedVolume,
  });

  final AudioTrack track;
  final AudioClip clip;
  final MediaAsset asset;
  final double combinedVolume;
}

/// Pure-Dart multi-track 16-bit mono/stereo PCM audio mixer and clip collector.
///
/// Supports 8/16/24/32-bit integer PCM and 32-bit IEEE float WAV files,
/// procedural WAV presets, accurate clip timing, trim offsets, fade-in/out
/// envelopes, and soft clipping.
class AudioPcmMixer {
  const AudioPcmMixer._();

  static const int defaultSampleRate = 44100;

  /// Collects all unmuted/solo-respecting audio clips overlapping `[startSeconds, endSeconds]`
  /// across both master [ParadoxProject.audioTracks] and visible [ParadoxProject.shots].
  static List<ActiveAudioClipRef> collectActiveAudioClips(
    ParadoxProject project, {
    required double startSeconds,
    required double endSeconds,
  }) {
    if (endSeconds <= startSeconds + 0.05 ||
        (project.audioTracks.isEmpty && project.shots.isEmpty)) {
      return const [];
    }
    final hasSolo = project.audioTracks.any((t) => t.solo);
    final result = <ActiveAudioClipRef>[];

    for (final track in project.audioTracks) {
      if (track.muted) continue;
      if (hasSolo && !track.solo) continue;

      for (final clip in track.clips) {
        if (clip.endTime <= startSeconds || clip.startTime >= endSeconds) {
          continue;
        }
        final asset = project.findAsset(clip.assetId);
        if (asset == null) continue;
        final combinedVol = (clip.volume.clamp(0.0, 2.0) * track.volume).clamp(0.0, 1.5);
        if (combinedVol <= 0.001) continue;

        result.add(
          ActiveAudioClipRef(
            track: track,
            clip: clip,
            asset: asset,
            combinedVolume: combinedVol,
          ),
        );
      }
    }

    // Collect audio clips living inside visible Shots, projected onto master time.
    for (final shot in project.shots) {
      if (!shot.visible ||
          shot.endTime <= startSeconds ||
          shot.startTime >= endSeconds ||
          shot.audioTracks.isEmpty) {
        continue;
      }
      final shotHasSolo = shot.audioTracks.any((t) => t.solo);
      final shotLocalWindowEnd = shot.trimStart + shot.duration;

      for (final track in shot.audioTracks) {
        if (track.muted) continue;
        if (shotHasSolo && !track.solo) continue;

        for (final clip in track.clips) {
          final localStart = math.max(clip.startTime, shot.trimStart);
          final localEnd = math.min(clip.endTime, shotLocalWindowEnd);
          if (localEnd <= localStart + 0.01) continue;

          final masterStart = shot.startTime + (localStart - shot.trimStart);
          final masterDur = localEnd - localStart;
          if (masterStart + masterDur <= startSeconds ||
              masterStart >= endSeconds) {
            continue;
          }

          final asset = project.findAsset(clip.assetId);
          if (asset == null) continue;
          final combinedVol =
              (clip.volume.clamp(0.0, 2.0) * track.volume).clamp(0.0, 1.5);
          if (combinedVol <= 0.001) continue;

          final effectiveTrimStart =
              clip.trimStart + (localStart - clip.startTime);
          result.add(
            ActiveAudioClipRef(
              track: track,
              clip: clip.copyWith(
                id: '${shot.id}__${clip.id}',
                startTime: masterStart,
                duration: masterDur,
                trimStart: math.max(0.0, effectiveTrimStart),
              ),
              asset: asset,
              combinedVolume: combinedVol,
            ),
          );
        }
      }
    }
    return result;
  }

  /// Mixes active WAV/procedural audio clips in `[startSeconds, endSeconds]`
  /// into 16-bit little-endian PCM bytes (`channels` = 1 mono or 2 stereo).
  /// Returns `null` when there is no decodable WAV/procedural audio in range.
  static Future<Uint8List?> mixProjectAudio({
    required ParadoxProject project,
    required double startSeconds,
    required double endSeconds,
    int sampleRate = defaultSampleRate,
    int channels = 1,
  }) async {
    final rangeDur = endSeconds - startSeconds;
    if (rangeDur <= 0.05 ||
        (project.audioTracks.isEmpty && project.shots.isEmpty)) {
      return null;
    }

    final outChannels = channels.clamp(1, 2);
    final activeClips = collectActiveAudioClips(
      project,
      startSeconds: startSeconds,
      endSeconds: endSeconds,
    );
    if (activeClips.isEmpty) return null;

    final totalFrames = (rangeDur * sampleRate).ceil();
    if (totalFrames <= 0) return null;

    final mixBuf = Float32List(totalFrames * outChannels);
    var anyAudioMixed = false;

    for (final item in activeClips) {
      final clip = item.clip;
      final track = item.track;
      final decoded = await _loadAssetPcm(item.asset, minDuration: clip.duration);
      if (decoded == null || decoded.left.isEmpty) continue;

      final srcL = decoded.left;
      final srcR = decoded.right;
      final srcRate = decoded.sampleRate;

      final overlapStart = math.max(clip.startTime, startSeconds);
      final overlapEnd = math.min(clip.endTime, endSeconds);
      final outStartIdx = ((overlapStart - startSeconds) * sampleRate)
          .floor()
          .clamp(0, totalFrames);
      final outEndIdx = ((overlapEnd - startSeconds) * sampleRate)
          .ceil()
          .clamp(0, totalFrames);

      for (var i = outStartIdx; i < outEndIdx; i++) {
        final timelineSec = startSeconds + i / sampleRate;
        final clipLocalSec = timelineSec - clip.startTime;
        final sourceSec = clip.trimStart + clipLocalSec;
        final srcPos = sourceSec * srcRate;
        final srcIdx0 = srcPos.floor();
        if (srcIdx0 < 0 || srcIdx0 >= srcL.length) continue;

        final frac = srcPos - srcIdx0;
        final l0 = srcL[srcIdx0];
        final l1 = (srcIdx0 + 1 < srcL.length) ? srcL[srcIdx0 + 1] : l0;
        final sampleL = l0 + (l1 - l0) * frac;

        final r0 = srcR[srcIdx0];
        final r1 = (srcIdx0 + 1 < srcR.length) ? srcR[srcIdx0 + 1] : r0;
        final sampleR = r0 + (r1 - r0) * frac;

        final gain = (clip.gainAt(timelineSec) * track.volume).clamp(0.0, 1.5);
        if (outChannels == 2) {
          mixBuf[i * 2] += sampleL * gain;
          mixBuf[i * 2 + 1] += sampleR * gain;
        } else {
          mixBuf[i] += ((sampleL + sampleR) * 0.5) * gain;
        }
        anyAudioMixed = true;
      }
    }

    if (!anyAudioMixed) return null;

    final totalSamples = totalFrames * outChannels;
    final outBytes = ByteData(totalSamples * 2);
    for (var i = 0; i < totalSamples; i++) {
      var v = mixBuf[i];
      if (v > 1.0 || v < -1.0) {
        v = v / (1.0 + v.abs() * 0.25);
      }
      final pcm = (v.clamp(-1.0, 1.0) * 32767.0).round();
      outBytes.setInt16(i * 2, pcm, Endian.little);
    }
    return outBytes.buffer.asUint8List();
  }

  static Future<({Float32List left, Float32List right, int sampleRate})?>
      _loadAssetPcm(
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
    return decodeWavToFloatStereo(wavBytes);
  }

  /// Decodes uncompressed PCM (8/16/24/32-bit int) or 32-bit IEEE float WAV
  /// bytes into normalized left/right float channels.
  static ({Float32List left, Float32List right, int sampleRate})?
      decodeWavToFloatStereo(Uint8List bytes) {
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
    int audioFormat = 1;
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
        audioFormat = bd.getUint16(dataStart, Endian.little);
        channels = bd.getUint16(dataStart + 2, Endian.little);
        sampleRate = bd.getUint32(dataStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(dataStart + 14, Endian.little);
        if (audioFormat == 0xFFFE &&
            chunkSize >= 40 &&
            dataStart + 26 <= bytes.length) {
          audioFormat = bd.getUint16(dataStart + 24, Endian.little);
        }
      } else if (chunkId == 'data') {
        dataOffset = dataStart;
        dataLength = math.min(chunkSize, bytes.length - dataStart);
        break;
      }
      final next = dataStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
      if (next <= offset) break;
      offset = next;
    }

    if (dataOffset == null ||
        dataLength <= 0 ||
        channels <= 0 ||
        sampleRate <= 0) {
      return null;
    }

    final isIntPcm = audioFormat == 1 &&
        (bitsPerSample == 8 ||
            bitsPerSample == 16 ||
            bitsPerSample == 24 ||
            bitsPerSample == 32);
    final isFloatPcm = audioFormat == 3 && bitsPerSample == 32;
    if (!isIntPcm && !isFloatPcm) {
      return null;
    }

    final bytesPerSample = bitsPerSample ~/ 8;
    final frameBytes = bytesPerSample * channels;
    final frameCount = dataLength ~/ frameBytes;
    if (frameCount <= 0) return null;

    final left = Float32List(frameCount);
    final right = Float32List(frameCount);

    double readSample(int pos) {
      if (pos + bytesPerSample > bytes.length) return 0.0;
      if (isFloatPcm) {
        final v = bd.getFloat32(pos, Endian.little);
        return v.isFinite ? v : 0.0;
      }
      if (bitsPerSample == 16) {
        return bd.getInt16(pos, Endian.little) / 32768.0;
      }
      if (bitsPerSample == 8) {
        return (bytes[pos] - 128) / 128.0;
      }
      if (bitsPerSample == 24) {
        final b0 = bytes[pos];
        final b1 = bytes[pos + 1];
        final b2 = bytes[pos + 2];
        var raw = (b2 << 16) | (b1 << 8) | b0;
        if ((raw & 0x800000) != 0) raw -= 0x1000000;
        return raw / 8388608.0;
      }
      if (bitsPerSample == 32) {
        return bd.getInt32(pos, Endian.little) / 2147483648.0;
      }
      return 0.0;
    }

    for (var f = 0; f < frameCount; f++) {
      final base = dataOffset + f * frameBytes;
      final l = readSample(base);
      final r = channels >= 2 ? readSample(base + bytesPerSample) : l;
      left[f] = l;
      right[f] = r;
    }

    return (left: left, right: right, sampleRate: sampleRate);
  }
}
