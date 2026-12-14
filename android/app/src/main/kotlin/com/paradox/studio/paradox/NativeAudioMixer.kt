package com.paradox.studio.paradox

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.util.Log
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

data class AudioClipSpec(
    val path: String,
    val startTime: Double,
    val duration: Double,
    val trimStart: Double,
    val volume: Double,
    val fadeIn: Double,
    val fadeOut: Double,
) {
    val endTime: Double get() = startTime + duration

    fun gainAt(timelineSec: Double): Double {
        if (timelineSec < startTime - 1e-4 || timelineSec > endTime + 1e-4) return 0.0
        val localT = (timelineSec - startTime).coerceIn(0.0, duration)
        var g = volume.coerceIn(0.0, 2.0)
        if (fadeIn > 1e-4 && localT < fadeIn) {
            g *= (localT / fadeIn).coerceIn(0.0, 1.0)
        }
        if (fadeOut > 1e-4 && duration - localT < fadeOut) {
            g *= ((duration - localT) / fadeOut).coerceIn(0.0, 1.0)
        }
        return g.coerceIn(0.0, 1.5)
    }
}

data class AudioMixResult(
    val success: Boolean,
    val outputFile: File? = null,
    val clipsMixed: Int = 0,
    val errorMessage: String? = null,
)

/**
 * Native Android multi-format audio prober, mixer, and AAC-LC encoder.
 *
 * Supports decoding MP3, M4A, AAC, OGG, Opus, FLAC, AMR, 3GP, MP4 audio,
 * and 8/16/24/32-bit int or 32-bit IEEE float WAV files into a stereo 44.1 kHz
 * mix buffer, then encoding cleanly to AAC-LC `.m4a` via MediaCodec/MediaMuxer.
 */
object NativeAudioMixer {

    private const val TAG = "ParadoxAudioMixer"
    const val DEFAULT_SAMPLE_RATE = 44100
    const val DEFAULT_CHANNELS = 2
    private const val AAC_BITRATE = 192_000

    fun probeAudioFile(
        context: Context,
        filePath: String,
        bucketCount: Int = 72,
    ): Map<String, Any?> {
        var durationSeconds: Double? = null
        val retriever = MediaMetadataRetriever()
        try {
            if (filePath.startsWith("content://")) {
                retriever.setDataSource(context, Uri.parse(filePath))
            } else {
                retriever.setDataSource(filePath)
            }
            val durStr = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            val durMs = durStr?.toLongOrNull()
            if (durMs != null && durMs > 0L) {
                durationSeconds = durMs / 1000.0
            }
        } catch (e: Exception) {
            Log.w(TAG, "MediaMetadataRetriever failed for $filePath: ${e.message}")
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {}
        }

        val peaks = extractWaveformPeaks(
            context = context,
            filePath = filePath,
            bucketCount = bucketCount.coerceIn(16, 256),
            knownDurationSec = durationSeconds,
        )

        return mapOf(
            "durationSeconds" to durationSeconds,
            "peaks" to peaks,
        )
    }

    private fun extractWaveformPeaks(
        context: Context,
        filePath: String,
        bucketCount: Int,
        knownDurationSec: Double?,
    ): List<Double>? {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        return try {
            setExtractorDataSource(context, extractor, filePath)
            val trackIndex = findAudioTrackIndex(extractor)
            if (trackIndex < 0) return null
            extractor.selectTrack(trackIndex)
            val format = extractor.getTrackFormat(trackIndex)
            val mime = format.getString(MediaFormat.KEY_MIME) ?: return null
            val formatDurationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION)
            } else {
                ((knownDurationSec ?: 0.0) * 1_000_000.0).toLong()
            }
            val durationUs = formatDurationUs.coerceAtLeast(100_000L)

            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(format, null, null, 0)
            decoder.start()

            var channels = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            } else {
                1
            }
            var pcmEncoding = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                format.containsKey(MediaFormat.KEY_PCM_ENCODING)
            ) {
                format.getInteger(MediaFormat.KEY_PCM_ENCODING)
            } else {
                AudioFormat.ENCODING_PCM_16BIT
            }

            val peaks = DoubleArray(bucketCount) { 0.0 }
            val startWallMs = System.currentTimeMillis()
            val deadlineMs = startWallMs + 1600L

            if (durationUs <= 20_000_000L) {
                // Short track: fast sequential scan across buckets
                val bufferInfo = MediaCodec.BufferInfo()
                var inputDone = false
                var outputDone = false
                var stallCount = 0
                while (!outputDone && System.currentTimeMillis() < deadlineMs) {
                    if (!inputDone) {
                        val inIdx = decoder.dequeueInputBuffer(5_000L)
                        if (inIdx >= 0) {
                            val inBuf = decoder.getInputBuffer(inIdx)
                            inBuf?.clear()
                            val sampleSize = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                            if (sampleSize < 0) {
                                decoder.queueInputBuffer(
                                    inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputDone = true
                            } else {
                                val pts = extractor.sampleTime.coerceAtLeast(0L)
                                decoder.queueInputBuffer(inIdx, 0, sampleSize, pts, 0)
                                extractor.advance()
                            }
                        }
                    }

                    var drainedAny = false
                    while (true) {
                        val outIdx = decoder.dequeueOutputBuffer(bufferInfo, 2_000L)
                        if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            val outFmt = decoder.outputFormat
                            if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                                channels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                                outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)
                            ) {
                                pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                            }
                        } else if (outIdx >= 0) {
                            drainedAny = true
                            val outBuf = decoder.getOutputBuffer(outIdx)
                            if (outBuf != null && bufferInfo.size > 0) {
                                val frac = (bufferInfo.presentationTimeUs.toDouble() / durationUs.toDouble())
                                    .coerceIn(0.0, 0.9999)
                                val bucket = (frac * bucketCount).toInt().coerceIn(0, bucketCount - 1)
                                val peak = computeBufferPeak(outBuf, bufferInfo, channels, pcmEncoding)
                                if (peak > peaks[bucket]) peaks[bucket] = peak
                            }
                            decoder.releaseOutputBuffer(outIdx, false)
                            if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                outputDone = true
                                break
                            }
                        } else {
                            break
                        }
                    }
                    if (!drainedAny && inputDone) {
                        stallCount++
                        if (stallCount > 35) break
                    } else {
                        stallCount = 0
                    }
                }
            } else {
                // Long track: seek across bucket windows so waveform extraction stays fast
                val bufferInfo = MediaCodec.BufferInfo()
                for (b in 0 until bucketCount) {
                    if (System.currentTimeMillis() >= deadlineMs) break
                    val seekUs = ((b.toDouble() / bucketCount.toDouble()) * durationUs).toLong()
                    extractor.seekTo(seekUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                    decoder.flush()

                    var reads = 0
                    var gotPeak = false
                    while (reads < 6 && !gotPeak) {
                        val inIdx = decoder.dequeueInputBuffer(5_000L)
                        if (inIdx >= 0) {
                            val inBuf = decoder.getInputBuffer(inIdx)
                            inBuf?.clear()
                            val sampleSize = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                            if (sampleSize < 0) {
                                decoder.queueInputBuffer(
                                    inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                break
                            }
                            decoder.queueInputBuffer(
                                inIdx, 0, sampleSize, extractor.sampleTime.coerceAtLeast(0L), 0
                            )
                            extractor.advance()
                            reads++
                        }

                        val outIdx = decoder.dequeueOutputBuffer(bufferInfo, 5_000L)
                        if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            val outFmt = decoder.outputFormat
                            if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                                channels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                                outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)
                            ) {
                                pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                            }
                        } else if (outIdx >= 0) {
                            val outBuf = decoder.getOutputBuffer(outIdx)
                            if (outBuf != null && bufferInfo.size > 0) {
                                val peak = computeBufferPeak(outBuf, bufferInfo, channels, pcmEncoding)
                                if (peak > peaks[b]) peaks[b] = peak
                                gotPeak = true
                            }
                            decoder.releaseOutputBuffer(outIdx, false)
                        }
                    }
                }
            }

            peaks.map { it.coerceIn(0.05, 1.0) }
        } catch (e: Exception) {
            Log.w(TAG, "Waveform probe fallback for $filePath: ${e.message}")
            null
        } finally {
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }

    private fun computeBufferPeak(
        buf: ByteBuffer,
        info: MediaCodec.BufferInfo,
        channels: Int,
        pcmEncoding: Int,
    ): Double {
        val dup = buf.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        dup.position(info.offset)
        dup.limit(info.offset + info.size)
        var maxAmp = 0.0
        when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                val sampleCount = info.size / 4
                val step = max(1, sampleCount / (32 * channels))
                var idx = 0
                while (idx < sampleCount) {
                    val v = abs(dup.getFloat(info.offset + idx * 4).toDouble())
                    if (v.isFinite() && v > maxAmp) maxAmp = v
                    idx += step
                }
            }
            AudioFormat.ENCODING_PCM_8BIT -> {
                val sampleCount = info.size
                val step = max(1, sampleCount / (32 * channels))
                var idx = 0
                while (idx < sampleCount) {
                    val b = dup.get(info.offset + idx).toInt() and 0xFF
                    val v = abs(b - 128) / 128.0
                    if (v > maxAmp) maxAmp = v
                    idx += step
                }
            }
            else -> {
                val sampleCount = info.size / 2
                val step = max(1, sampleCount / (32 * channels))
                var idx = 0
                while (idx < sampleCount) {
                    val s = dup.getShort(info.offset + idx * 2).toInt()
                    val v = abs(s) / 32768.0
                    if (v > maxAmp) maxAmp = v
                    idx += step
                }
            }
        }
        return maxAmp
    }

    fun mixAndEncodeClipsToAacM4a(
        context: Context,
        clips: List<AudioClipSpec>,
        rangeStart: Double,
        rangeEnd: Double,
        outM4a: File,
        sampleRate: Int = DEFAULT_SAMPLE_RATE,
        channels: Int = DEFAULT_CHANNELS,
        isCancelled: () -> Boolean = { false },
    ): AudioMixResult {
        val rangeDur = rangeEnd - rangeStart
        if (rangeDur <= 0.05 || clips.isEmpty()) {
            return AudioMixResult(
                success = false,
                errorMessage = "لا توجد مقاطع صوتية نشطة ضمن نطاق التصدير.",
            )
        }

        val outChannels = channels.coerceIn(1, 2)
        val totalFrames = ceil(rangeDur * sampleRate).toInt().coerceAtLeast(1)
        val mixBuf = FloatArray(totalFrames * outChannels)
        var clipsMixed = 0
        val clipErrors = mutableListOf<String>()

        for (clip in clips) {
            if (isCancelled()) {
                return AudioMixResult(success = false, errorMessage = "تم إلغاء معالجة الصوت.")
            }
            if (clip.endTime <= rangeStart || clip.startTime >= rangeEnd) continue

            val ok = try {
                if (tryMixWavFastPath(clip, rangeStart, rangeEnd, sampleRate, outChannels, totalFrames, mixBuf)) {
                    true
                } else {
                    mixViaMediaCodec(
                        context = context,
                        clip = clip,
                        rangeStart = rangeStart,
                        rangeEnd = rangeEnd,
                        sampleRate = sampleRate,
                        outChannels = outChannels,
                        totalFrames = totalFrames,
                        mixBuf = mixBuf,
                        isCancelled = isCancelled,
                    )
                }
            } catch (e: Exception) {
                Log.e(TAG, "Error mixing clip '${clip.path}': ${e.message}", e)
                clipErrors.add("${File(clip.path).name}: ${e.message}")
                false
            }

            if (ok) {
                clipsMixed++
            } else {
                clipErrors.add("تعذر فك ترميز المقطع الصوتي: ${File(clip.path).name}")
            }
        }

        if (clipsMixed == 0) {
            val detail = clipErrors.distinct().joinToString(" | ")
            return AudioMixResult(
                success = false,
                clipsMixed = 0,
                errorMessage = if (detail.isNotEmpty()) detail else "فشل فك ترميز جميع مسارات الصوت.",
            )
        }

        return encodeFloatMixToAacM4a(
            mixBuf = mixBuf,
            totalFrames = totalFrames,
            outM4a = outM4a,
            sampleRate = sampleRate,
            channels = outChannels,
            clipsMixed = clipsMixed,
        )
    }

    private fun tryMixWavFastPath(
        clip: AudioClipSpec,
        rangeStart: Double,
        rangeEnd: Double,
        sampleRate: Int,
        outChannels: Int,
        totalFrames: Int,
        mixBuf: FloatArray,
    ): Boolean {
        if (clip.path.startsWith("content://")) return false
        val file = File(clip.path)
        if (!file.exists() || file.length() < 44L) return false

        // Quick header sniff to avoid loading large non-WAV files (e.g. 50MB MP3/FLAC) into RAM
        val sniff = ByteArray(12)
        FileInputStream(file).use { fis ->
            if (fis.read(sniff) < 12) return false
        }
        val isRiffWave = sniff[0] == 'R'.code.toByte() &&
            sniff[1] == 'I'.code.toByte() &&
            sniff[2] == 'F'.code.toByte() &&
            sniff[3] == 'F'.code.toByte() &&
            sniff[8] == 'W'.code.toByte() &&
            sniff[9] == 'A'.code.toByte() &&
            sniff[10] == 'V'.code.toByte() &&
            sniff[11] == 'E'.code.toByte()
        if (!isRiffWave) return false

        val bytes = file.readBytes()
        if (bytes.size < 44) return false
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)

        var audioFormat = 1
        var srcChannels = 1
        var srcRate = 22050
        var bitsPerSample = 16
        var dataOffset = -1
        var dataLength = 0

        var offset = 12
        while (offset + 8 <= bytes.size) {
            val id = String(bytes, offset, 4, Charsets.US_ASCII)
            val chunkSize = bb.getInt(offset + 4).toLong() and 0xFFFFFFFFL
            val chunkStart = offset + 8
            if (id == "fmt " && chunkStart + 16 <= bytes.size) {
                audioFormat = bb.getShort(chunkStart).toInt() and 0xFFFF
                srcChannels = bb.getShort(chunkStart + 2).toInt() and 0xFFFF
                srcRate = bb.getInt(chunkStart + 4)
                bitsPerSample = bb.getShort(chunkStart + 14).toInt() and 0xFFFF
                if (audioFormat == 0xFFFE && chunkSize >= 40 && chunkStart + 26 <= bytes.size) {
                    audioFormat = bb.getShort(chunkStart + 24).toInt() and 0xFFFF
                }
            } else if (id == "data") {
                dataOffset = chunkStart
                dataLength = min(chunkSize, (bytes.size - chunkStart).toLong()).toInt()
                break
            }
            val next = chunkStart.toLong() + chunkSize + (if ((chunkSize and 1L) == 1L) 1L else 0L)
            if (next <= offset.toLong() || next > bytes.size.toLong()) break
            offset = next.toInt()
        }

        if (dataOffset < 0 || dataLength <= 0 || srcChannels <= 0 || srcRate <= 0) return false
        val isIntPcm = audioFormat == 1 && (bitsPerSample == 8 || bitsPerSample == 16 || bitsPerSample == 24 || bitsPerSample == 32)
        val isFloatPcm = audioFormat == 3 && bitsPerSample == 32
        if (!isIntPcm && !isFloatPcm) {
            // Compressed WAV container (e.g. MS-ADPCM / MP3 inside WAV) -> delegate to MediaCodec
            return false
        }

        val bytesPerSample = bitsPerSample / 8
        val frameBytes = bytesPerSample * srcChannels
        val srcFrameCount = dataLength / frameBytes
        if (srcFrameCount <= 0) return false

        fun readSrcFrame(frameIdx: Int): Pair<Float, Float> {
            val clampedIdx = frameIdx.coerceIn(0, srcFrameCount - 1)
            val base = dataOffset + clampedIdx * frameBytes
            val l = decodeWavSample(bytes, bb, base, bitsPerSample, isFloatPcm)
            val r = if (srcChannels >= 2) {
                decodeWavSample(bytes, bb, base + bytesPerSample, bitsPerSample, isFloatPcm)
            } else {
                l
            }
            return l to r
        }

        val overlapStart = max(clip.startTime, rangeStart)
        val overlapEnd = min(clip.endTime, rangeEnd)
        val outStartIdx = floor((overlapStart - rangeStart) * sampleRate).toInt().coerceIn(0, totalFrames)
        val outEndIdx = ceil((overlapEnd - rangeStart) * sampleRate).toInt().coerceIn(0, totalFrames)

        for (i in outStartIdx until outEndIdx) {
            val timelineSec = rangeStart + i / sampleRate.toDouble()
            val sourceSec = clip.trimStart + (timelineSec - clip.startTime)
            val srcPos = sourceSec * srcRate.toDouble()
            val idx0 = floor(srcPos).toInt()
            if (idx0 < 0 || idx0 >= srcFrameCount) continue
            val frac = (srcPos - idx0).toFloat()

            val (l0, r0) = readSrcFrame(idx0)
            val (l1, r1) = if (idx0 + 1 < srcFrameCount) readSrcFrame(idx0 + 1) else (l0 to r0)
            val sampleL = l0 + (l1 - l0) * frac
            val sampleR = r0 + (r1 - r0) * frac

            val gain = clip.gainAt(timelineSec).toFloat()
            if (outChannels == 2) {
                mixBuf[i * 2] += sampleL * gain
                mixBuf[i * 2 + 1] += sampleR * gain
            } else {
                mixBuf[i] += ((sampleL + sampleR) * 0.5f) * gain
            }
        }
        return true
    }

    private fun decodeWavSample(
        bytes: ByteArray,
        bb: ByteBuffer,
        pos: Int,
        bitsPerSample: Int,
        isFloat: Boolean,
    ): Float {
        if (pos < 0 || pos + bitsPerSample / 8 > bytes.size) return 0f
        return when {
            isFloat && bitsPerSample == 32 -> {
                val v = bb.getFloat(pos)
                if (v.isFinite()) v else 0f
            }
            bitsPerSample == 16 -> bb.getShort(pos).toFloat() / 32768.0f
            bitsPerSample == 8 -> ((bytes[pos].toInt() and 0xFF) - 128) / 128.0f
            bitsPerSample == 24 -> {
                val b0 = bytes[pos].toInt() and 0xFF
                val b1 = bytes[pos + 1].toInt() and 0xFF
                val b2 = bytes[pos + 2].toInt() // signed MSB
                val signed24 = (b2 shl 16) or (b1 shl 8) or b0
                signed24.toFloat() / 8388608.0f
            }
            bitsPerSample == 32 -> bb.getInt(pos).toFloat() / 2147483648.0f
            else -> 0f
        }
    }

    private fun mixViaMediaCodec(
        context: Context,
        clip: AudioClipSpec,
        rangeStart: Double,
        rangeEnd: Double,
        sampleRate: Int,
        outChannels: Int,
        totalFrames: Int,
        mixBuf: FloatArray,
        isCancelled: () -> Boolean,
    ): Boolean {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        return try {
            setExtractorDataSource(context, extractor, clip.path)
            val trackIdx = findAudioTrackIndex(extractor)
            if (trackIdx < 0) return false
            extractor.selectTrack(trackIdx)

            val trackFormat = extractor.getTrackFormat(trackIdx)
            val mime = trackFormat.getString(MediaFormat.KEY_MIME) ?: return false

            var srcRate = if (trackFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                trackFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(8000)
            } else {
                44100
            }
            var srcChannels = if (trackFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                trackFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            } else {
                1
            }
            var pcmEncoding = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                trackFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)
            ) {
                trackFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
            } else {
                AudioFormat.ENCODING_PCM_16BIT
            }

            val overlapStart = max(clip.startTime, rangeStart)
            val overlapEnd = min(clip.endTime, rangeEnd)
            val outStartIdx = floor((overlapStart - rangeStart) * sampleRate).toInt().coerceIn(0, totalFrames)
            val outEndIdx = ceil((overlapEnd - rangeStart) * sampleRate).toInt().coerceIn(0, totalFrames)
            if (outEndIdx <= outStartIdx) return true

            val minSourceSec = max(0.0, clip.trimStart + (overlapStart - clip.startTime))
            val maxSourceSec = max(minSourceSec, clip.trimStart + (overlapEnd - clip.startTime)) + 0.15

            if (minSourceSec > 0.75) {
                val seekUs = ((minSourceSec - 0.35).coerceAtLeast(0.0) * 1_000_000.0).toLong()
                extractor.seekTo(seekUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            }

            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(trackFormat, null, null, 0)
            decoder.start()

            val bufferInfo = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var consecutiveTryAgainAfterEos = 0

            var streamBaseSec: Double? = null
            var decodedFramesTotal = 0L
            var hasPrevSample = false
            var prevLastL = 0f
            var prevLastR = 0f
            var nextOutIdx = outStartIdx
            var decodedAnyBuffer = false

            // Reusable chunk buffers to avoid per-packet heap thrashing
            var chunkL = FloatArray(0)
            var chunkR = FloatArray(0)

            while (!outputDone && !isCancelled() && nextOutIdx < outEndIdx) {
                if (!inputDone) {
                    val inIdx = decoder.dequeueInputBuffer(10_000L)
                    if (inIdx >= 0) {
                        val inBuf = decoder.getInputBuffer(inIdx)
                        inBuf?.clear()
                        val readBytes = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                        if (readBytes < 0) {
                            decoder.queueInputBuffer(
                                inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            inputDone = true
                        } else {
                            val ptsUs = extractor.sampleTime.coerceAtLeast(0L)
                            decoder.queueInputBuffer(inIdx, 0, readBytes, ptsUs, 0)
                            extractor.advance()
                        }
                    }
                }

                var drainedOutput = false
                while (true) {
                    val outIdx = decoder.dequeueOutputBuffer(bufferInfo, 5_000L)
                    if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                        break
                    } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val outFmt = decoder.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            srcRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(8000)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            srcChannels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                            outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)
                        ) {
                            pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                    } else if (outIdx >= 0) {
                        drainedOutput = true
                        val outBuf = decoder.getOutputBuffer(outIdx)
                        val isEos = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0

                        if (outBuf != null && bufferInfo.size > 0 &&
                            (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0
                        ) {
                            if (streamBaseSec == null) {
                                streamBaseSec = bufferInfo.presentationTimeUs.coerceAtLeast(0L) / 1_000_000.0
                            }
                            val baseSec = streamBaseSec ?: 0.0

                            val bytesPerSample = when (pcmEncoding) {
                                AudioFormat.ENCODING_PCM_FLOAT -> 4
                                AudioFormat.ENCODING_PCM_8BIT -> 1
                                else -> 2
                            }
                            val frameBytes = bytesPerSample * srcChannels
                            val chunkFrames = bufferInfo.size / frameBytes

                            if (chunkFrames > 0) {
                                decodedAnyBuffer = true
                                if (chunkL.size < chunkFrames) {
                                    chunkL = FloatArray(chunkFrames)
                                    chunkR = FloatArray(chunkFrames)
                                }
                                extractDecodedStereoChunk(
                                    buf = outBuf,
                                    offset = bufferInfo.offset,
                                    chunkFrames = chunkFrames,
                                    srcChannels = srcChannels,
                                    pcmEncoding = pcmEncoding,
                                    outL = chunkL,
                                    outR = chunkR,
                                )

                                val chunkStartSrc = decodedFramesTotal
                                val chunkEndSrc = decodedFramesTotal + chunkFrames

                                while (nextOutIdx < outEndIdx) {
                                    val timelineSec = rangeStart + nextOutIdx / sampleRate.toDouble()
                                    val sourceSec = clip.trimStart + (timelineSec - clip.startTime)
                                    val srcPos = (sourceSec - baseSec) * srcRate.toDouble()
                                    if (srcPos < 0.0) {
                                        nextOutIdx++
                                        continue
                                    }
                                    val idx0 = floor(srcPos).toLong()
                                    if (idx0 >= chunkEndSrc) {
                                        // Need subsequent chunks (unless EOS)
                                        break
                                    }
                                    val idx1 = idx0 + 1L
                                    if (idx1 >= chunkEndSrc && !isEos) {
                                        // Wait for next chunk's sample[0] so linear interpolation is seamless
                                        break
                                    }

                                    val frac = (srcPos - idx0.toDouble()).toFloat()
                                    val l0: Float
                                    val r0: Float
                                    if (idx0 == chunkStartSrc - 1L && hasPrevSample) {
                                        l0 = prevLastL
                                        r0 = prevLastR
                                    } else if (idx0 >= chunkStartSrc) {
                                        val local0 = (idx0 - chunkStartSrc).toInt()
                                        l0 = chunkL[local0]
                                        r0 = chunkR[local0]
                                    } else {
                                        nextOutIdx++
                                        continue
                                    }

                                    val l1: Float
                                    val r1: Float
                                    if (idx1 < chunkEndSrc && idx1 >= chunkStartSrc) {
                                        val local1 = (idx1 - chunkStartSrc).toInt()
                                        l1 = chunkL[local1]
                                        r1 = chunkR[local1]
                                    } else {
                                        l1 = l0
                                        r1 = r0
                                    }

                                    val sampleL = l0 + (l1 - l0) * frac
                                    val sampleR = r0 + (r1 - r0) * frac
                                    val gain = clip.gainAt(timelineSec).toFloat()
                                    if (outChannels == 2) {
                                        mixBuf[nextOutIdx * 2] += sampleL * gain
                                        mixBuf[nextOutIdx * 2 + 1] += sampleR * gain
                                    } else {
                                        mixBuf[nextOutIdx] += ((sampleL + sampleR) * 0.5f) * gain
                                    }
                                    nextOutIdx++
                                }

                                prevLastL = chunkL[chunkFrames - 1]
                                prevLastR = chunkR[chunkFrames - 1]
                                hasPrevSample = true
                                decodedFramesTotal += chunkFrames

                                val decodedEndSec = baseSec + decodedFramesTotal / srcRate.toDouble()
                                if (decodedEndSec > maxSourceSec && nextOutIdx >= outEndIdx) {
                                    outputDone = true
                                }
                            }
                        }

                        decoder.releaseOutputBuffer(outIdx, false)
                        if (isEos) {
                            outputDone = true
                            break
                        }
                        if (nextOutIdx >= outEndIdx) {
                            outputDone = true
                            break
                        }
                    }
                }

                if (inputDone && !drainedOutput) {
                    consecutiveTryAgainAfterEos++
                    if (consecutiveTryAgainAfterEos > 80) {
                        Log.w(TAG, "Decoder stalled after EOS for ${clip.path}; flushing remainder.")
                        break
                    }
                } else {
                    consecutiveTryAgainAfterEos = 0
                }
            }

            // Flush final trailing sample if loop exited on EOS just at chunk boundary
            if (hasPrevSample && nextOutIdx < outEndIdx && streamBaseSec != null) {
                val baseSec = streamBaseSec ?: 0.0
                while (nextOutIdx < outEndIdx) {
                    val timelineSec = rangeStart + nextOutIdx / sampleRate.toDouble()
                    val sourceSec = clip.trimStart + (timelineSec - clip.startTime)
                    val srcPos = (sourceSec - baseSec) * srcRate.toDouble()
                    if (srcPos >= (decodedFramesTotal - 1).toDouble() &&
                        srcPos < decodedFramesTotal.toDouble() + 0.5
                    ) {
                        val gain = clip.gainAt(timelineSec).toFloat()
                        if (outChannels == 2) {
                            mixBuf[nextOutIdx * 2] += prevLastL * gain
                            mixBuf[nextOutIdx * 2 + 1] += prevLastR * gain
                        } else {
                            mixBuf[nextOutIdx] += ((prevLastL + prevLastR) * 0.5f) * gain
                        }
                    }
                    nextOutIdx++
                }
            }

            decodedAnyBuffer || (outEndIdx <= outStartIdx)
        } finally {
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }

    private fun extractDecodedStereoChunk(
        buf: ByteBuffer,
        offset: Int,
        chunkFrames: Int,
        srcChannels: Int,
        pcmEncoding: Int,
        outL: FloatArray,
        outR: FloatArray,
    ) {
        val dup = buf.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                val stride = srcChannels * 4
                for (f in 0 until chunkFrames) {
                    val base = offset + f * stride
                    val l = dup.getFloat(base).let { if (it.isFinite()) it else 0f }
                    val r = if (srcChannels >= 2) {
                        dup.getFloat(base + 4).let { if (it.isFinite()) it else 0f }
                    } else {
                        l
                    }
                    outL[f] = l
                    outR[f] = r
                }
            }
            AudioFormat.ENCODING_PCM_8BIT -> {
                val stride = srcChannels
                for (f in 0 until chunkFrames) {
                    val base = offset + f * stride
                    val l = ((dup.get(base).toInt() and 0xFF) - 128) / 128.0f
                    val r = if (srcChannels >= 2) {
                        ((dup.get(base + 1).toInt() and 0xFF) - 128) / 128.0f
                    } else {
                        l
                    }
                    outL[f] = l
                    outR[f] = r
                }
            }
            else -> {
                val stride = srcChannels * 2
                for (f in 0 until chunkFrames) {
                    val base = offset + f * stride
                    val l = dup.getShort(base).toFloat() / 32768.0f
                    val r = if (srcChannels >= 2) {
                        dup.getShort(base + 2).toFloat() / 32768.0f
                    } else {
                        l
                    }
                    outL[f] = l
                    outR[f] = r
                }
            }
        }
    }

    private fun encodeFloatMixToAacM4a(
        mixBuf: FloatArray,
        totalFrames: Int,
        outM4a: File,
        sampleRate: Int,
        channels: Int,
        clipsMixed: Int,
    ): AudioMixResult {
        var audioCodec: MediaCodec? = null
        var audioMuxer: MediaMuxer? = null
        return try {
            val format = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC,
                sampleRate,
                channels,
            ).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, AAC_BITRATE)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                }
            }

            audioCodec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            audioCodec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            audioCodec.start()

            audioMuxer = MediaMuxer(outM4a.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            var audioTrackIndex = -1
            var muxerStarted = false

            val bufferInfo = MediaCodec.BufferInfo()
            val bytesPerFrame = channels * 2
            val totalSamples = totalFrames * channels
            var fedSamples = 0
            var inputDone = false
            var outputDone = false
            var lastMuxedPtsUs = -1L
            var stallCount = 0
            var tempChunkBytes = ByteArray(4096)

            while (!outputDone) {
                if (!inputDone) {
                    val inIndex = audioCodec.dequeueInputBuffer(5_000L)
                    if (inIndex >= 0) {
                        val inBuf = audioCodec.getInputBuffer(inIndex)
                        inBuf?.clear()
                        val cap = inBuf?.capacity() ?: 4096
                        val maxFramesInBuf = max(1, min(1024, cap / bytesPerFrame))
                        val framesRemaining = (totalSamples - fedSamples) / channels
                        val framesToFeed = min(maxFramesInBuf, framesRemaining)
                        val ptsUs = (fedSamples / channels).toLong() * 1_000_000L / sampleRate.toLong()

                        if (framesToFeed <= 0) {
                            audioCodec.queueInputBuffer(
                                inIndex, 0, 0, ptsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            inputDone = true
                        } else {
                            val byteCount = framesToFeed * bytesPerFrame
                            if (tempChunkBytes.size < byteCount) {
                                tempChunkBytes = ByteArray(byteCount)
                            }
                            val chunkBB = ByteBuffer.wrap(tempChunkBytes, 0, byteCount)
                                .order(ByteOrder.LITTLE_ENDIAN)
                            val sampleCount = framesToFeed * channels
                            for (s in 0 until sampleCount) {
                                var v = mixBuf[fedSamples + s]
                                if (v > 1.0f || v < -1.0f) {
                                    v /= (1.0f + abs(v) * 0.25f)
                                }
                                val pcm = (v.coerceIn(-1.0f, 1.0f) * 32767.0f).roundToInt().toShort()
                                chunkBB.putShort(pcm)
                            }
                            inBuf?.put(tempChunkBytes, 0, byteCount)
                            audioCodec.queueInputBuffer(inIndex, 0, byteCount, ptsUs, 0)
                            fedSamples += sampleCount
                        }
                    }
                }

                var drainedAny = false
                while (true) {
                    val outIndex = audioCodec.dequeueOutputBuffer(bufferInfo, 5_000L)
                    if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                        break
                    } else if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        if (!muxerStarted) {
                            audioTrackIndex = audioMuxer.addTrack(audioCodec.outputFormat)
                            audioMuxer.start()
                            muxerStarted = true
                        }
                    } else if (outIndex >= 0) {
                        drainedAny = true
                        val outBuf = audioCodec.getOutputBuffer(outIndex)
                        if (outBuf != null) {
                            if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                                bufferInfo.size = 0
                            }
                            if (bufferInfo.size > 0 && muxerStarted) {
                                outBuf.position(bufferInfo.offset)
                                outBuf.limit(bufferInfo.offset + bufferInfo.size)
                                // Guard against negative / non-monotonic AAC timestamps on some Android chipsets
                                var safePts = bufferInfo.presentationTimeUs.coerceAtLeast(0L)
                                if (safePts <= lastMuxedPtsUs) {
                                    safePts = lastMuxedPtsUs + 1L
                                }
                                bufferInfo.presentationTimeUs = safePts
                                lastMuxedPtsUs = safePts
                                audioMuxer.writeSampleData(audioTrackIndex, outBuf, bufferInfo)
                            }
                        }
                        audioCodec.releaseOutputBuffer(outIndex, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputDone = true
                            break
                        }
                    }
                }

                if (inputDone && !drainedAny) {
                    stallCount++
                    if (stallCount > 80) {
                        Log.w(TAG, "AAC encoder stalled waiting for EOS; finalizing.")
                        break
                    }
                } else {
                    stallCount = 0
                }
            }

            if (muxerStarted) {
                audioMuxer.stop()
                AudioMixResult(success = true, outputFile = outM4a, clipsMixed = clipsMixed)
            } else {
                AudioMixResult(
                    success = false,
                    clipsMixed = clipsMixed,
                    errorMessage = "فشل تهيئة مخرج الصوت AAC.",
                )
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to encode AAC M4A: ${e.message}", e)
            AudioMixResult(
                success = false,
                clipsMixed = clipsMixed,
                errorMessage = e.message ?: "فشل ترميز الصوت AAC",
            )
        } finally {
            try { audioCodec?.stop() } catch (_: Exception) {}
            try { audioCodec?.release() } catch (_: Exception) {}
            try { audioMuxer?.release() } catch (_: Exception) {}
        }
    }

    /** Encodes a raw 16-bit LE PCM file to `.m4a` (used as fallback if Dart mixed PCM). */
    fun encodePcmFileToAacM4a(
        pcmFile: File,
        outM4a: File,
        sampleRate: Int,
        channels: Int,
    ): AudioMixResult {
        var audioCodec: MediaCodec? = null
        var audioMuxer: MediaMuxer? = null
        return try {
            val format = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC,
                sampleRate,
                channels,
            ).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, if (channels >= 2) AAC_BITRATE else 128_000)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
            }
            audioCodec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            audioCodec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            audioCodec.start()

            audioMuxer = MediaMuxer(outM4a.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            var audioTrackIndex = -1
            var muxerStarted = false

            val bufferInfo = MediaCodec.BufferInfo()
            val bytesPerSampleFrame = max(2, channels * 2)
            var totalSamplesFed = 0L
            var inputDone = false
            var outputDone = false
            var lastPtsUs = -1L
            var stallCount = 0
            val readChunk = ByteArray(4096)

            FileInputStream(pcmFile).use { fis ->
                while (!outputDone) {
                    if (!inputDone) {
                        val inIndex = audioCodec.dequeueInputBuffer(5_000L)
                        if (inIndex >= 0) {
                            val inBuf = audioCodec.getInputBuffer(inIndex)
                            inBuf?.clear()
                            val cap = inBuf?.capacity() ?: 4096
                            val alignedCap = (cap / bytesPerSampleFrame) * bytesPerSampleFrame
                            val maxRead = min(readChunk.size, max(bytesPerSampleFrame, alignedCap))
                            val read = fis.read(readChunk, 0, maxRead)
                            val ptsUs = totalSamplesFed * 1_000_000L / sampleRate.toLong()
                            if (read <= 0) {
                                audioCodec.queueInputBuffer(
                                    inIndex, 0, 0, ptsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputDone = true
                            } else {
                                inBuf?.put(readChunk, 0, read)
                                audioCodec.queueInputBuffer(inIndex, 0, read, ptsUs, 0)
                                totalSamplesFed += (read / bytesPerSampleFrame).toLong()
                            }
                        }
                    }

                    var drainedAny = false
                    while (true) {
                        val outIndex = audioCodec.dequeueOutputBuffer(bufferInfo, 5_000L)
                        if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                            break
                        } else if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            if (!muxerStarted) {
                                audioTrackIndex = audioMuxer.addTrack(audioCodec.outputFormat)
                                audioMuxer.start()
                                muxerStarted = true
                            }
                        } else if (outIndex >= 0) {
                            drainedAny = true
                            val outBuf = audioCodec.getOutputBuffer(outIndex)
                            if (outBuf != null) {
                                if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                                    bufferInfo.size = 0
                                }
                                if (bufferInfo.size > 0 && muxerStarted) {
                                    outBuf.position(bufferInfo.offset)
                                    outBuf.limit(bufferInfo.offset + bufferInfo.size)
                                    var safePts = bufferInfo.presentationTimeUs.coerceAtLeast(0L)
                                    if (safePts <= lastPtsUs) {
                                        safePts = lastPtsUs + 1L
                                    }
                                    bufferInfo.presentationTimeUs = safePts
                                    lastPtsUs = safePts
                                    audioMuxer.writeSampleData(audioTrackIndex, outBuf, bufferInfo)
                                }
                            }
                            audioCodec.releaseOutputBuffer(outIndex, false)
                            if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                outputDone = true
                                break
                            }
                        }
                    }
                    if (inputDone && !drainedAny) {
                        stallCount++
                        if (stallCount > 80) break
                    } else {
                        stallCount = 0
                    }
                }
            }

            if (muxerStarted) {
                audioMuxer.stop()
                AudioMixResult(success = true, outputFile = outM4a, clipsMixed = 1)
            } else {
                AudioMixResult(success = false, errorMessage = "فشل ترميز ملف PCM إلى AAC.")
            }
        } catch (e: Exception) {
            Log.e(TAG, "encodePcmFileToAacM4a error: ${e.message}", e)
            AudioMixResult(success = false, errorMessage = e.message)
        } finally {
            try { audioCodec?.stop() } catch (_: Exception) {}
            try { audioCodec?.release() } catch (_: Exception) {}
            try { audioMuxer?.release() } catch (_: Exception) {}
        }
    }

    private fun setExtractorDataSource(context: Context, extractor: MediaExtractor, path: String) {
        if (path.startsWith("content://")) {
            extractor.setDataSource(context, Uri.parse(path), null)
        } else {
            extractor.setDataSource(path)
        }
    }

    private fun findAudioTrackIndex(extractor: MediaExtractor): Int {
        for (i in 0 until extractor.trackCount) {
            val fmt = extractor.getTrackFormat(i)
            val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) return i
        }
        return -1
    }
}
