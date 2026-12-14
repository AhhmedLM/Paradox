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
import android.os.HandlerThread
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max

/**
 * Hardware-accelerated native Android MP4 (H.264/AVC + Stereo AAC-LC) encoder
 * with a concurrent multi-frame pipeline:
 *
 * 1. Flutter renders multiple frames concurrently and streams raw RGBA bytes
 *    over a zero-copy `BinaryMessenger` channel (`com.paradox.studio/video_frame_stream`).
 * 2. A parallel thread pool copies incoming frames into pooled ARGB bitmaps
 *    while a dedicated surface feeder thread draws frames in strict sequence onto
 *    MediaCodec's hardware Surface.
 * 3. Asynchronous `MediaCodec.Callback` drains encoded H.264 packets into
 *    `MediaMuxer` simultaneously on its own HandlerThread.
 * 4. Audio tracks (WAV, MP3, M4A, AAC, OGG, FLAC, etc.) are decoded, resampled,
 *    and encoded into stereo AAC-LC in parallel on a separate worker thread, then
 *    timestamp-interleaved into the final MP4 and published to Movies/Paradox.
 */
class NativeVideoEncoder(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "ParadoxVideoEncoder"
    }

    private val controlExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val audioExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val probeExecutor: ExecutorService = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    private val codecCallbackLock = Any()
    private val feedLock = Object()

    @Volatile
    private var encoder: MediaCodec? = null
    @Volatile
    private var inputSurface: Surface? = null
    @Volatile
    private var videoMuxer: MediaMuxer? = null
    private var videoTrackIndex = -1
    private var videoMuxerStarted = false

    private var codecCallbackThread: HandlerThread? = null
    @Volatile
    private var prepPool: ExecutorService? = null
    private var surfaceFeederExecutor: ExecutorService? = null
    private var feedLoopFuture: Future<*>? = null
    private var audioFuture: Future<AudioMixResult>? = null

    @Volatile
    private var rawBufferPool: ArrayBlockingQueue<ByteBuffer>? = null
    @Volatile
    private var bitmapPool: ArrayBlockingQueue<Bitmap>? = null
    private val readyBitmaps = HashMap<Long, Bitmap>()

    private val nextSubmittedSeq = AtomicLong(0L)
    private val currentSessionId = AtomicLong(0L)
    private var nextExpectedFeedSeq = 0L
    private var feedingFinishRequested = false
    private val cancelled = AtomicBoolean(false)
    private val videoReleaseRequested = AtomicBoolean(false)

    private var eosLatch: CountDownLatch? = null
    @Volatile
    private var asyncEncoderError: Throwable? = null
    @Volatile
    private var feederFatalError: Throwable? = null

    private var outputPath: String = ""
    private var tempVideoPath: String = ""
    private var tempParallelAudioFile: File? = null
    @Volatile
    private var width: Int = 1280
    @Volatile
    private var height: Int = 720
    @Volatile
    private var fps: Int = 30
    private var emittedFrames: Long = 0
    private var requestedAudioClipsCount: Int = 0
    private var audioRequested: Boolean = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probeAudioFile" -> {
                val filePath = call.argument<String>("filePath")
                val bucketCount = (call.argument<Int>("bucketCount") ?: 72).coerceIn(16, 256)
                if (filePath.isNullOrEmpty()) {
                    result.error("INVALID_AUDIO_PATH", "Missing filePath", null)
                    return
                }
                probeExecutor.execute {
                    try {
                        val info = NativeAudioMixer.probeAudioFile(context, filePath, bucketCount)
                        postSuccess(result, info)
                    } catch (e: Exception) {
                        postError(result, "PROBE_AUDIO_FAILED", e.message ?: "Failed to probe audio")
                    }
                }
            }

            "startVideoEncoding" -> {
                val outPath = call.argument<String>("outputPath") ?: ""
                val w = ((call.argument<Int>("width") ?: 1280) / 2) * 2
                val h = ((call.argument<Int>("height") ?: 720) / 2) * 2
                val f = (call.argument<Int>("fps") ?: 30).coerceIn(12, 60)
                val bitrate = (call.argument<Int>("bitrate") ?: 8_000_000).coerceIn(1_000_000, 40_000_000)
                val poolSize = (call.argument<Int>("poolSize") ?: 6).coerceIn(6, 10)
                val includeAudio = call.argument<Boolean>("includeAudio") ?: false
                val rangeStart = (call.argument<Number>("rangeStart")?.toDouble()) ?: 0.0
                val rangeEnd = (call.argument<Number>("rangeEnd")?.toDouble()) ?: 0.0
                val rawClips = call.argument<List<Map<String, Any?>>>("audioClips") ?: emptyList()
                val clipSpecs = parseClipSpecs(rawClips)

                controlExecutor.execute {
                    try {
                        startEncodingInternal(
                            outPath = outPath,
                            w = w,
                            h = h,
                            f = f,
                            bitrate = bitrate,
                            poolSize = poolSize,
                            includeAudio = includeAudio,
                            rangeStart = rangeStart,
                            rangeEnd = rangeEnd,
                            audioClips = clipSpecs,
                        )
                        postSuccess(
                            result,
                            mapOf(
                                "ok" to true,
                                "width" to width,
                                "height" to height,
                                "binaryStreamSupported" to true,
                                "parallelAudioStarted" to (audioFuture != null),
                            )
                        )
                    } catch (e: Exception) {
                        Log.e(TAG, "startVideoEncoding failed: ${e.message}", e)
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
                if (cancelled.get() || encoder == null) {
                    result.error("ENCODER_INACTIVE", "Encoder is not active", null)
                    return
                }
                val expectedBytes = width * height * 4
                if (rgbaBytes.size < expectedBytes) {
                    result.error("INVALID_FRAME", "Expected $expectedBytes RGBA bytes, got ${rgbaBytes.size}", null)
                    return
                }

                val rawBuf = acquireRawBuffer(expectedBytes)
                rawBuf.clear()
                rawBuf.put(rgbaBytes, 0, expectedBytes)
                rawBuf.flip()
                val seq = nextSubmittedSeq.getAndIncrement()
                val session = currentSessionId.get()

                submitPreparedFrame(session, seq, rawBuf) { ok, errMsg ->
                    if (ok) {
                        postSuccess(result, true)
                    } else {
                        postError(result, "ENCODE_FRAME_FAILED", errMsg ?: "Failed to encode frame")
                    }
                }
            }

            "finishVideoEncoding" -> {
                val pcmAudioPath = call.argument<String>("pcmAudioPath")
                val sampleRate = call.argument<Int>("sampleRate") ?: 44100
                val channels = call.argument<Int>("channels") ?: 1
                val saveToGallery = call.argument<Boolean>("saveToGallery") ?: true
                val galleryDisplayName = call.argument<String>("galleryDisplayName") ?: "paradox_video.mp4"

                controlExecutor.execute {
                    try {
                        val info = finishEncodingInternal(
                            pcmAudioPath = pcmAudioPath,
                            sampleRate = sampleRate,
                            channels = channels,
                            saveToGallery = saveToGallery,
                            galleryDisplayName = galleryDisplayName,
                        )
                        postSuccess(result, info)
                    } catch (e: Exception) {
                        Log.e(TAG, "finishVideoEncoding failed: ${e.message}", e)
                        cleanupInternal()
                        postError(result, "ENCODE_FINISH_FAILED", e.message ?: "Failed to finalize MP4")
                    }
                }
            }

            "cancelVideoEncoding" -> {
                cancelled.set(true)
                currentSessionId.incrementAndGet()
                synchronized(feedLock) {
                    feedLock.notifyAll()
                }
                controlExecutor.execute {
                    cleanupInternal()
                    postSuccess(result, true)
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun sendBinaryReply(
        reply: BinaryMessenger.BinaryReply,
        ok: Boolean,
        errorMessage: String? = null,
    ) {
        val trimmed = if (!ok && !errorMessage.isNullOrBlank()) {
            errorMessage.trim().take(240)
        } else {
            ""
        }
        val errBytes = if (trimmed.isNotEmpty()) {
            trimmed.toByteArray(Charsets.UTF_8)
        } else {
            ByteArray(0)
        }
        val buf = ByteBuffer.allocateDirect(1 + errBytes.size)
        buf.put(if (ok) 1.toByte() else 0.toByte())
        if (errBytes.isNotEmpty()) {
            buf.put(errBytes)
        }
        // IMPORTANT: Flutter's DartMessenger.Reply uses ByteBuffer.position() as the reply
        // length (not limit). Never call flip() before reply.reply(buf)!
        mainHandler.post { reply.reply(buf) }
    }

    /**
     * Zero-copy binary frame ingestion handler invoked by Flutter's `BinaryMessenger`
     * on the platform main thread. Copies the incoming direct/byte RGBA buffer and
     * immediately offloads pixel conversion and GPU Surface submission to worker threads.
     */
    fun onBinaryFrameMessage(message: ByteBuffer?, reply: BinaryMessenger.BinaryReply) {
        if (message == null) {
            sendBinaryReply(reply, false, "Empty frame buffer")
            return
        }
        if (cancelled.get() || encoder == null) {
            sendBinaryReply(reply, false, "Encoder is not active")
            return
        }
        asyncEncoderError?.let {
            sendBinaryReply(reply, false, "Video encoder error: ${it.message ?: it.javaClass.simpleName}")
            return
        }
        feederFatalError?.let {
            sendBinaryReply(reply, false, "Frame feeder error: ${it.message ?: it.javaClass.simpleName}")
            return
        }

        val expectedBytes = width * height * 4
        if (message.remaining() < expectedBytes) {
            sendBinaryReply(reply, false, "Frame buffer size mismatch (${message.remaining()} < $expectedBytes)")
            return
        }

        val rawBuf = acquireRawBuffer(expectedBytes)
        rawBuf.clear()
        val dup = message.slice()
        dup.limit(expectedBytes)
        rawBuf.put(dup)
        rawBuf.flip()

        val seq = nextSubmittedSeq.getAndIncrement()
        val session = currentSessionId.get()
        submitPreparedFrame(session, seq, rawBuf) { ok, errMsg ->
            sendBinaryReply(reply, ok, errMsg)
        }
    }

    private fun acquireRawBuffer(expectedBytes: Int): ByteBuffer {
        val pooled = rawBufferPool?.poll()
        return if (pooled != null && pooled.capacity() >= expectedBytes) {
            pooled
        } else {
            ByteBuffer.allocateDirect(expectedBytes)
        }
    }

    private fun returnRawBuffer(rawBuf: ByteBuffer) {
        rawBuf.clear()
        rawBufferPool?.offer(rawBuf)
    }

    private fun submitPreparedFrame(
        session: Long,
        seq: Long,
        rawBuf: ByteBuffer,
        onComplete: (Boolean, String?) -> Unit,
    ) {
        val pool = prepPool
        if (pool == null || cancelled.get() || session != currentSessionId.get()) {
            returnRawBuffer(rawBuf)
            onComplete(false, "Encoder pool stopped")
            return
        }

        pool.execute {
            try {
                if (cancelled.get() || session != currentSessionId.get() ||
                    asyncEncoderError != null || feederFatalError != null
                ) {
                    returnRawBuffer(rawBuf)
                    onComplete(false, asyncEncoderError?.message ?: feederFatalError?.message ?: "Cancelled")
                    return@execute
                }

                val bmp = bitmapPool?.poll(5, TimeUnit.SECONDS)
                    ?: Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                rawBuf.rewind()
                bmp.copyPixelsFromBuffer(rawBuf)
                returnRawBuffer(rawBuf)

                synchronized(feedLock) {
                    if (cancelled.get() || session != currentSessionId.get()) {
                        if (bitmapPool?.offer(bmp) != true) bmp.recycle()
                        onComplete(false, "Cancelled")
                        return@execute
                    }
                    readyBitmaps[seq] = bmp
                    feedLock.notifyAll()
                }
                onComplete(true, null)
            } catch (e: Exception) {
                if (session == currentSessionId.get()) {
                    Log.e(TAG, "Frame prep error on seq=$seq: ${e.message}", e)
                    feederFatalError = e
                    synchronized(feedLock) { feedLock.notifyAll() }
                }
                onComplete(false, e.message)
            }
        }
    }

    private fun startEncodingInternal(
        outPath: String,
        w: Int,
        h: Int,
        f: Int,
        bitrate: Int,
        poolSize: Int,
        includeAudio: Boolean,
        rangeStart: Double,
        rangeEnd: Double,
        audioClips: List<AudioClipSpec>,
    ) {
        cleanupInternal()

        val session = currentSessionId.incrementAndGet()
        cancelled.set(false)
        videoReleaseRequested.set(false)
        asyncEncoderError = null
        feederFatalError = null

        width = w.coerceAtLeast(160)
        height = h.coerceAtLeast(90)
        fps = f
        outputPath = outPath
        emittedFrames = 0
        nextSubmittedSeq.set(0L)
        nextExpectedFeedSeq = 0L
        feedingFinishRequested = false
        audioRequested = includeAudio
        requestedAudioClipsCount = audioClips.size

        val outFile = File(outputPath)
        outFile.parentFile?.mkdirs()
        val stamp = System.currentTimeMillis()
        tempVideoPath = File(outFile.parentFile, ".tmp_video_$stamp.mp4").absolutePath

        val rawPool = ArrayBlockingQueue<ByteBuffer>(poolSize)
        val bmpPool = ArrayBlockingQueue<Bitmap>(poolSize)
        val expectedBytes = width * height * 4
        val prefill = poolSize
        for (i in 0 until prefill) {
            rawPool.offer(ByteBuffer.allocateDirect(expectedBytes))
            bmpPool.offer(Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888))
        }
        rawBufferPool = rawPool
        bitmapPool = bmpPool

        val cbThread = HandlerThread("ParadoxH264Drain").apply { start() }
        codecCallbackThread = cbThread
        val cbHandler = Handler(cbThread.looper)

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
        val latch = CountDownLatch(1)
        eosLatch = latch

        val muxer = MediaMuxer(tempVideoPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        synchronized(codecCallbackLock) {
            videoMuxer = muxer
            videoTrackIndex = -1
            videoMuxerStarted = false
        }

        val useAsyncCallback = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
        if (useAsyncCallback) {
            codec.setCallback(
                object : MediaCodec.Callback() {
                    override fun onInputBufferAvailable(codec: MediaCodec, index: Int) {
                        // Surface-input mode does not use ByteBuffer input queues.
                    }

                    override fun onOutputBufferAvailable(
                        codec: MediaCodec,
                        index: Int,
                        info: MediaCodec.BufferInfo,
                    ) {
                        synchronized(codecCallbackLock) {
                            if (cancelled.get() || videoReleaseRequested.get() || session != currentSessionId.get()) return
                            try {
                                val encodedData = codec.getOutputBuffer(index)
                                if (encodedData != null) {
                                    if ((info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                                        info.size = 0
                                    }
                                    if (info.size > 0 && videoMuxerStarted) {
                                        encodedData.position(info.offset)
                                        encodedData.limit(info.offset + info.size)
                                        info.presentationTimeUs = (emittedFrames * 1_000_000L) / fps.toLong()
                                        videoMuxer?.writeSampleData(videoTrackIndex, encodedData, info)
                                        emittedFrames++
                                    }
                                }
                                codec.releaseOutputBuffer(index, false)
                                if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                    eosLatch?.countDown()
                                }
                            } catch (e: Exception) {
                                Log.e(TAG, "Async output callback error: ${e.message}", e)
                                asyncEncoderError = e
                                eosLatch?.countDown()
                            }
                        }
                    }

                    override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) {
                        if (session != currentSessionId.get()) return
                        Log.e(TAG, "MediaCodec async error: ${e.message}", e)
                        asyncEncoderError = e
                        eosLatch?.countDown()
                    }

                    override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {
                        synchronized(codecCallbackLock) {
                            if (cancelled.get() || videoReleaseRequested.get() || session != currentSessionId.get()) return
                            if (!videoMuxerStarted) {
                                videoTrackIndex = muxer.addTrack(format)
                                muxer.start()
                                videoMuxerStarted = true
                            }
                        }
                    }
                },
                cbHandler,
            )
        }

        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = codec.createInputSurface()
        encoder = codec
        inputSurface = surface
        codec.start()

        val workerThreads = Runtime.getRuntime().availableProcessors().coerceIn(2, 4)
        prepPool = Executors.newFixedThreadPool(workerThreads)
        val feeder = Executors.newSingleThreadExecutor()
        surfaceFeederExecutor = feeder
        feedLoopFuture = feeder.submit {
            runSurfaceFeederLoop(session = session, useAsyncCallback = useAsyncCallback)
        }

        // Start parallel audio decoding, mixing & AAC encoding immediately while video renders!
        if (includeAudio && audioClips.isNotEmpty() && rangeEnd > rangeStart + 0.05) {
            val parallelAudioOut = File(outFile.parentFile, ".tmp_audio_parallel_$stamp.m4a")
            tempParallelAudioFile = parallelAudioOut
            audioFuture = audioExecutor.submit<AudioMixResult> {
                NativeAudioMixer.mixAndEncodeClipsToAacM4a(
                    context = context,
                    clips = audioClips,
                    rangeStart = rangeStart,
                    rangeEnd = rangeEnd,
                    outM4a = parallelAudioOut,
                    sampleRate = NativeAudioMixer.DEFAULT_SAMPLE_RATE,
                    channels = NativeAudioMixer.DEFAULT_CHANNELS,
                    isCancelled = { cancelled.get() || session != currentSessionId.get() },
                )
            }
        }
    }

    private fun runSurfaceFeederLoop(session: Long, useAsyncCallback: Boolean) {
        var useHardwareCanvas = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
        try {
            while (!cancelled.get() && session == currentSessionId.get()) {
                var nextBmp: Bitmap? = null
                synchronized(feedLock) {
                    while (!cancelled.get() && session == currentSessionId.get() && asyncEncoderError == null) {
                        val available = readyBitmaps.remove(nextExpectedFeedSeq)
                        if (available != null) {
                            nextBmp = available
                            nextExpectedFeedSeq++
                            break
                        }
                        if (feedingFinishRequested && nextExpectedFeedSeq >= nextSubmittedSeq.get()) {
                            return
                        }
                        feedLock.wait(250L)
                    }
                }

                val bmp = nextBmp ?: break
                val surface = inputSurface
                try {
                    if (surface == null) break
                    val canvas = if (useHardwareCanvas) {
                        try {
                            surface.lockHardwareCanvas()
                        } catch (e: Exception) {
                            Log.w(TAG, "lockHardwareCanvas unsupported on codec surface, falling back to lockCanvas: ${e.message}")
                            useHardwareCanvas = false
                            surface.lockCanvas(null)
                        }
                    } else {
                        surface.lockCanvas(null)
                    }
                    try {
                        canvas.drawBitmap(bmp, 0f, 0f, null)
                    } finally {
                        surface.unlockCanvasAndPost(canvas)
                    }
                } finally {
                    if (bitmapPool?.offer(bmp) != true) {
                        bmp.recycle()
                    }
                }

                if (!useAsyncCallback) {
                    encoder?.let { drainVideoEncoderSync(it, endOfStream = false) }
                }
            }
        } catch (e: Exception) {
            if (!cancelled.get() && session == currentSessionId.get()) {
                Log.e(TAG, "Surface feeder error: ${e.message}", e)
                feederFatalError = e
            }
        }
    }

    private fun drainVideoEncoderSync(codec: MediaCodec, endOfStream: Boolean) {
        val muxer = videoMuxer ?: return
        val bufferInfo = MediaCodec.BufferInfo()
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
                    if (infoValidSample(bufferInfo) && videoMuxerStarted) {
                        encodedData.position(bufferInfo.offset)
                        encodedData.limit(bufferInfo.offset + bufferInfo.size)
                        bufferInfo.presentationTimeUs = (emittedFrames * 1_000_000L) / fps.toLong()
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

    private fun infoValidSample(info: MediaCodec.BufferInfo): Boolean = info.size > 0

    private fun finishEncodingInternal(
        pcmAudioPath: String?,
        sampleRate: Int,
        channels: Int,
        saveToGallery: Boolean,
        galleryDisplayName: String,
    ): Map<String, Any?> {
        val codec = encoder ?: throw IllegalStateException("Encoder not active")

        synchronized(feedLock) {
            feedingFinishRequested = true
            feedLock.notifyAll()
        }
        feedLoopFuture?.get(90, TimeUnit.SECONDS)

        feederFatalError?.let { throw IllegalStateException("Frame preparation failed: ${it.message}", it) }
        asyncEncoderError?.let { throw IllegalStateException("Video encoder failed: ${it.message}", it) }

        codec.signalEndOfInputStream()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val completed = eosLatch?.await(30, TimeUnit.SECONDS) ?: true
            if (!completed) {
                Log.w(TAG, "Timed out waiting for MediaCodec async EOS latch; finalizing available frames.")
            }
        } else {
            drainVideoEncoderSync(codec, endOfStream = true)
        }

        asyncEncoderError?.let { throw IllegalStateException("Video encoder failed at EOS: ${it.message}", it) }

        val finishedTempVideo = File(tempVideoPath)
        val finalOutFile = File(outputPath)

        // Release video encoder & muxer before muxing audio
        releaseVideoObjectsOnly()

        var tempFallbackAudioFile: File? = null
        var audioIncluded = false
        var audioClipsMixed = 0
        var audioErrorMsg: String? = null

        try {
            var readyAudioFile: File? = null
            val parallelFuture = audioFuture
            if (parallelFuture != null) {
                val mixResult = parallelFuture.get()
                if (mixResult.success && mixResult.outputFile != null &&
                    mixResult.outputFile.exists() && mixResult.outputFile.length() > 0
                ) {
                    readyAudioFile = mixResult.outputFile
                    audioClipsMixed = mixResult.clipsMixed
                } else {
                    audioErrorMsg = mixResult.errorMessage ?: "تعذر معالجة مسارات الصوت."
                }
            } else if (!pcmAudioPath.isNullOrEmpty()) {
                val pcmFile = File(pcmAudioPath)
                if (pcmFile.exists() && pcmFile.length() > 0) {
                    val outM4a = File(finalOutFile.parentFile, ".tmp_audio_${System.currentTimeMillis()}.m4a")
                    tempFallbackAudioFile = outM4a
                    val res = NativeAudioMixer.encodePcmFileToAacM4a(pcmFile, outM4a, sampleRate, channels)
                    if (res.success && outM4a.exists() && outM4a.length() > 0) {
                        readyAudioFile = outM4a
                        audioClipsMixed = 1
                    } else {
                        audioErrorMsg = res.errorMessage ?: "فشل ترميز الصوت."
                    }
                }
            }

            if (!finishedTempVideo.exists() || finishedTempVideo.length() <= 0L) {
                throw IllegalStateException("Encoded video stream is empty (emittedFrames=$emittedFrames)")
            }

            if (readyAudioFile != null) {
                muxVideoAndAudio(finishedTempVideo, readyAudioFile, finalOutFile)
                audioIncluded = true
            } else {
                finishedTempVideo.copyTo(finalOutFile, overwrite = true)
                if (audioRequested && requestedAudioClipsCount > 0 && audioErrorMsg == null) {
                    audioErrorMsg = "تعذر دمج مسارات الصوت."
                }
            }
        } finally {
            finishedTempVideo.delete()
            tempFallbackAudioFile?.delete()
            tempParallelAudioFile?.delete()
            tempParallelAudioFile = null
            audioFuture = null
        }

        var galleryUriString: String? = null
        if (saveToGallery && finalOutFile.exists()) {
            galleryUriString = exportToAndroidGallery(finalOutFile, galleryDisplayName)
        }

        return mapOf(
            "outputPath" to finalOutFile.absolutePath,
            "galleryUri" to galleryUriString,
            "fileSizeBytes" to finalOutFile.length(),
            "encodedFrames" to emittedFrames,
            "audioIncluded" to audioIncluded,
            "audioClipsCount" to audioClipsMixed,
            "audioError" to audioErrorMsg,
        )
    }

    private fun muxVideoAndAudio(videoFile: File, audioFile: File, outFile: File) {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        val muxer = MediaMuxer(outFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            videoExtractor.setDataSource(videoFile.absolutePath)
            var vTrack = -1
            var maxInputSize = 2 * 1024 * 1024
            for (i in 0 until videoExtractor.trackCount) {
                val fmt = videoExtractor.getTrackFormat(i)
                if (fmt.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) {
                    videoExtractor.selectTrack(i)
                    vTrack = muxer.addTrack(fmt)
                    if (fmt.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        maxInputSize = max(maxInputSize, fmt.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE))
                    }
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
                    if (fmt.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        maxInputSize = max(maxInputSize, fmt.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE))
                    }
                    break
                }
            }

            muxer.start()
            val sampleBuf = ByteBuffer.allocateDirect(maxInputSize)
            val info = MediaCodec.BufferInfo()

            var vActive = vTrack >= 0 && videoExtractor.sampleTrackIndex >= 0
            var aActive = aTrack >= 0 && audioExtractor.sampleTrackIndex >= 0
            var lastVideoPts = -1L
            var lastAudioPts = -1L

            // Interleave video and audio samples cleanly in ascending timestamp order
            while (vActive || aActive) {
                val vPtsRaw = if (vActive) videoExtractor.sampleTime else Long.MAX_VALUE
                val aPtsRaw = if (aActive) audioExtractor.sampleTime else Long.MAX_VALUE
                val pickVideo = vActive && (!aActive || vPtsRaw <= aPtsRaw)

                sampleBuf.clear()
                if (pickVideo) {
                    val size = videoExtractor.readSampleData(sampleBuf, 0)
                    if (size < 0) {
                        vActive = false
                        continue
                    }
                    var pts = vPtsRaw.coerceAtLeast(0L)
                    if (pts <= lastVideoPts) pts = lastVideoPts + 1L
                    lastVideoPts = pts
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = pts
                    info.flags = mapExtractorFlags(videoExtractor.sampleFlags)
                    muxer.writeSampleData(vTrack, sampleBuf, info)
                    videoExtractor.advance()
                    vActive = videoExtractor.sampleTrackIndex >= 0
                } else {
                    val size = audioExtractor.readSampleData(sampleBuf, 0)
                    if (size < 0) {
                        aActive = false
                        continue
                    }
                    var pts = aPtsRaw.coerceAtLeast(0L)
                    if (pts <= lastAudioPts) pts = lastAudioPts + 1L
                    lastAudioPts = pts
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = pts
                    info.flags = mapExtractorFlags(audioExtractor.sampleFlags)
                    muxer.writeSampleData(aTrack, sampleBuf, info)
                    audioExtractor.advance()
                    aActive = audioExtractor.sampleTrackIndex >= 0
                }
            }

            muxer.stop()
        } finally {
            try { videoExtractor.release() } catch (_: Exception) {}
            try { audioExtractor.release() } catch (_: Exception) {}
            try { muxer.release() } catch (_: Exception) {}
        }
    }

    private fun parseClipSpecs(rawList: List<Map<String, Any?>>): List<AudioClipSpec> {
        val out = ArrayList<AudioClipSpec>(rawList.size)
        for (item in rawList) {
            val path = item["path"] as? String ?: continue
            if (path.isEmpty()) continue
            val startTime = (item["startTime"] as? Number)?.toDouble() ?: 0.0
            val duration = (item["duration"] as? Number)?.toDouble() ?: 0.0
            val trimStart = (item["trimStart"] as? Number)?.toDouble() ?: 0.0
            val volume = (item["volume"] as? Number)?.toDouble() ?: 1.0
            val fadeIn = (item["fadeIn"] as? Number)?.toDouble() ?: 0.0
            val fadeOut = (item["fadeOut"] as? Number)?.toDouble() ?: 0.0
            if (duration > 0.05) {
                out.add(
                    AudioClipSpec(
                        path = path,
                        startTime = startTime,
                        duration = duration,
                        trimStart = trimStart,
                        volume = volume,
                        fadeIn = fadeIn,
                        fadeOut = fadeOut,
                    )
                )
            }
        }
        return out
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
        videoReleaseRequested.set(true)
        synchronized(codecCallbackLock) {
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
        }

        try { codecCallbackThread?.quitSafely() } catch (_: Exception) {}
        codecCallbackThread = null

        prepPool?.shutdownNow()
        prepPool = null

        feedLoopFuture?.cancel(true)
        feedLoopFuture = null
        surfaceFeederExecutor?.shutdownNow()
        surfaceFeederExecutor = null

        synchronized(feedLock) {
            for (bmp in readyBitmaps.values) {
                try { bmp.recycle() } catch (_: Exception) {}
            }
            readyBitmaps.clear()
        }
        bitmapPool?.forEach { bmp ->
            try { bmp.recycle() } catch (_: Exception) {}
        }
        bitmapPool?.clear()
        bitmapPool = null
        rawBufferPool?.clear()
        rawBufferPool = null
    }

    private fun cleanupInternal() {
        cancelled.set(true)
        synchronized(feedLock) { feedLock.notifyAll() }
        audioFuture?.cancel(true)
        audioFuture = null
        releaseVideoObjectsOnly()

        if (tempVideoPath.isNotEmpty()) {
            try { File(tempVideoPath).delete() } catch (_: Exception) {}
            tempVideoPath = ""
        }
        tempParallelAudioFile?.let {
            try { it.delete() } catch (_: Exception) {}
        }
        tempParallelAudioFile = null
        eosLatch = null
    }

    private fun postSuccess(result: MethodChannel.Result, data: Any?) {
        mainHandler.post { result.success(data) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }
}
