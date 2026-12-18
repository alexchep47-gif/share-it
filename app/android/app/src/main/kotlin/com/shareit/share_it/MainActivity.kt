package com.shareit.share_it

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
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
        super.onDestroy()
    }
}
