package com.paradox.studio.paradox

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.Surface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * Hardware-accelerated native Android MP4 (H.264/AVC + AAC) encoder using
 * Android's built-in MediaCodec & MediaMuxer APIs with zero extra APK bloat.
 *
 * Streams raw RGBA frames from Flutter on a background worker thread and
 * optionally encodes + muxes a mixed 16-bit PCM audio track into AAC, then
 * publishes the resulting MP4 directly to Movies/Paradox via MediaStore.
 */
class NativeVideoEncoder(private val context: Context) : MethodChannel.MethodCallHandler {

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var encoder: MediaCodec? = null
    private var inputSurface: Surface? = null
    private var videoMuxer: MediaMuxer? = null
    private var videoTrackIndex = -1
    private var videoMuxerStarted = false

    private var frameBitmap: Bitmap? = null
    private var outputPath: String = ""
    private var tempVideoPath: String = ""
    private var width: Int = 1280
    private var height: Int = 720
    private var fps: Int = 30
    private var emittedFrames: Long = 0

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startVideoEncoding" -> {
                val outPath = call.argument<String>("outputPath") ?: ""
                val w = ((call.argument<Int>("width") ?: 1280) / 2) * 2
                val h = ((call.argument<Int>("height") ?: 720) / 2) * 2
                val f = (call.argument<Int>("fps") ?: 30).coerceIn(12, 60)
                val bitrate = (call.argument<Int>("bitrate") ?: 8_000_000).coerceIn(1_000_000, 40_000_000)

                executor.execute {
                    try {
                        startEncodingInternal(outPath, w, h, f, bitrate)
                        postSuccess(result, mapOf("ok" to true, "width" to w, "height" to h))
                    } catch (e: Exception) {
                        cleanupInternal()
                        postError(result, "ENCODE_START_FAILED", e.message ?: "Failed to start encoder")
                    }
                }
            }

            "encodeVideoFrame" -> {
                val rgbaBytes = call.argument<ByteArray>("rgbaBytes")
                if (rgbaBytes == null) {
                    result.error("INVALID_FRAME", "Missing rgbaBytes", null)
                    return
                }
                executor.execute {
                    try {
                        encodeFrameInternal(rgbaBytes)
                        postSuccess(result, true)
                    } catch (e: Exception) {
                        postError(result, "ENCODE_FRAME_FAILED", e.message ?: "Failed to encode frame")
                    }
                }
            }

            "finishVideoEncoding" -> {
                val pcmAudioPath = call.argument<String>("pcmAudioPath")
                val sampleRate = call.argument<Int>("sampleRate") ?: 44100
                val channels = call.argument<Int>("channels") ?: 1
                val saveToGallery = call.argument<Boolean>("saveToGallery") ?: true
                val galleryDisplayName = call.argument<String>("galleryDisplayName") ?: "paradox_video.mp4"

                executor.execute {
                    try {
                        val info = finishEncodingInternal(
                            pcmAudioPath = pcmAudioPath,
                            sampleRate = sampleRate,
                            channels = channels,
                            saveToGallery = saveToGallery,
                            galleryDisplayName = galleryDisplayName
                        )
                        postSuccess(result, info)
                    } catch (e: Exception) {
                        cleanupInternal()
                        postError(result, "ENCODE_FINISH_FAILED", e.message ?: "Failed to finalize MP4")
                    }
                }
            }

            "cancelVideoEncoding" -> {
                executor.execute {
                    cleanupInternal()
                    postSuccess(result, true)
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun startEncodingInternal(
        outPath: String,
        w: Int,
        h: Int,
        f: Int,
        bitrate: Int
    ) {
        cleanupInternal()

        width = w.coerceAtLeast(160)
        height = h.coerceAtLeast(90)
        fps = f
        outputPath = outPath
        emittedFrames = 0

        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        tempVideoPath = File(outFile.parentFile, ".tmp_video_${System.currentTimeMillis()}.mp4").absolutePath

        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
            }
        }

        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = codec.createInputSurface()
        codec.start()

        val muxer = MediaMuxer(tempVideoPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

        encoder = codec
        inputSurface = surface
        videoMuxer = muxer
        videoTrackIndex = -1
        videoMuxerStarted = false
        frameBitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    }

    private fun encodeFrameInternal(rgbaBytes: ByteArray) {
        val codec = encoder ?: throw IllegalStateException("Encoder not started")
        val surface = inputSurface ?: throw IllegalStateException("Input surface missing")
        val bmp = frameBitmap ?: throw IllegalStateException("Frame bitmap missing")

        val expectedBytes = width * height * 4
        if (rgbaBytes.size < expectedBytes) {
            throw IllegalArgumentException("Expected $expectedBytes RGBA bytes, got ${rgbaBytes.size}")
        }

        val buffer = ByteBuffer.wrap(rgbaBytes, 0, expectedBytes)
        bmp.copyPixelsFromBuffer(buffer)

        val canvas = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            surface.lockHardwareCanvas()
        } else {
            surface.lockCanvas(null)
        }
        try {
            canvas.drawBitmap(bmp, 0f, 0f, null)
        } finally {
            surface.unlockCanvasAndPost(canvas)
        }

        drainVideoEncoder(codec, endOfStream = false)
    }

    private fun drainVideoEncoder(codec: MediaCodec, endOfStream: Boolean) {
        val muxer = videoMuxer ?: return
        val bufferInfo = MediaCodec.BufferInfo()
        val frameDurationUs = 1_000_000L / fps.toLong()
        val timeoutUs = if (endOfStream) 10_000L else 0L

        while (true) {
            val outIndex = codec.dequeueOutputBuffer(bufferInfo, timeoutUs)
            if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                if (!endOfStream) break
            } else if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                if (!videoMuxerStarted) {
                    videoTrackIndex = muxer.addTrack(codec.outputFormat)
                    muxer.start()
                    videoMuxerStarted = true
                }
            } else if (outIndex >= 0) {
                val encodedData = codec.getOutputBuffer(outIndex)
                if (encodedData != null) {
                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                        bufferInfo.size = 0
                    }
                    if (bufferInfo.size > 0 && videoMuxerStarted) {
                        encodedData.position(bufferInfo.offset)
                        encodedData.limit(bufferInfo.offset + bufferInfo.size)
                        // Enforce rock-solid constant FPS presentation timestamps
                        bufferInfo.presentationTimeUs = emittedFrames * frameDurationUs
                        muxer.writeSampleData(videoTrackIndex, encodedData, bufferInfo)
                        emittedFrames++
                    }
                }
                codec.releaseOutputBuffer(outIndex, false)
                if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                    break
                }
            }
        }
    }

    private fun finishEncodingInternal(
        pcmAudioPath: String?,
        sampleRate: Int,
        channels: Int,
        saveToGallery: Boolean,
        galleryDisplayName: String
    ): Map<String, Any?> {
        val codec = encoder ?: throw IllegalStateException("Encoder not active")
        codec.signalEndOfInputStream()
        drainVideoEncoder(codec, endOfStream = true)

        val finishedTempVideo = File(tempVideoPath)
        val finalOutFile = File(outputPath)

        // Release video encoder & muxer before muxing audio
        releaseVideoObjectsOnly()

        var tempAudioFile: File? = null
        try {
            val pcmFile = if (!pcmAudioPath.isNullOrEmpty()) File(pcmAudioPath) else null
            if (pcmFile != null && pcmFile.exists() && pcmFile.length() > 0) {
                tempAudioFile = File(finalOutFile.parentFile, ".tmp_audio_${System.currentTimeMillis()}.m4a")
                val encodedAudioOk = encodePcmToAacM4a(pcmFile, tempAudioFile, sampleRate, channels)
                if (encodedAudioOk && tempAudioFile.exists() && tempAudioFile.length() > 0) {
                    muxVideoAndAudio(finishedTempVideo, tempAudioFile, finalOutFile)
                } else {
                    finishedTempVideo.copyTo(finalOutFile, overwrite = true)
                }
            } else {
                finishedTempVideo.copyTo(finalOutFile, overwrite = true)
            }
        } finally {
            finishedTempVideo.delete()
            tempAudioFile?.delete()
        }

        var galleryUriString: String? = null
        if (saveToGallery && finalOutFile.exists()) {
            galleryUriString = exportToAndroidGallery(finalOutFile, galleryDisplayName)
        }

        return mapOf(
            "outputPath" to finalOutFile.absolutePath,
            "galleryUri" to galleryUriString,
            "fileSizeBytes" to finalOutFile.length(),
            "encodedFrames" to emittedFrames
        )
    }

    private fun encodePcmToAacM4a(
        pcmFile: File,
        outM4a: File,
        sampleRate: Int,
        channels: Int
    ): Boolean {
        var audioCodec: MediaCodec? = null
        var audioMuxer: MediaMuxer? = null
        return try {
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, channels).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
            }
            audioCodec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            audioCodec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            audioCodec.start()

            audioMuxer = MediaMuxer(outM4a.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            var audioTrackIndex = -1
            var muxerStarted = false

            val bufferInfo = MediaCodec.BufferInfo()
            val bytesPerSampleFrame = channels * 2
            var totalSamplesFed = 0L
            var inputDone = false
            var outputDone = false
            val readChunk = ByteArray(4096)

            FileInputStream(pcmFile).use { fis ->
                while (!outputDone) {
                    if (!inputDone) {
                        val inIndex = audioCodec.dequeueInputBuffer(5_000L)
                        if (inIndex >= 0) {
                            val inBuf = audioCodec.getInputBuffer(inIndex)
                            inBuf?.clear()
                            val maxRead = minOf(readChunk.size, inBuf?.capacity() ?: 4096)
                            val read = fis.read(readChunk, 0, maxRead)
                            val ptsUs = totalSamplesFed * 1_000_000L / sampleRate.toLong()
                            if (read <= 0) {
                                audioCodec.queueInputBuffer(
                                    inIndex, 0, 0, ptsUs,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputDone = true
                            } else {
                                inBuf?.put(readChunk, 0, read)
                                audioCodec.queueInputBuffer(inIndex, 0, read, ptsUs, 0)
                                totalSamplesFed += (read / bytesPerSampleFrame).toLong()
                            }
                        }
                    }

                    val outIndex = audioCodec.dequeueOutputBuffer(bufferInfo, 5_000L)
                    if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        if (!muxerStarted) {
                            audioTrackIndex = audioMuxer.addTrack(audioCodec.outputFormat)
                            audioMuxer.start()
                            muxerStarted = true
                        }
                    } else if (outIndex >= 0) {
                        val outBuf = audioCodec.getOutputBuffer(outIndex)
                        if (outBuf != null) {
                            if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                                bufferInfo.size = 0
                            }
                            if (bufferInfo.size > 0 && muxerStarted) {
                                outBuf.position(bufferInfo.offset)
                                outBuf.limit(bufferInfo.offset + bufferInfo.size)
                                audioMuxer.writeSampleData(audioTrackIndex, outBuf, bufferInfo)
                            }
                        }
                        audioCodec.releaseOutputBuffer(outIndex, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputDone = true
                        }
                    }
                }
            }

            if (muxerStarted) {
                audioMuxer.stop()
            }
            muxerStarted
        } catch (_: Exception) {
            false
        } finally {
            try { audioCodec?.stop() } catch (_: Exception) {}
            try { audioCodec?.release() } catch (_: Exception) {}
            try { audioMuxer?.release() } catch (_: Exception) {}
        }
    }

    private fun muxVideoAndAudio(videoFile: File, audioFile: File, outFile: File) {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        val muxer = MediaMuxer(outFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            videoExtractor.setDataSource(videoFile.absolutePath)
            var vTrack = -1
            for (i in 0 until videoExtractor.trackCount) {
                val fmt = videoExtractor.getTrackFormat(i)
                if (fmt.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) {
                    videoExtractor.selectTrack(i)
                    vTrack = muxer.addTrack(fmt)
                    break
                }
            }

            audioExtractor.setDataSource(audioFile.absolutePath)
            var aTrack = -1
            for (i in 0 until audioExtractor.trackCount) {
                val fmt = audioExtractor.getTrackFormat(i)
                if (fmt.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    audioExtractor.selectTrack(i)
                    aTrack = muxer.addTrack(fmt)
                    break
                }
            }

            muxer.start()
            val sampleBuf = ByteBuffer.allocate(512 * 1024)
            val info = MediaCodec.BufferInfo()

            if (vTrack >= 0) {
                while (true) {
                    sampleBuf.clear()
                    val size = videoExtractor.readSampleData(sampleBuf, 0)
                    if (size < 0) break
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = videoExtractor.sampleTime
                    info.flags = mapExtractorFlags(videoExtractor.sampleFlags)
                    muxer.writeSampleData(vTrack, sampleBuf, info)
                    videoExtractor.advance()
                }
            }

            if (aTrack >= 0) {
                while (true) {
                    sampleBuf.clear()
                    val size = audioExtractor.readSampleData(sampleBuf, 0)
                    if (size < 0) break
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = audioExtractor.sampleTime
                    info.flags = mapExtractorFlags(audioExtractor.sampleFlags)
                    muxer.writeSampleData(aTrack, sampleBuf, info)
                    audioExtractor.advance()
                }
            }

            muxer.stop()
        } finally {
            videoExtractor.release()
            audioExtractor.release()
            muxer.release()
        }
    }

    private fun mapExtractorFlags(extractorFlags: Int): Int {
        var flags = 0
        if ((extractorFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
            flags = flags or MediaCodec.BUFFER_FLAG_KEY_FRAME
        }
        return flags
    }

    private fun exportToAndroidGallery(sourceFile: File, displayName: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        return try {
            val safeName = if (displayName.endsWith(".mp4", ignoreCase = true)) {
                displayName
            } else {
                "$displayName.mp4"
            }
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, safeName)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/Paradox")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                ?: return null
            resolver.openOutputStream(uri)?.use { outStream ->
                FileInputStream(sourceFile).use { inStream ->
                    inStream.copyTo(outStream)
                }
            }
            val done = ContentValues().apply {
                put(MediaStore.Video.Media.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
            uri.toString()
        } catch (_: Exception) {
            null
        }
    }

    private fun releaseVideoObjectsOnly() {
        try { encoder?.stop() } catch (_: Exception) {}
        try { encoder?.release() } catch (_: Exception) {}
        encoder = null

        try { inputSurface?.release() } catch (_: Exception) {}
        inputSurface = null

        if (videoMuxerStarted) {
            try { videoMuxer?.stop() } catch (_: Exception) {}
        }
        try { videoMuxer?.release() } catch (_: Exception) {}
        videoMuxer = null
        videoMuxerStarted = false
        videoTrackIndex = -1

        frameBitmap?.recycle()
        frameBitmap = null
    }

    private fun cleanupInternal() {
        releaseVideoObjectsOnly()
        if (tempVideoPath.isNotEmpty()) {
            try { File(tempVideoPath).delete() } catch (_: Exception) {}
            tempVideoPath = ""
        }
    }

    private fun postSuccess(result: MethodChannel.Result, data: Any?) {
        mainHandler.post { result.success(data) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }
}
