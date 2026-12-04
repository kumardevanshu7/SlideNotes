package com.arigatolabs.slide_notes

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.FileProvider
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.concurrent.Executors

data class OtaReleaseEntry(
    val versionCode: Long,
    val versionName: String,
    val updatedAt: String,
    val points: List<String>
)

data class OtaVersionInfo(
    val versionCode: Long,
    val versionName: String,
    val apkUrl: String,
    val notes: String,
    val updatedAt: String,
    val mirrorSource: String,
    val missedReleases: List<OtaReleaseEntry>
) {
    fun toMap(currentCode: Long, currentName: String): Map<String, Any?> {
        return mapOf(
            "currentVersionCode" to currentCode,
            "currentVersionName" to currentName,
            "versionCode" to versionCode,
            "versionName" to versionName,
            "apkUrl" to apkUrl,
            "notes" to notes,
            "updatedAt" to updatedAt,
            "mirrorSource" to mirrorSource,
            "hasUpdate" to (versionCode > currentCode),
            "releases" to missedReleases.map { r ->
                mapOf(
                    "versionCode" to r.versionCode,
                    "versionName" to r.versionName,
                    "updatedAt" to r.updatedAt,
                    "points" to r.points
                )
            }
        )
    }
}

class OtaUpdateManager(private val context: Context) {

    companion object {
        const val GITHUB_OWNER = "kumardevanshu7"
        const val GITHUB_REPO = "SlideNotes"
        const val GITHUB_BRANCH = "main"
        const val LIVE_SITE_BASE_URL = "" // Optional mirror, e.g. "https://slidenotes.vercel.app"
        const val APK_FILE_NAME = "SlideNotes.apk"

        private const val PREFS_NAME = "slide_notes_ota_prefs"
        private const val KEY_LAST_VERSION_CODE = "last_launched_version_code"
        private const val MIN_VALID_APK_BYTES = 1_000_000L
        private const val BUFFER_SIZE = 16 * 1024
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()

    @Volatile
    private var eventSink: ((Map<String, Any?>) -> Unit)? = null

    @Volatile
    private var pendingApkFile: File? = null

    @Volatile
    private var pendingUpdateInfo: OtaVersionInfo? = null

    @Volatile
    private var isDownloading = false

    fun setEventSink(sink: ((Map<String, Any?>) -> Unit)?) {
        eventSink = sink
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.invoke(payload)
        }
    }

    fun getInstalledVersion(): Pair<Long, String> {
        val code = BuildConfig.VERSION_CODE.toLong()
        val name = BuildConfig.VERSION_NAME ?: "1.0.0"
        return code to name
    }

    fun consumeJustUpdated(): Map<String, Any?>? {
        val (currentCode, currentName) = getInstalledVersion()
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val lastCode = prefs.getLong(KEY_LAST_VERSION_CODE, 0L)
        if (lastCode <= 0L) {
            prefs.edit().putLong(KEY_LAST_VERSION_CODE, currentCode).apply()
            return null
        }
        if (currentCode > lastCode) {
            prefs.edit().putLong(KEY_LAST_VERSION_CODE, currentCode).apply()
            return mapOf(
                "previousVersionCode" to lastCode,
                "versionCode" to currentCode,
                "versionName" to currentName
            )
        }
        return null
    }

    fun checkForUpdate(
        githubRepoOverride: String?,
        liveSiteOverride: String?,
        callback: (Result<Map<String, Any?>>) -> Unit
    ) {
        executor.execute {
            try {
                val repo = if (!githubRepoOverride.isNullOrBlank()) {
                    githubRepoOverride.trim()
                } else {
                    "$GITHUB_OWNER/$GITHUB_REPO"
                }
                val liveBase = (liveSiteOverride ?: LIVE_SITE_BASE_URL).trim().trimEnd('/')
                val (currentCode, currentName) = getInstalledVersion()
                val cb = System.currentTimeMillis()

                val mirrors = mutableListOf<Pair<String, String>>()
                mirrors.add(
                    "GitHub API" to
                        "https://api.github.com/repos/$repo/contents/public/apk/version.json?ref=$GITHUB_BRANCH&cb=$cb"
                )
                if (liveBase.isNotEmpty() && liveBase.startsWith("https://")) {
                    mirrors.add("Live Site" to "$liveBase/apk/version.json?cb=$cb")
                }
                mirrors.add(
                    "GitHub Raw" to
                        "https://raw.githubusercontent.com/$repo/$GITHUB_BRANCH/public/apk/version.json?cb=$cb"
                )
                mirrors.add(
                    "jsDelivr CDN" to
                        "https://cdn.jsdelivr.net/gh/$repo@$GITHUB_BRANCH/public/apk/version.json?cb=$cb"
                )
                mirrors.add(
                    "GitHub Raw (apk/)" to
                        "https://raw.githubusercontent.com/$repo/$GITHUB_BRANCH/apk/version.json?cb=$cb"
                )

                var bestInfo: OtaVersionInfo? = null
                var lastErr: Exception? = null

                for ((label, url) in mirrors) {
                    try {
                        val rawJson = fetchManifestString(url, isGithubApi = label == "GitHub API")
                        val parsed = parseManifest(rawJson, label, currentCode)
                        if (bestInfo == null || parsed.versionCode > bestInfo.versionCode) {
                            bestInfo = parsed
                        }
                        if (parsed.versionCode > currentCode) {
                            // Stop early as soon as a newer version is verified
                            bestInfo = parsed
                            break
                        }
                    } catch (e: Exception) {
                        lastErr = e
                    }
                }

                if (bestInfo == null) {
                    throw lastErr ?: IllegalStateException("Could not reach any OTA update mirror.")
                }

                val map = bestInfo.toMap(currentCode, currentName)
                mainHandler.post { callback(Result.success(map)) }
            } catch (e: Exception) {
                mainHandler.post { callback(Result.failure(e)) }
            }
        }
    }

    private fun fetchManifestString(urlStr: String, isGithubApi: Boolean): String {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 7000
            readTimeout = 8000
            useCaches = false
            setRequestProperty("Cache-Control", "no-cache, no-store, max-age=0")
            setRequestProperty("Pragma", "no-cache")
            setRequestProperty("User-Agent", "SlideNotes-OTA/${BuildConfig.VERSION_NAME}")
            if (isGithubApi) {
                setRequestProperty("Accept", "application/vnd.github.raw+json")
            } else {
                setRequestProperty("Accept", "application/json")
            }
        }
        try {
            val code = conn.responseCode
            if (code !in 200..299) {
                throw IllegalStateException("HTTP $code from $urlStr")
            }
            val contentType = (conn.contentType ?: "").lowercase(Locale.US)
            if (contentType.contains("text/html")) {
                throw IllegalStateException("Unexpected HTML response instead of JSON")
            }
            return conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } finally {
            conn.disconnect()
        }
    }

    private fun parseManifest(
        rawJson: String,
        mirrorSource: String,
        currentCode: Long
    ): OtaVersionInfo {
        val obj = JSONObject(rawJson)
        val remoteCode = obj.optLong("versionCode", 0L)
        val remoteName = obj.optString("versionName", "1.0.0").trim()
        val apkUrl = obj.optString("apkUrl", "").trim()
        val notes = obj.optString("notes", "").trim()
        val updatedAt = obj.optString("updatedAt", "").trim()

        val parsedReleases = mutableListOf<OtaReleaseEntry>()
        val releasesArr: JSONArray? = obj.optJSONArray("releases")
        if (releasesArr != null) {
            for (i in 0 until releasesArr.length()) {
                val item = releasesArr.optJSONObject(i) ?: continue
                val rCode = item.optLong("versionCode", 0L)
                if (rCode <= currentCode || rCode > remoteCode) continue
                val rName = item.optString("versionName", "")
                val rDate = item.optString("updatedAt", "")
                val pts = mutableListOf<String>()
                val ptsArr = item.optJSONArray("points")
                if (ptsArr != null) {
                    for (j in 0 until ptsArr.length()) {
                        val p = ptsArr.optString(j, "").trim()
                        if (p.isNotEmpty()) pts.add(p)
                    }
                }
                parsedReleases.add(
                    OtaReleaseEntry(
                        versionCode = rCode,
                        versionName = rName,
                        updatedAt = rDate,
                        points = pts
                    )
                )
            }
        }

        // Sort descending (latest first, older skipped versions below)
        parsedReleases.sortByDescending { it.versionCode }

        // Fallback if releases[] is missing and an update exists
        if (parsedReleases.isEmpty() && remoteCode > currentCode) {
            val fallbackPoints = notes
                .split(Regex("[\n•;]+"))
                .map { it.trim() }
                .filter { it.isNotEmpty() }
            parsedReleases.add(
                OtaReleaseEntry(
                    versionCode = remoteCode,
                    versionName = remoteName,
                    updatedAt = updatedAt,
                    points = if (fallbackPoints.isNotEmpty()) {
                        fallbackPoints
                    } else {
                        listOf("New Slide Notes update available (v$remoteName)")
                    }
                )
            )
        }

        return OtaVersionInfo(
            versionCode = remoteCode,
            versionName = remoteName,
            apkUrl = apkUrl,
            notes = notes,
            updatedAt = updatedAt,
            mirrorSource = mirrorSource,
            missedReleases = parsedReleases
        )
    }

    fun downloadAndInstall(
        infoMap: Map<String, Any?>,
        githubRepoOverride: String?,
        liveSiteOverride: String?
    ) {
        if (isDownloading) return
        isDownloading = true

        executor.execute {
            try {
                val remoteCode = (infoMap["versionCode"] as? Number)?.toLong() ?: 0L
                val remoteName = (infoMap["versionName"] as? String) ?: "1.0.0"
                val manifestApkUrl = (infoMap["apkUrl"] as? String)?.trim() ?: ""
                val notes = (infoMap["notes"] as? String) ?: ""
                val updatedAt = (infoMap["updatedAt"] as? String) ?: ""
                val mirrorSource = (infoMap["mirrorSource"] as? String) ?: ""

                val info = OtaVersionInfo(
                    versionCode = remoteCode,
                    versionName = remoteName,
                    apkUrl = manifestApkUrl,
                    notes = notes,
                    updatedAt = updatedAt,
                    mirrorSource = mirrorSource,
                    missedReleases = emptyList()
                )

                val repo = if (!githubRepoOverride.isNullOrBlank()) {
                    githubRepoOverride.trim()
                } else {
                    "$GITHUB_OWNER/$GITHUB_REPO"
                }
                val liveBase = (liveSiteOverride ?: LIVE_SITE_BASE_URL).trim().trimEnd('/')

                // Clear old ota folder before downloading
                val otaDir = File(context.cacheDir, "ota")
                if (otaDir.exists()) {
                    otaDir.deleteRecursively()
                }
                otaDir.mkdirs()

                val cb = System.currentTimeMillis()
                val candidates = linkedMapOf<String, String>()
                if (liveBase.isNotEmpty() && liveBase.startsWith("https://")) {
                    candidates["Live Site"] = "$liveBase/apk/$APK_FILE_NAME?cb=$cb"
                }
                if (manifestApkUrl.startsWith("https://")) {
                    val sep = if (manifestApkUrl.contains("?")) "&" else "?"
                    candidates["Manifest URL"] = "$manifestApkUrl${sep}cb=$cb"
                }
                candidates["GitHub Raw"] =
                    "https://raw.githubusercontent.com/$repo/$GITHUB_BRANCH/public/apk/$APK_FILE_NAME?cb=$cb"
                candidates["jsDelivr CDN"] =
                    "https://cdn.jsdelivr.net/gh/$repo@$GITHUB_BRANCH/public/apk/$APK_FILE_NAME?cb=$cb"
                candidates["GitHub Raw (apk/)"] =
                    "https://raw.githubusercontent.com/$repo/$GITHUB_BRANCH/apk/$APK_FILE_NAME?cb=$cb"

                var verifiedApk: File? = null
                var lastErr: Exception? = null

                for ((label, apkUrl) in candidates) {
                    val targetFile = File(otaDir, "update.apk")
                    if (targetFile.exists()) targetFile.delete()

                    try {
                        streamApkFile(apkUrl, label, targetFile)
                        verifyDownloadedApk(targetFile, remoteCode, label)
                        verifiedApk = targetFile
                        break
                    } catch (e: Exception) {
                        if (targetFile.exists()) targetFile.delete()
                        lastErr = e
                    }
                }

                if (verifiedApk == null) {
                    throw lastErr ?: IllegalStateException("All APK download mirrors failed or served a stale version.")
                }

                pendingApkFile = verifiedApk
                pendingUpdateInfo = info

                if (needsInstallPermission()) {
                    emitEvent(
                        mapOf(
                            "type" to "needs_permission",
                            "versionName" to info.versionName,
                            "versionCode" to info.versionCode
                        )
                    )
                } else {
                    launchApkInstaller(verifiedApk)
                    emitEvent(
                        mapOf(
                            "type" to "ready_to_install",
                            "versionName" to info.versionName,
                            "versionCode" to info.versionCode
                        )
                    )
                }
            } catch (e: Exception) {
                emitEvent(
                    mapOf(
                        "type" to "error",
                        "message" to (e.message ?: "Failed to download update.")
                    )
                )
            } finally {
                isDownloading = false
            }
        }
    }

    private fun streamApkFile(apkUrl: String, mirrorLabel: String, destFile: File) {
        val conn = (URL(apkUrl).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            instanceFollowRedirects = true
            connectTimeout = 10000
            readTimeout = 20000
            useCaches = false
            setRequestProperty("Cache-Control", "no-cache, no-store, max-age=0")
            setRequestProperty("Pragma", "no-cache")
            setRequestProperty("User-Agent", "SlideNotes-OTA/${BuildConfig.VERSION_NAME}")
        }
        try {
            val code = conn.responseCode
            if (code !in 200..299) {
                throw IllegalStateException("$mirrorLabel returned HTTP $code")
            }
            val contentType = (conn.contentType ?: "").lowercase(Locale.US)
            if (contentType.contains("text/html")) {
                throw IllegalStateException("$mirrorLabel returned HTML instead of APK")
            }

            val totalBytes = conn.contentLengthLong
            var downloadedBytes = 0L
            var lastEmitTime = 0L

            conn.inputStream.use { input ->
                FileOutputStream(destFile).use { output ->
                    val buffer = ByteArray(BUFFER_SIZE)
                    while (true) {
                        val read = input.read(buffer)
                        if (read == -1) break
                        output.write(buffer, 0, read)
                        downloadedBytes += read

                        val now = System.currentTimeMillis()
                        if (now - lastEmitTime >= 80 || (totalBytes > 0 && downloadedBytes >= totalBytes)) {
                            lastEmitTime = now
                            val progress = if (totalBytes > 0) {
                                (downloadedBytes.toDouble() / totalBytes.toDouble()).coerceIn(0.0, 1.0)
                            } else {
                                0.0
                            }
                            emitEvent(
                                mapOf(
                                    "type" to "progress",
                                    "mirror" to mirrorLabel,
                                    "progress" to progress,
                                    "percent" to (progress * 100).toInt(),
                                    "downloadedMb" to downloadedBytes / (1024.0 * 1024.0),
                                    "totalMb" to if (totalBytes > 0) totalBytes / (1024.0 * 1024.0) else 0.0
                                )
                            )
                        }
                    }
                    output.flush()
                }
            }

            if (destFile.length() < MIN_VALID_APK_BYTES) {
                throw IllegalStateException(
                    "$mirrorLabel downloaded corrupt/tiny file (${destFile.length()} bytes)"
                )
            }
        } finally {
            conn.disconnect()
        }
    }

    /**
     * Critical CDN Guard: verifies packageName and archive versionCode before
     * launching the system package installer so stale CDN mirrors are rejected.
     */
    @Suppress("DEPRECATION")
    private fun verifyDownloadedApk(apkFile: File, expectedVersionCode: Long, mirrorLabel: String) {
        val pm = context.packageManager
        val archiveInfo: PackageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageArchiveInfo(
                apkFile.absolutePath,
                PackageManager.PackageInfoFlags.of(0)
            )
        } else {
            pm.getPackageArchiveInfo(apkFile.absolutePath, 0)
        } ?: throw IllegalStateException("$mirrorLabel file is not a valid Android APK.")

        if (archiveInfo.packageName != context.packageName) {
            throw IllegalStateException(
                "$mirrorLabel package mismatch (${archiveInfo.packageName})"
            )
        }

        val archiveVersionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            archiveInfo.longVersionCode
        } else {
            archiveInfo.versionCode.toLong()
        }

        if (archiveVersionCode < expectedVersionCode) {
            throw IllegalStateException(
                "Rejected stale $mirrorLabel APK (vCode $archiveVersionCode < expected $expectedVersionCode)"
            )
        }
    }

    fun needsInstallPermission(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !context.packageManager.canRequestPackageInstalls()
    }

    fun openInstallPermissionSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
        }
    }

    fun onHostResume() {
        val file = pendingApkFile ?: return
        val info = pendingUpdateInfo ?: return
        if (!file.exists()) {
            pendingApkFile = null
            pendingUpdateInfo = null
            return
        }
        if (!needsInstallPermission()) {
            pendingApkFile = null
            pendingUpdateInfo = null
            launchApkInstaller(file)
            emitEvent(
                mapOf(
                    "type" to "ready_to_install",
                    "versionName" to info.versionName,
                    "versionCode" to info.versionCode
                )
            )
        }
    }

    fun retryInstallPending(): Boolean {
        val file = pendingApkFile
        val cacheApk = File(File(context.cacheDir, "ota"), "update.apk")
        val target = when {
            file != null && file.exists() -> file
            cacheApk.exists() -> cacheApk
            else -> return false
        }
        if (needsInstallPermission()) {
            openInstallPermissionSettings()
            return false
        }
        launchApkInstaller(target)
        return true
    }

    private fun launchApkInstaller(apkFile: File) {
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            apkFile
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
    }
}
