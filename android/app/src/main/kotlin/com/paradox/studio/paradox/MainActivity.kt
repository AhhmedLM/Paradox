package com.paradox.studio.paradox

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val videoEncoder = NativeVideoEncoder(applicationContext)

        MethodChannel(
            messenger,
            "com.paradox.studio/video_encoder"
        ).setMethodCallHandler(videoEncoder)

        messenger.setMessageHandler(
            "com.paradox.studio/video_frame_stream",
            videoEncoder::onBinaryFrameMessage
        )
    }
}
