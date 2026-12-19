package com.shareit.share_it

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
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
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pGroup
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.SecureRandom
import java.util.concurrent.Executors

/**
 * Couche native : point d'accès local, connexion automatique au point d'accès
 * d'un autre appareil, liste des applications installées.
 * La logique de transfert reste en Dart (couche applicative).
 */
class MainActivity : FlutterActivity() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null
    // Fichier ouvert depuis une autre application (« Ouvrir avec Share it »).
    private var pendingOpen: Intent? = null
    private var engineWasRunning = false

    // Réseau et verrous partagés par toutes les instances de l'écran : un transfert
    // continue même si Android ferme l'écran (application quittée, balayée…).
    companion object {
        private const val ENGINE = "shareit"
        private var hotspot: WifiManager.LocalOnlyHotspotReservation? = null
        // Groupe Wi-Fi Direct en 5 GHz : le mode le plus rapide entre deux téléphones.
        private var p2p: WifiP2pManager? = null
        private var p2pChannel: WifiP2pManager.Channel? = null
        private var p2pActive = false
        private var wifiLock: WifiManager.WifiLock? = null
        private var joinCallback: ConnectivityManager.NetworkCallback? = null
        private var multicastLock: WifiManager.MulticastLock? = null
    }
    // PdfRenderer n'est pas utilisable depuis plusieurs fils : un exécuteur dédié.
    private val pdfIo = Executors.newSingleThreadExecutor()
    private val pdfs = HashMap<Int, Pair<ParcelFileDescriptor, PdfRenderer>>()
    private var nextPdf = 1

    private val wifi: WifiManager
        get() = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val connectivity: ConnectivityManager
        get() = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    /**
     * Le moteur Flutter (et donc le transfert en Dart) survit à la fermeture de
     * l'écran : il est gardé en cache tant que le processus vit.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        FlutterEngineCache.getInstance().get(ENGINE)?.let {
            engineWasRunning = true
            return it
        }
        val engine = FlutterEngine(context.applicationContext)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        FlutterEngineCache.getInstance().put(ENGINE, engine)
        return engine
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shareit/native").also {
            it.setMethodCallHandler { call, result -> handle(call, result) }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) pendingOpen = viewIntent(intent)
        // L'app tournait déjà en arrière-plan : on lui signale le fichier à ouvrir.
        if (engineWasRunning && pendingOpen != null) channel?.invokeMethod("opened", null)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val v = viewIntent(intent) ?: return
        pendingOpen = v
        channel?.invokeMethod("opened", null)
    }

    private fun viewIntent(i: Intent?): Intent? =
        if (i?.action == Intent.ACTION_VIEW && i.data != null && i.data?.scheme != "shareit") i else null

    /** Nom lisible du fichier reçu d'une autre application, avec son extension. */
    private fun openedName(i: Intent): String {
        val uri = i.data!!
        var name: String? = null
        if (uri.scheme == "content") {
            try {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val k = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (k >= 0) name = c.getString(k)
                    }
                }
            } catch (_: Exception) {}
        }
        if (name.isNullOrBlank()) name = Uri.decode(uri.lastPathSegment ?: "").substringAfterLast('/')
        var n = (name ?: "").replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1F]"), "_").trim().trimStart('.')
        if (n.isEmpty()) n = "fichier"
        if (!n.contains('.')) {
            val mime = i.type ?: try { contentResolver.getType(uri) } catch (_: Exception) { null }
            val ext = mime?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
            if (!ext.isNullOrEmpty()) n = "$n.$ext"
        }
        return n.take(150)
    }

    /** Copie le fichier ouvert dans un dossier temporaire de l'app et renvoie son chemin. */
    private fun takeOpened(result: MethodChannel.Result) {
        val i = pendingOpen
        pendingOpen = null
        if (i == null) { result.success(null); return }
        io.execute {
            try {
                val base = File(cacheDir, "preview/opened")
                val now = System.currentTimeMillis()
                base.listFiles()?.forEach { if (now - it.lastModified() > 3600_000) it.deleteRecursively() }
                val dir = File(base, now.toString()).apply { mkdirs() }
                val out = File(dir, openedName(i))
                val input = contentResolver.openInputStream(i.data!!) ?: throw IllegalStateException()
                input.use { s -> out.outputStream().use { o -> s.copyTo(o, 1 shl 20) } }
                main.post { result.success(out.absolutePath) }
            } catch (e: Exception) {
                main.post { result.error("open", "Ce fichier ne peut pas être ouvert.", null) }
            }
        }
    }

    /** « Ouvrir avec » une autre application, sans proposer Share it lui-même. */
    private fun openElsewhere(path: String, result: MethodChannel.Result) {
        val f = File(path)
        val uri = FileProvider.getUriForFile(this, "$packageName.files", f)
        val ext = f.name.substringAfterLast('.', "").lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
        val view = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val others = packageManager.queryIntentActivities(view, 0).filter { it.activityInfo.packageName != packageName }
        if (others.isEmpty()) { result.success(false); return }
        val chooser = Intent.createChooser(view, "Ouvrir avec")
            .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(this, MainActivity::class.java)))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        startActivity(chooser)
        result.success(true)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "startHotspot" -> {
                    val fast = call.argument<Boolean>("fast") != false
                    if (fast && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && wifi.is5GHzBandSupported) {
                        startFastGroup(result)
                    } else {
                        startHotspot(result)
                    }
                }
                "supports5GHz" -> result.success(wifi.is5GHzBandSupported)
                "openedName" -> result.success(pendingOpen?.let { openedName(it) })
                "takeOpened" -> takeOpened(result)
                "openElsewhere" -> openElsewhere(call.argument<String>("path") ?: "", result)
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
                    val on = call.argument<Boolean>("on") == true
                    holdWifi(on)
                    try {
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "bgProgress" -> {
                    Notifs.update(
                        applicationContext,
                        call.argument<String>("title") ?: "Share it",
                        call.argument<String>("text") ?: "",
                        call.argument<Int>("progress") ?: -1
                    )
                    result.success(true)
                }
                "bgAlert" -> {
                    Notifs.alert(applicationContext, call.argument<String>("title") ?: "Share it", call.argument<String>("text"))
                    result.success(true)
                }
                "bgDone" -> {
                    Notifs.done(applicationContext, call.argument<String>("title"), call.argument<String>("text"))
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
            result.error("unsupported", "Ce téléphone est trop ancien pour créer un réseau", null)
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
                reply {
                    result.success(mapOf("ssid" to ssid.trim('"'), "passphrase" to pass.trim('"'), "security" to security, "band" to ""))
                }
            }

            override fun onStopped() {
                hotspot = null
            }

            override fun onFailed(reason: Int) {
                val msg = when (reason) {
                    WifiManager.LocalOnlyHotspotCallback.ERROR_TETHERING_DISALLOWED -> "Le partage de connexion est interdit sur cet appareil"
                    WifiManager.LocalOnlyHotspotCallback.ERROR_INCOMPATIBLE_MODE -> "Désactive ton partage de connexion puis réessaie"
                    WifiManager.LocalOnlyHotspotCallback.ERROR_NO_CHANNEL -> "Le Wi-Fi est occupé, réessaie dans un instant"
                    else -> "Impossible de créer le réseau Share it"
                }
                reply { result.error("hotspot", msg, null) }
            }
        }, main)
    }

    private fun stopHotspot() {
        try { hotspot?.close() } catch (_: Exception) {}
        hotspot = null
        if (p2pActive) {
            p2pActive = false
            val ch = p2pChannel
            if (ch != null) try { p2p?.removeGroup(ch, null) } catch (_: Exception) {}
        }
    }

    private fun randomText(n: Int): String {
        val chars = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
        val r = SecureRandom()
        return (1..n).map { chars[r.nextInt(chars.length)] }.joinToString("")
    }

    /**
     * Crée un groupe Wi-Fi Direct sur la bande 5 GHz. Les autres téléphones le
     * rejoignent comme un point d'accès ordinaire (SSID + mot de passe du QR code).
     * En 5 GHz, le débit est plusieurs fois celui du point d'accès 2,4 GHz.
     * En cas d'échec, on revient au point d'accès local habituel.
     */
    @android.annotation.SuppressLint("MissingPermission")
    private fun startFastGroup(result: MethodChannel.Result) {
        stopHotspot()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) { startHotspot(result); return }
        val mgr = applicationContext.getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager
        val ch = try { mgr?.initialize(applicationContext, mainLooper, null) } catch (_: Exception) { null }
        if (mgr == null || ch == null) { startHotspot(result); return }
        p2p = mgr
        p2pChannel = ch
        var done = false
        fun fallback() {
            if (done) return
            done = true
            p2pActive = false
            try { mgr.removeGroup(ch, null) } catch (_: Exception) {}
            startHotspot(result)
        }
        fun success(g: WifiP2pGroup) {
            if (done) return
            done = true
            val band = if (g.frequency >= 4900) "5" else "2.4"
            result.success(mapOf("ssid" to g.networkName, "passphrase" to (g.passphrase ?: ""), "security" to "WPA2", "band" to band))
        }
        val config = try {
            WifiP2pConfig.Builder()
                .setNetworkName("DIRECT-" + randomText(2) + "-ShareIt")
                .setPassphrase(randomText(12))
                .setGroupOperatingBand(WifiP2pConfig.GROUP_OWNER_BAND_5GHZ)
                .build()
        } catch (_: Exception) { null }
        if (config == null) { fallback(); return }
        // Un ancien groupe resté ouvert empêche d'en créer un nouveau.
        val create = Runnable {
            try {
                mgr.createGroup(ch, config, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        p2pActive = true
                        var tries = 0
                        fun poll() {
                            try {
                                mgr.requestGroupInfo(ch) { g ->
                                    if (g != null && g.isGroupOwner && !g.networkName.isNullOrEmpty()) {
                                        success(g)
                                    } else if (++tries < 20) {
                                        main.postDelayed({ poll() }, 300)
                                    } else {
                                        fallback()
                                    }
                                }
                            } catch (_: Exception) { fallback() }
                        }
                        poll()
                    }

                    override fun onFailure(reason: Int) { fallback() }
                })
            } catch (_: Exception) { fallback() }
        }
        try {
            mgr.removeGroup(ch, object : WifiP2pManager.ActionListener {
                override fun onSuccess() { main.postDelayed(create, 300) }
                override fun onFailure(reason: Int) { main.post(create) }
            })
        } catch (_: Exception) { main.post(create) }
        // Filet de sécurité : jamais plus de 10 s d'attente.
        main.postDelayed({ if (!done) fallback() }, 10000)
    }

    /** Empêche le Wi-Fi de s'économiser pendant un transfert (sinon le débit s'écroule). */
    @Suppress("DEPRECATION")
    private fun holdWifi(on: Boolean) {
        try {
            if (on) {
                if (wifiLock == null) {
                    val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                    } else {
                        WifiManager.WIFI_MODE_FULL_HIGH_PERF
                    }
                    wifiLock = wifi.createWifiLock(mode, "shareit:transfer").apply {
                        setReferenceCounted(false)
                        acquire()
                    }
                }
            } else {
                wifiLock?.release()
                wifiLock = null
            }
        } catch (_: Exception) {}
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
                    reply { result.error("wifi", "Impossible de rejoindre le réseau de l'autre téléphone", null) }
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
        // Transfert en cours : le réseau reste ouvert, l'app continue en arrière-plan.
        if (!TransferService.running) {
            stopHotspot()
            holdWifi(false)
            leaveWifi()
            try { multicastLock?.release() } catch (_: Exception) {}
        }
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
