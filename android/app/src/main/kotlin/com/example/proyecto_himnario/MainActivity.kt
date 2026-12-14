package com.example.proyecto_himnario

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import java.security.MessageDigest
import com.google.android.play.core.appupdate.AppUpdateManager
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.InstallStateUpdatedListener
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.InstallStatus
import com.google.android.play.core.install.model.UpdateAvailability
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val BROWSER_CHANNEL = "org.iump.himnario2026/browser"
    private val UPDATE_CHANNEL = "org.iump.himnario2026/app_update"
    private val DEVICE_ID_CHANNEL = "org.iump.himnario2026/device_id"
    private val UPDATE_REQUEST_CODE = 5107

    private lateinit var appUpdateManager: AppUpdateManager
    private var updateChannel: MethodChannel? = null
    private var pendingUpdateResult: MethodChannel.Result? = null

    private val installStateListener = InstallStateUpdatedListener { state ->
        if (state.installStatus() == InstallStatus.DOWNLOADED) {
            runOnUiThread {
                updateChannel?.invokeMethod("onUpdateDownloaded", null)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        appUpdateManager = AppUpdateManagerFactory.create(this)
        appUpdateManager.registerListener(installStateListener)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BROWSER_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "openInBrowser") {
                val url = call.argument<String>("url")
                if (url != null) {
                    try {
                        val uri = Uri.parse(url)
                        val browserQuery = Intent(Intent.ACTION_VIEW, Uri.parse("https://"))
                        val resolveInfos = packageManager.queryIntentActivities(browserQuery, 0)

                        var targetPackage: String? = null
                        for (info in resolveInfos) {
                            val pkg = info.activityInfo.packageName
                            if (pkg != packageName) {
                                targetPackage = pkg
                                if (pkg.contains("chrome") || pkg.contains("sbrowser")) {
                                    break
                                }
                            }
                        }

                        val intent = Intent(Intent.ACTION_VIEW, uri)
                        intent.addCategory(Intent.CATEGORY_BROWSABLE)
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

                        if (targetPackage != null) {
                            intent.setPackage(targetPackage)
                            startActivity(intent)
                        } else {
                            val chooser = Intent.createChooser(intent, "Abrir en navegador")
                            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(chooser)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                } else {
                    result.error("INVALID_URL", "URL is null", null)
                }
            } else {
                result.notImplemented()
            }
        }

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
        updateChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "checkForUpdate" -> {
                    appUpdateManager.appUpdateInfo
                        .addOnSuccessListener { info ->
                            result.success(
                                mapOf(
                                    "updateAvailable" to (info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE),
                                    "downloaded" to (info.installStatus() == InstallStatus.DOWNLOADED),
                                    "immediateAllowed" to info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE),
                                    "flexibleAllowed" to info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE),
                                    "availableVersionCode" to info.availableVersionCode(),
                                )
                            )
                        }
                        .addOnFailureListener { e ->
                            result.error("CHECK_FAILED", e.message ?: "Error al consultar Google Play", null)
                        }
                }

                "startImmediateUpdate" -> {
                    startPlayUpdateFlow(AppUpdateType.IMMEDIATE, result)
                }

                "startFlexibleUpdate" -> {
                    startPlayUpdateFlow(AppUpdateType.FLEXIBLE, result)
                }

                "completeFlexibleUpdate" -> {
                    appUpdateManager.completeUpdate()
                        .addOnSuccessListener { result.success(true) }
                        .addOnFailureListener { e ->
                            result.error("COMPLETE_FAILED", e.message ?: "No se pudo aplicar la actualización", null)
                        }
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_ID_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStableDeviceId" -> {
                    try {
                        val androidId = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
                        if (!androidId.isNullOrBlank() && androidId != "9774d56d682e549c") {
                            val digest = MessageDigest.getInstance("SHA-256")
                                .digest("himnario_iump_android_v1:$androidId".toByteArray(Charsets.UTF_8))
                            val hex = digest.joinToString("") { "%02x".format(it) }.take(24)
                            result.success("and_$hex")
                        } else {
                            result.success(null)
                        }
                    } catch (_: Exception) {
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startPlayUpdateFlow(updateType: Int, result: MethodChannel.Result) {
        if (pendingUpdateResult != null) {
            result.error("IN_PROGRESS", "Ya hay una actualización en curso", null)
            return
        }
        appUpdateManager.appUpdateInfo
            .addOnSuccessListener { info ->
                val availability = info.updateAvailability()
                val canStart = (availability == UpdateAvailability.UPDATE_AVAILABLE ||
                    availability == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS) &&
                    info.isUpdateTypeAllowed(updateType)
                if (!canStart) {
                    result.success("not_available")
                    return@addOnSuccessListener
                }
                try {
                    pendingUpdateResult = result
                    val options = AppUpdateOptions.newBuilder(updateType).build()
                    val started = appUpdateManager.startUpdateFlowForResult(
                        info,
                        this,
                        options,
                        UPDATE_REQUEST_CODE
                    )
                    if (!started) {
                        pendingUpdateResult = null
                        result.success("not_started")
                    }
                } catch (e: Exception) {
                    pendingUpdateResult = null
                    result.error("FLOW_FAILED", e.message ?: "Error iniciando actualización", null)
                }
            }
            .addOnFailureListener { e ->
                result.error("CHECK_FAILED", e.message ?: "Error consultando Google Play", null)
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == UPDATE_REQUEST_CODE) {
            val res = pendingUpdateResult
            pendingUpdateResult = null
            if (res != null) {
                when (resultCode) {
                    Activity.RESULT_OK -> res.success("ok")
                    Activity.RESULT_CANCELED -> res.success("canceled")
                    else -> res.success("failed_$resultCode")
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        if (!::appUpdateManager.isInitialized) return
        appUpdateManager.appUpdateInfo.addOnSuccessListener { info ->
            if (info.installStatus() == InstallStatus.DOWNLOADED) {
                updateChannel?.invokeMethod("onUpdateDownloaded", null)
            } else if (info.updateAvailability() == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS) {
                try {
                    val options = AppUpdateOptions.newBuilder(AppUpdateType.IMMEDIATE).build()
                    appUpdateManager.startUpdateFlowForResult(info, this, options, UPDATE_REQUEST_CODE)
                } catch (_: Exception) {
                }
            }
        }
    }

    override fun onDestroy() {
        if (::appUpdateManager.isInitialized) {
            appUpdateManager.unregisterListener(installStateListener)
        }
        super.onDestroy()
    }
}
