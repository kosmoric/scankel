package com.argonforge.argon_scanner

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var fastImageProcessor: FastImageProcessor? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val processor = FastImageProcessor(this)
        fastImageProcessor = processor
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "scankel/fast_image",
        ).setMethodCallHandler(processor)
    }

    override fun onDestroy() {
        fastImageProcessor?.dispose()
        fastImageProcessor = null
        super.onDestroy()
    }
}
