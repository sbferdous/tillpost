package org.tillpost.app

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.ToneGenerator
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// FragmentActivity: the fingerprint/face prompt (local_auth) needs it
class MainActivity : FlutterFragmentActivity() {
    // Scanner beep: one generator for the app's life (creating one per scan can fail on some phones).
    private val tones by lazy { ToneGenerator(AudioManager.STREAM_MUSIC, 90) }

    // What the Money widget was tapped for ("spent", "received", "open"); Dart collects it on start/resume.
    private var widgetAction: String? = null
    private val printer by lazy { BtPrinter(this) }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == BtPrinter.PERMISSION_REQUEST) printer.onPermission(grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        widgetAction = intent?.getStringExtra(MoneyWidget.EXTRA)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.getStringExtra(MoneyWidget.EXTRA)?.let { widgetAction = it }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tillpost/beep").setMethodCallHandler { call, result ->
            val ok = call.argument<Boolean>("ok") ?: true
            runCatching {
                if (ok) tones.startTone(ToneGenerator.TONE_PROP_BEEP, 120) else tones.startTone(ToneGenerator.TONE_SUP_ERROR, 350)
            }
            result.success(null)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tillpost/widget").setMethodCallHandler { call, result ->
            val prefs = getSharedPreferences(MoneyWidget.PREFS, Context.MODE_PRIVATE)
            when (call.method) {
                "update" -> {
                    val e = prefs.edit()
                    for (k in listOf("label", "balance", "today", "updated", "spent", "received")) e.putString(k, call.argument<String>(k) ?: "")
                    e.apply()
                    MoneyWidget.refreshAll(this)
                    result.success(null)
                }
                "masked" -> result.success(prefs.getBoolean("masked", false))
                "setMasked" -> {
                    prefs.edit().putBoolean("masked", call.argument<Boolean>("masked") ?: false).apply()
                    MoneyWidget.refreshAll(this)
                    result.success(null)
                }
                "takeAction" -> {
                    result.success(widgetAction)
                    widgetAction = null
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tillpost/bt_print").setMethodCallHandler { call, result ->
            if (call.method == "abort") { printer.abort(); result.success(null) } else printer.onMethodCall(call, result)
        }
        // In-app updates: Dart downloads the APK into cacheDir/updates, then asks Android to install it.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tillpost/installer").setMethodCallHandler { call, result ->
            when (call.method) {
                "cacheDir" -> result.success(cacheDir.absolutePath)
                "install" -> {
                    val apk = File(call.argument<String>("path") ?: "")
                    if (!apk.exists()) {
                        result.error("missing", "APK not found", null)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                        // One-time: let Tillpost install updates ("Install unknown apps").
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                        result.success("needs-permission")
                    } else {
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                        startActivity(
                            Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success("started")
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
