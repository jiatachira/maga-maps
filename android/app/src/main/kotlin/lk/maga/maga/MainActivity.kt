package lk.maga.maga

import android.content.pm.PackageManager
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.PowerManager
import android.speech.RecognizerIntent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.view.Surface
import io.flutter.plugin.common.EventChannel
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

    private val sensors by lazy { getSystemService(SENSOR_SERVICE) as SensorManager }
    private var compassSink: EventChannel.EventSink? = null
    private val compass = object : SensorEventListener {
        val matrix = FloatArray(9)
        val rotated = FloatArray(9)
        val angles = FloatArray(3)
        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        override fun onSensorChanged(event: SensorEvent) {
            if (event.accuracy == SensorManager.SENSOR_STATUS_UNRELIABLE) {
                compassSink?.success(null)
                return
            }
            SensorManager.getRotationMatrixFromVector(matrix, event.values)
            val (x,y) = when (windowManager.defaultDisplay.rotation) {
                Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
                Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
                Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
                else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
            }
            SensorManager.remapCoordinateSystem(matrix, x, y, rotated)
            SensorManager.getOrientation(rotated, angles)
            compassSink?.success(Math.toDegrees(angles[0].toDouble()))
        }
    }
    private fun startCompass() {
        if (compassSink == null) return
        sensors.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)?.let {
            sensors.registerListener(compass, it, SensorManager.SENSOR_DELAY_UI)
        }
    }
    private var lux: Float? = null
    private var listening = false
    private var speech: MethodChannel.Result? = null
    private val light = object : SensorEventListener {
        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        override fun onSensorChanged(event: SensorEvent) {
            lux = event.values.firstOrNull()?.takeIf { it.isFinite() && it >= 0 }
        }
    }
    private fun monitor(enable: Boolean) {
        if (enable == listening) return
        listening = enable
        lux = null
        if (!enable) sensors.unregisterListener(light)
        else sensors.getDefaultSensor(Sensor.TYPE_LIGHT)?.let {
            sensors.registerListener(light, it, SensorManager.SENSOR_DELAY_NORMAL)
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 4213) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        speech?.success(if (resultCode == RESULT_OK)
            data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull() else null)
        speech = null
    }
    override fun onResume() {
        super.onResume()
        startCompass()
    }
    override fun onPause() {
        monitor(false)
        sensors.unregisterListener(compass)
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
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "lk.maga.maga/compass")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    compassSink = events
                    startCompass()
                }
                override fun onCancel(arguments: Any?) {
                    sensors.unregisterListener(compass)
                    compassSink = null
                }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lk.maga.maga/assist")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "sample" -> {
                            monitor(true)
                            val battery = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                            val status = battery?.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
                            val percent = (getSystemService(BATTERY_SERVICE) as BatteryManager)
                                .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
                            val heat = if (Build.VERSION.SDK_INT >= 29)
                                (getSystemService(POWER_SERVICE) as PowerManager).currentThermalStatus else null
                            result.success(mapOf("lux" to lux?.toDouble(), "percent" to percent,
                                "lightSensor" to (sensors.getDefaultSensor(Sensor.TYPE_LIGHT) != null),
                                "charging" to (status == BatteryManager.BATTERY_STATUS_CHARGING ||
                                    status == BatteryManager.BATTERY_STATUS_FULL), "thermal" to heat))
                        }
                        "stop" -> { monitor(false); result.success(null) }
                        "share" -> {
                            val send = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, call.arguments as String)
                            }
                            startActivity(Intent.createChooser(send, "Share route"))
                            result.success(null)
                        }
                        "speak" -> {
                            if (speech != null) { result.success(null); return@setMethodCallHandler }
                            speech = result
                            startActivityForResult(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                                .putExtra(RecognizerIntent.EXTRA_PROMPT, "Where to?"), 4213)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    if (call.method == "speak") speech = null
                    result.error("Unavailable", "Feature unavailable on this device", null)
                }
            }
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
