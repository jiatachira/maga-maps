package lk.maga.maga

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

@Suppress("DEPRECATION")
class UpdateInstaller(private val activity: Activity) {
    private val apk = File(activity.cacheDir, "updates/maga.apk")
    private val manager = activity.packageManager
    private val flags = if (Build.VERSION.SDK_INT >= 28)
        PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES

    private fun PackageInfo.signers() = if (Build.VERSION.SDK_INT >= 28)
        signingInfo?.apkContentsSigners?.toSet() else signatures?.toSet()

    private fun PackageInfo.code() = if (Build.VERSION.SDK_INT >= 28)
        longVersionCode else versionCode.toLong()

    private fun verify(version: String?) {
        val installed = manager.getPackageInfo(activity.packageName, flags)
        val update = requireNotNull(manager.getPackageArchiveInfo(apk.path, flags))
        require(update.packageName == installed.packageName)
        require(version != null && update.versionName == version && update.code() > installed.code())
        val trusted = installed.signers()
        require(!trusted.isNullOrEmpty() && trusted == update.signers())
    }

    private fun launch(): String {
        if (Build.VERSION.SDK_INT >= 26 && !manager.canRequestPackageInstalls()) {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + activity.packageName)))
            return "permission"
        }
        val uri = FileProvider.getUriForFile(activity, activity.packageName + ".updates", apk)
        activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        })
        return "installer"
    }

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "lk.maga.maga/updates").setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> result.success(mapOf(
                    "path" to apk.path,
                    "catalog" to File(activity.noBackupFilesDir, "places").path,
                    "version" to manager.getPackageInfo(activity.packageName, 0).versionName
                ))
                "install" -> {
                    val version = call.argument<String>("version")
                    thread {
                        val valid = runCatching { verify(version) }.isSuccess
                        activity.runOnUiThread {
                            if (!valid) {
                                result.error("invalid", "Untrusted or incompatible APK", null)
                            } else {
                                runCatching { launch() }
                                    .onSuccess { result.success(it) }
                                    .onFailure { result.error("unavailable", "Installer unavailable", null) }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
