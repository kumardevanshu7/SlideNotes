package com.arigatolabs.slide_notes

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val SECURITY_CHANNEL = "com.arigatolabs.slide_notes/security"
        private const val OTA_CHANNEL = "com.arigatolabs.slide_notes/ota"
        private const val OTA_EVENTS_CHANNEL = "com.arigatolabs.slide_notes/ota_events"
        private const val LOCKSCREEN_CHANNEL = "com.arigatolabs.slide_notes/lockscreen"
        private const val BRANDING_CHANNEL = "com.arigatolabs.slide_notes/branding"
        private const val LOCKSCREEN_CHANNEL_ID_LEGACY = "slide_notes_lockscreen"
        private const val LOCKSCREEN_CHANNEL_ID = "slide_notes_lockscreen_v2"
        private const val LOCKSCREEN_NOTIFICATION_ID = 4401
        private const val NOTIF_PERM_REQ_CODE = 4402
        private const val CHECKOUT_REQ_CODE = 4403
        private const val KEY_ALIAS = "slide_notes_hw_key_v1"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    }

    private lateinit var otaManager: OtaUpdateManager
    private var pendingNotifPermResult: MethodChannel.Result? = null
    private var pendingCheckoutResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        otaManager = OtaUpdateManager(applicationContext)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SECURITY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecureScreen" -> {
                        val secure = call.argument<Boolean>("secure") ?: false
                        runOnUiThread {
                            if (secure) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                        }
                        result.success(null)
                    }
                    "wrapKey" -> {
                        val plainB64 = call.argument<String>("plainBase64")
                        if (plainB64 == null) {
                            result.error("INVALID_ARGS", "Missing plainBase64", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(wrapWithKeystore(plainB64))
                        } catch (e: Exception) {
                            result.error("KEYSTORE_ERROR", e.message, null)
                        }
                    }
                    "unwrapKey" -> {
                        val wrappedB64 = call.argument<String>("wrappedBase64")
                        if (wrappedB64 == null) {
                            result.error("INVALID_ARGS", "Missing wrappedBase64", null)
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(unwrapWithKeystore(wrappedB64))
                        } catch (e: Exception) {
                            result.error("KEYSTORE_ERROR", e.message, null)
                        }
                    }
                    "openExternalUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        if (!url.startsWith("https://github.com/") &&
                            !url.startsWith("https://objects.githubusercontent.com/")) {
                            result.error("INVALID_URL", "Only GitHub HTTPS URLs are permitted", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_URL_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, OTA_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    otaManager.setEventSink { payload ->
                        events?.success(payload)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    otaManager.setEventSink(null)
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, OTA_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstalledVersion" -> {
                        val (code, name) = otaManager.getInstalledVersion()
                        result.success(
                            mapOf(
                                "versionCode" to code,
                                "versionName" to name
                            )
                        )
                    }
                    "consumeJustUpdated" -> {
                        result.success(otaManager.consumeJustUpdated())
                    }
                    "checkForUpdate" -> {
                        val repo = call.argument<String>("githubRepo")
                        val liveSite = call.argument<String>("liveSiteBaseUrl")
                        otaManager.checkForUpdate(repo, liveSite) { outcome ->
                            outcome.fold(
                                onSuccess = { map -> result.success(map) },
                                onFailure = { err ->
                                    result.error(
                                        "OTA_CHECK_FAILED",
                                        err.message ?: "Update check failed",
                                        null
                                    )
                                }
                            )
                        }
                    }
                    "downloadAndInstall" -> {
                        @Suppress("UNCHECKED_CAST")
                        val infoMap = call.argument<Map<String, Any?>>("info") ?: emptyMap()
                        val repo = call.argument<String>("githubRepo")
                        val liveSite = call.argument<String>("liveSiteBaseUrl")
                        otaManager.downloadAndInstall(infoMap, repo, liveSite)
                        result.success(true)
                    }
                    "openInstallPermissionSettings" -> {
                        otaManager.openInstallPermissionSettings()
                        result.success(null)
                    }
                    "retryInstallPending" -> {
                        result.success(otaManager.retryInstallPending())
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOCKSCREEN_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "updateLockScreenChecklist" -> {
                        val title = call.argument<String>("title") ?: "Checklist"
                        val doneCount = call.argument<Int>("doneCount") ?: 0
                        val totalCount = call.argument<Int>("totalCount") ?: 0
                        @Suppress("UNCHECKED_CAST")
                        val items = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
                        val outcome = showLockScreenChecklist(title, doneCount, totalCount, items)
                        result.success(outcome)
                    }
                    "clearLockScreenChecklist" -> {
                        clearLockScreenChecklist()
                        result.success(null)
                    }
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                            result.success(true)
                        } else if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
                            result.success(true)
                        } else {
                            pendingNotifPermResult?.success(false)
                            pendingNotifPermResult = result
                            requestPermissions(
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                NOTIF_PERM_REQ_CODE
                            )
                        }
                    }
                    "openNotificationSettings" -> {
                        openLockScreenNotificationSettings()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BRANDING_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setLauncherIconPro" -> {
                        val isPro = call.argument<Boolean>("isPro") ?: false
                        try {
                            val changed = applyLauncherIconPro(isPro)
                            result.success(changed)
                        } catch (e: Exception) {
                            result.error("ICON_SWITCH_ERR", e.message, null)
                        }
                    }
                    "isLauncherIconPro" -> {
                        val proComp = ComponentName(packageName, "$packageName.MainActivityPro")
                        val enabled = applicationContext.packageManager
                            .getComponentEnabledSetting(proComp) ==
                            PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                        result.success(enabled)
                    }
                    "openExternalUrl" -> {
                        val rawUrl = call.argument<String>("url")?.trim().orEmpty()
                        result.success(openExternalUrl(rawUrl))
                    }
                    "openCashfreeCheckout" -> {
                        val checkoutUrl = call.argument<String>("url")?.trim().orEmpty()
                        if (!checkoutUrl.startsWith("https://slidenotes.vercel.app/")) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        pendingCheckoutResult?.success(false)
                        pendingCheckoutResult = result
                        val intent = Intent(this, CashfreeCheckoutActivity::class.java).apply {
                            putExtra(CashfreeCheckoutActivity.EXTRA_CHECKOUT_URL, checkoutUrl)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, CHECKOUT_REQ_CODE)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun openExternalUrl(rawUrl: String): Boolean {
        if (rawUrl.isEmpty()) return false
        val uri = try {
            Uri.parse(rawUrl)
        } catch (_: Exception) {
            return false
        }
        val scheme = uri.scheme?.lowercase() ?: return false
        val allowed = setOf("https", "http", "upi", "phonepe", "paytmmp", "tez", "gpay")
        if (scheme !in allowed) return false
        return try {
            val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun applyLauncherIconPro(isPro: Boolean): Boolean {
        val pm = applicationContext.packageManager
        val defaultComp = ComponentName(packageName, "$packageName.MainActivityDefault")
        val proComp = ComponentName(packageName, "$packageName.MainActivityPro")
        val targetEnable = if (isPro) proComp else defaultComp
        val targetDisable = if (isPro) defaultComp else proComp

        val enableState = pm.getComponentEnabledSetting(targetEnable)
        val disableState = pm.getComponentEnabledSetting(targetDisable)
        val alreadyEnabled = enableState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
            (!isPro &&
                enableState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT &&
                disableState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
        val otherDisabled = disableState == PackageManager.COMPONENT_ENABLED_STATE_DISABLED ||
            (!isPro &&
                enableState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT &&
                disableState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)

        if (alreadyEnabled && otherDisabled) {
            return false
        }

        // Enable target alias first so there is always an active LAUNCHER activity
        pm.setComponentEnabledSetting(
            targetEnable,
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP
        )
        pm.setComponentEnabledSetting(
            targetDisable,
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP
        )
        return true
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIF_PERM_REQ_CODE) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotifPermResult?.success(granted)
            pendingNotifPermResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == CHECKOUT_REQ_CODE) {
            pendingCheckoutResult?.success(resultCode == RESULT_OK)
            pendingCheckoutResult = null
        }
    }

    private fun showLockScreenChecklist(
        title: String,
        doneCount: Int,
        totalCount: Int,
        items: List<Map<String, Any?>>
    ): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            return "PERMISSION_NEEDED"
        }

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Remove old IMPORTANCE_LOW channel (hidden on lock screen on OxygenOS/ColorOS/OneUI)
            if (manager.getNotificationChannel(LOCKSCREEN_CHANNEL_ID_LEGACY) != null) {
                manager.deleteNotificationChannel(LOCKSCREEN_CHANNEL_ID_LEGACY)
            }
            val existing = manager.getNotificationChannel(LOCKSCREEN_CHANNEL_ID)
            if (existing == null || existing.importance < NotificationManager.IMPORTANCE_DEFAULT) {
                if (existing != null) {
                    manager.deleteNotificationChannel(LOCKSCREEN_CHANNEL_ID)
                }
                val channel = NotificationChannel(
                    LOCKSCREEN_CHANNEL_ID,
                    "Lock Screen Checklists",
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply {
                    description = "Shows your pinned checklist clearly on the Android lock screen."
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }

        val firstPending = items.firstOrNull { it["checked"] != true }?.get("text")?.toString()?.trim()
        val remaining = (totalCount - doneCount).coerceAtLeast(0)
        val summaryLine = when {
            remaining == 0 && totalCount > 0 -> "All $totalCount tasks completed ✓"
            !firstPending.isNullOrEmpty() && remaining > 1 -> "☐ $firstPending  (+${remaining - 1} more)"
            !firstPending.isNullOrEmpty() -> "☐ $firstPending"
            else -> "$doneCount/$totalCount completed • $remaining left"
        }

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, piFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, LOCKSCREEN_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
                .setPriority(Notification.PRIORITY_DEFAULT)
                .setSound(null)
        }

        val inbox = Notification.InboxStyle()
            .setBigContentTitle("$title ($doneCount/$totalCount)")
            .setSummaryText("Slide Notes • Pinned Checklist")
        for (item in items) {
            val text = (item["text"] as? String)?.trim().orEmpty()
            val checked = item["checked"] == true
            if (text.isNotEmpty()) {
                val prefix = if (checked) "☑" else "☐"
                inbox.addLine("$prefix  $text")
            }
        }

        val isProIcon = applicationContext.packageManager.getComponentEnabledSetting(
            ComponentName(packageName, "$packageName.MainActivityPro")
        ) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        val largeLogoRes = if (isProIcon) {
            R.drawable.ic_slidenotes_logo_pro
        } else {
            R.drawable.ic_slidenotes_logo
        }
        val largeBitmap = try {
            BitmapFactory.decodeResource(resources, largeLogoRes)
        } catch (_: Exception) {
            null
        }

        val notifBuilder = builder
            .setSmallIcon(R.drawable.ic_notif_slidenotes)
            .setColor(if (isProIcon) 0xFF7C5CFF.toInt() else 0xFF0A84FF.toInt())
            .setContentTitle("$title ($doneCount/$totalCount)")
            .setContentText(summaryLine)
            .setStyle(inbox)
            .setOngoing(false)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setCategory(Notification.CATEGORY_REMINDER)
            .setContentIntent(pendingIntent)
        if (largeBitmap != null) {
            notifBuilder.setLargeIcon(largeBitmap)
        }
        val notification = notifBuilder.build()

        manager.notify(LOCKSCREEN_NOTIFICATION_ID, notification)
        return "UPDATED"
    }

    private fun openLockScreenNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                putExtra(Settings.EXTRA_CHANNEL_ID, LOCKSCREEN_CHANNEL_ID)
            }
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", packageName, null)
            }
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }

    private fun clearLockScreenChecklist() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(LOCKSCREEN_NOTIFICATION_ID)
    }

    override fun onResume() {
        super.onResume()
        if (::otaManager.isInitialized) {
            otaManager.onHostResume()
        }
    }

    private fun getOrCreateSecretKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            throw UnsupportedOperationException("Android Keystore AES requires API 23+")
        }

        val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGen.init(spec)
        return keyGen.generateKey()
    }

    private fun wrapWithKeystore(plainBase64: String): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return "RAW:$plainBase64"
        }
        val plainBytes = Base64.decode(plainBase64, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plainBytes)
        val combined = ByteArray(1 + iv.size + ciphertext.size)
        combined[0] = iv.size.toByte()
        System.arraycopy(iv, 0, combined, 1, iv.size)
        System.arraycopy(ciphertext, 0, combined, 1 + iv.size, ciphertext.size)
        return "AKS1:${Base64.encodeToString(combined, Base64.NO_WRAP)}"
    }

    private fun unwrapWithKeystore(wrappedPayload: String): String {
        if (wrappedPayload.startsWith("RAW:")) {
            return wrappedPayload.removePrefix("RAW:")
        }
        if (!wrappedPayload.startsWith("AKS1:")) {
            throw IllegalArgumentException("Unknown wrapped key format")
        }
        val combined = Base64.decode(wrappedPayload.removePrefix("AKS1:"), Base64.NO_WRAP)
        val ivLen = combined[0].toInt() and 0xFF
        val iv = combined.copyOfRange(1, 1 + ivLen)
        val ciphertext = combined.copyOfRange(1 + ivLen, combined.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val spec = GCMParameterSpec(128, iv)
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateSecretKey(), spec)
        val plainBytes = cipher.doFinal(ciphertext)
        return Base64.encodeToString(plainBytes, Base64.NO_WRAP)
    }
}
