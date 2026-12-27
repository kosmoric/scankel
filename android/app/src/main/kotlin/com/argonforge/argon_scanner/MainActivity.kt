package com.argonforge.argon_scanner

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var fastImageProcessor: FastImageProcessor? = null
    private var nativeOcrEngine: NativeOcrEngine? = null
    private var nativePdfTools: NativePdfTools? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        val processor = FastImageProcessor(this)
        fastImageProcessor = processor
        MethodChannel(messenger, "scankel/fast_image")
            .setMethodCallHandler(processor)

        val ocr = NativeOcrEngine()
        nativeOcrEngine = ocr
        MethodChannel(messenger, "scankel/native_ocr")
            .setMethodCallHandler(ocr)

        val pdf = NativePdfTools(applicationContext)
        nativePdfTools = pdf
        MethodChannel(messenger, "scankel/native_pdf")
            .setMethodCallHandler(pdf)
    }

    override fun onDestroy() {
        fastImageProcessor?.dispose()
        fastImageProcessor = null
        nativeOcrEngine?.dispose()
        nativeOcrEngine = null
        nativePdfTools?.dispose()
        nativePdfTools = null
        super.onDestroy()
    }
}
