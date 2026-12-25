package lk.maga.maga

import android.content.pm.PackageManager
import android.os.Build
import android.speech.tts.TextToSpeech
import android.view.WindowManager
import android.media.AudioAttributes
import java.util.Locale
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    private var voice: TextToSpeech? = null
    private var ready = false
    private var pending: String? = null

    private fun say(text: String) {
        pending = text
        if (voice == null) {
            voice = TextToSpeech(applicationContext) { status ->
                runOnUiThread {
                    val engine = voice ?: return@runOnUiThread
                    ready = status == TextToSpeech.SUCCESS &&
                        engine.setLanguage(Locale.ENGLISH) >= TextToSpeech.LANG_AVAILABLE
                    if (ready) {
                        engine.setAudioAttributes(AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                        pending?.let { say(it) }
                    } else {
                        pending = null
                        voice?.shutdown()
                        voice = null
                    }
                }
            }
        } else if (ready) {
            pending = null
            voice?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "maga-turn")
        }
    }

    private fun silence() {
        pending = null
        voice?.stop()
    }

    override fun onPause() {
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        silence()
        super.onPause()
    }

    override fun onDestroy() {
        silence()
        voice?.shutdown()
        voice = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Read the system switch independently of Google Play Services.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lk.maga.maga/location")
            .setMethodCallHandler { call, result ->
                if (call.method == "enabled") {
                    val manager = getSystemService(android.location.LocationManager::class.java)
                    result.success(manager?.let {
                        androidx.core.location.LocationManagerCompat.isLocationEnabled(it)
                    })
                } else result.notImplemented()
            }
        UpdateInstaller(this).register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lk.maga.maga/guidance")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "awake" -> {
                        if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    "say" -> say(call.arguments as String)
                    "silence" -> silence()
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lk.maga.maga/google")
            .setMethodCallHandler { call, result ->
                if (call.method != "configuration") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val key = getString(R.string.routes_api_key)
                val configured = resources.getBoolean(R.bool.maps_configured)
                val headers = if (configured && key.isNotBlank()) {
                    mapOf(
                        "X-Goog-Api-Key" to key,
                        "X-Android-Package" to packageName,
                        "X-Android-Cert" to signingFingerprint()
                    )
                } else emptyMap()
                result.success(mapOf("maps" to configured, "headers" to headers))
            }
    }

    @Suppress("DEPRECATION")
    private fun signingFingerprint(): String {
        val signature = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                .signingInfo!!.apkContentsSigners.first()
        } else {
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
                .signatures!!.first()
        }
        return MessageDigest.getInstance("SHA-1").digest(signature.toByteArray())
            .joinToString("") { "%02X".format(it) }
    }
}
