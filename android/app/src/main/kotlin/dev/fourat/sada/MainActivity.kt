package dev.fourat.sada

import android.app.ActivityManager
import android.content.Context
import android.os.StatFs
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Device facts the model manager needs before it offers or starts a
        // download: total RAM (is this model too big for the phone?) and free
        // storage (will the file fit?).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sada/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "totalRam" -> {
                    val info = ActivityManager.MemoryInfo()
                    (getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(info)
                    result.success(info.totalMem)
                }
                "freeBytes" -> {
                    val path = call.argument<String>("path") ?: filesDir.path
                    try {
                        result.success(StatFs(path).availableBytes)
                    } catch (e: IllegalArgumentException) {
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
