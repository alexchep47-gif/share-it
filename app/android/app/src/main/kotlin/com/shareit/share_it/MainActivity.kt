package com.shareit.share_it

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.SoftApConfiguration
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Couche native : point d'accès local, connexion automatique au point d'accès
 * d'un autre appareil, liste des applications installées.
 * La logique de transfert reste en Dart (couche applicative).
 */
class MainActivity : FlutterActivity() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var hotspot: WifiManager.LocalOnlyHotspotReservation? = null
    private var joinCallback: ConnectivityManager.NetworkCallback? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    // PdfRenderer n'est pas utilisable depuis plusieurs fils : un exécuteur dédié.
    private val pdfIo = Executors.newSingleThreadExecutor()
    private val pdfs = HashMap<Int, Pair<ParcelFileDescriptor, PdfRenderer>>()
    private var nextPdf = 1

    private val wifi: WifiManager
        get() = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val connectivity: ConnectivityManager
        get() = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shareit/native")
            .setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "startHotspot" -> startHotspot(result)
                "stopHotspot" -> { stopHotspot(); result.success(true) }
                "joinWifi" -> joinWifi(
                    call.argument<String>("ssid") ?: "",
                    call.argument<String>("passphrase") ?: "",
                    call.argument<String>("security") ?: "WPA2",
                    result
                )
                "leaveWifi" -> { leaveWifi(); result.success(true) }
                "installedApps" -> installedApps(result)
                "ownApk" -> result.success(applicationInfo.sourceDir)
                "multicast" -> { setMulticast(call.argument<Boolean>("on") == true); result.success(true) }
                "keepScreenOn" -> {
                    if (call.argument<Boolean>("on") == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(true)
                }
                "sdk" -> result.success(Build.VERSION.SDK_INT)
                "pdfOpen" -> pdfOpen(call.argument<String>("path") ?: "", result)
                "pdfRender" -> pdfRender(
                    call.argument<Int>("id") ?: 0,
                    call.argument<Int>("page") ?: 0,
                    call.argument<Int>("width") ?: 1080,
                    result
                )
                "pdfClose" -> { pdfClose(call.argument<Int>("id") ?: 0); result.success(true) }
                "apkInfo" -> apkInfo(call.argument<String>("path") ?: "", result)
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("native", e.message ?: e.javaClass.simpleName, null)
        }
    }

    // ------------------------------------------------------------ point d'accès

    @Suppress("DEPRECATION")
    private fun startHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("unsupported", "Android 8 minimum pour créer un point d'accès", null)
            return
        }
        stopHotspot()
        var replied = false
        fun reply(block: () -> Unit) {
            main.post { if (!replied) { replied = true; block() } }
        }
        wifi.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
            override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                hotspot = reservation
                var ssid = ""
                var pass = ""
                var security = "WPA2"
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val c: SoftApConfiguration = reservation.softApConfiguration
                    ssid = c.ssid ?: ""
                    pass = c.passphrase ?: ""
                    if (c.securityType == SoftApConfiguration.SECURITY_TYPE_WPA3_SAE) security = "WPA3"
                } else {
                    val c: WifiConfiguration? = reservation.wifiConfiguration
                    ssid = c?.SSID ?: ""
                    pass = c?.preSharedKey ?: ""
                }
                reply { result.success(mapOf("ssid" to ssid.trim('"'), "passphrase" to pass.trim('"'), "security" to security)) }
            }

            override fun onStopped() {
                hotspot = null
            }

            override fun onFailed(reason: Int) {
                val msg = when (reason) {
                    WifiManager.LocalOnlyHotspotCallback.ERROR_TETHERING_DISALLOWED -> "Le partage de connexion est interdit sur cet appareil"
                    WifiManager.LocalOnlyHotspotCallback.ERROR_INCOMPATIBLE_MODE -> "Désactive ton point d'accès personnel puis réessaie"
                    WifiManager.LocalOnlyHotspotCallback.ERROR_NO_CHANNEL -> "Aucun canal Wi-Fi disponible"
                    else -> "Impossible de créer le point d'accès ($reason)"
                }
                reply { result.error("hotspot", msg, null) }
            }
        }, main)
    }

    private fun stopHotspot() {
        try { hotspot?.close() } catch (_: Exception) {}
        hotspot = null
    }

    // ------------------------------------------------------------ rejoindre un point d'accès

    @Suppress("DEPRECATION")
    private fun joinWifi(ssid: String, passphrase: String, security: String, result: MethodChannel.Result) {
        if (ssid.isEmpty()) { result.error("wifi", "Nom de réseau manquant", null); return }
        leaveWifi()
        var replied = false
        fun reply(block: () -> Unit) {
            main.post { if (!replied) { replied = true; block() } }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val builder = WifiNetworkSpecifier.Builder().setSsid(ssid)
            if (passphrase.isNotEmpty()) {
                if (security == "WPA3") builder.setWpa3Passphrase(passphrase) else builder.setWpa2Passphrase(passphrase)
            }
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(builder.build())
                .build()
            val callback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    // Toutes les connexions de l'app passent par ce réseau local.
                    connectivity.bindProcessToNetwork(network)
                    reply { result.success(true) }
                }

                override fun onUnavailable() {
                    reply { result.error("wifi", "Connexion au point d'accès refusée ou impossible", null) }
                }
            }
            joinCallback = callback
            connectivity.requestNetwork(request, callback, 30000)
        } else {
            val conf = WifiConfiguration().apply {
                SSID = "\"" + ssid + "\""
                if (passphrase.isEmpty()) {
                    allowedKeyManagement.set(WifiConfiguration.KeyMgmt.NONE)
                } else {
                    preSharedKey = "\"" + passphrase + "\""
                }
            }
            val id = wifi.addNetwork(conf)
            if (id < 0) { result.error("wifi", "Impossible d'ajouter le réseau", null); return }
            wifi.disconnect()
            wifi.enableNetwork(id, true)
            wifi.reconnect()
            main.postDelayed({ reply { result.success(true) } }, 4000)
        }
    }

    private fun leaveWifi() {
        try {
            joinCallback?.let { connectivity.unregisterNetworkCallback(it) }
        } catch (_: Exception) {}
        joinCallback = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) connectivity.bindProcessToNetwork(null)
    }

    // ------------------------------------------------------------ applications installées

    private fun installedApps(result: MethodChannel.Result) {
        io.execute {
            try {
                val pm = packageManager
                val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                val seen = HashSet<String>()
                val apps = ArrayList<Map<String, Any?>>()
                for (ri in pm.queryIntentActivities(intent, 0)) {
                    val info = ri.activityInfo.applicationInfo
                    if (!seen.add(info.packageName)) continue
                    val source = info.sourceDir ?: continue
                    val split = info.splitSourceDirs?.isNotEmpty() == true
                    val version = try {
                        pm.getPackageInfo(info.packageName, 0).versionName
                    } catch (_: Exception) { null }
                    apps.add(
                        mapOf(
                            "label" to info.loadLabel(pm).toString(),
                            "package" to info.packageName,
                            "path" to source,
                            "size" to File(source).length(),
                            "version" to version,
                            "split" to split,
                            "system" to ((info.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0),
                            "icon" to iconPng(info.loadIcon(pm))
                        )
                    )
                }
                apps.sortBy { (it["label"] as String).lowercase() }
                main.post { result.success(apps) }
            } catch (e: Exception) {
                main.post { result.error("apps", e.message, null) }
            }
        }
    }

    private fun iconPng(d: android.graphics.drawable.Drawable): ByteArray? = try {
        val size = 96
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        d.setBounds(0, 0, size, size)
        d.draw(canvas)
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
        out.toByteArray()
    } catch (_: Exception) { null }

    // ------------------------------------------------------------ lecteur PDF intégré

    private fun pdfOpen(path: String, result: MethodChannel.Result) {
        pdfIo.execute {
            try {
                val fd = ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY)
                val renderer = try {
                    PdfRenderer(fd)
                } catch (e: Exception) {
                    fd.close()
                    throw e
                }
                val sizes = ArrayList<List<Int>>()
                for (i in 0 until renderer.pageCount) {
                    val page = renderer.openPage(i)
                    sizes.add(listOf(page.width, page.height))
                    page.close()
                }
                val id = nextPdf++
                pdfs[id] = Pair(fd, renderer)
                main.post { result.success(mapOf("id" to id, "sizes" to sizes)) }
            } catch (e: SecurityException) {
                main.post { result.error("pdf", "protected", null) }
            } catch (e: Exception) {
                main.post { result.error("pdf", e.message ?: "pdf", null) }
            }
        }
    }

    private fun pdfRender(id: Int, index: Int, width: Int, result: MethodChannel.Result) {
        pdfIo.execute {
            try {
                val renderer = pdfs[id]?.second ?: throw IllegalStateException("closed")
                val page = renderer.openPage(index)
                try {
                    val w = width.coerceIn(64, 3000)
                    val h = (w.toLong() * page.height / maxOf(1, page.width)).toInt().coerceIn(1, 6000)
                    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                    bmp.eraseColor(Color.WHITE)
                    page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    val out = ByteArrayOutputStream()
                    bmp.compress(Bitmap.CompressFormat.JPEG, 90, out)
                    bmp.recycle()
                    val bytes = out.toByteArray()
                    main.post { result.success(bytes) }
                } finally {
                    page.close()
                }
            } catch (e: Exception) {
                main.post { result.error("pdf", e.message ?: "render", null) }
            }
        }
    }

    private fun pdfClose(id: Int) {
        pdfIo.execute {
            val p = pdfs.remove(id) ?: return@execute
            try { p.second.close() } catch (_: Exception) {}
            try { p.first.close() } catch (_: Exception) {}
        }
    }

    // ------------------------------------------------------------ fiche d'un APK reçu

    private fun apkInfo(path: String, result: MethodChannel.Result) {
        io.execute {
            try {
                val pm = packageManager
                @Suppress("DEPRECATION")
                val info = pm.getPackageArchiveInfo(path, android.content.pm.PackageManager.GET_PERMISSIONS)
                    ?: throw IllegalArgumentException("invalid")
                val app = info.applicationInfo
                var label: String? = null
                var icon: ByteArray? = null
                var minSdk: Int? = null
                var targetSdk: Int? = null
                if (app != null) {
                    app.sourceDir = path
                    app.publicSourceDir = path
                    label = try { app.loadLabel(pm).toString() } catch (_: Exception) { null }
                    icon = try { iconPng(app.loadIcon(pm)) } catch (_: Exception) { null }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) minSdk = app.minSdkVersion
                    targetSdk = app.targetSdkVersion
                }
                val installed = try {
                    @Suppress("DEPRECATION")
                    pm.getPackageInfo(info.packageName, 0).versionName ?: ""
                } catch (_: Exception) { null }
                val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else {
                    @Suppress("DEPRECATION")
                    info.versionCode.toLong()
                }
                val map = mapOf(
                    "label" to label,
                    "package" to info.packageName,
                    "version" to info.versionName,
                    "versionCode" to versionCode,
                    "minSdk" to minSdk,
                    "targetSdk" to targetSdk,
                    "permissions" to (info.requestedPermissions?.toList() ?: emptyList<String>()),
                    "icon" to icon,
                    "installedVersion" to installed
                )
                main.post { result.success(map) }
            } catch (e: Exception) {
                main.post { result.error("apk", e.message ?: "apk", null) }
            }
        }
    }

    private fun setMulticast(on: Boolean) {
        if (on) {
            if (multicastLock == null) {
                multicastLock = wifi.createMulticastLock("shareit").apply { setReferenceCounted(false) }
            }
            multicastLock?.acquire()
        } else {
            multicastLock?.release()
        }
    }

    override fun onDestroy() {
        stopHotspot()
        leaveWifi()
        try { multicastLock?.release() } catch (_: Exception) {}
        pdfIo.execute {
            for (p in pdfs.values) {
                try { p.second.close() } catch (_: Exception) {}
                try { p.first.close() } catch (_: Exception) {}
            }
            pdfs.clear()
        }
        super.onDestroy()
    }
}
