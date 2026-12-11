package com.example.tv_remote

import android.Manifest
import android.app.UiModeManager
import android.bluetooth.*
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var hid: BluetoothHidDevice? = null
    private var host: BluetoothDevice? = null
    private val ex = Executors.newSingleThreadExecutor()

    // HID report map: keyboard (id 1) + consumer control (id 2)
    private val descriptor = intArrayOf(
        0x05,0x01,0x09,0x06,0xA1,0x01,0x85,0x01,0x05,0x07,0x19,0xE0,0x29,0xE7,0x15,0x00,0x25,0x01,
        0x75,0x01,0x95,0x08,0x81,0x02,0x95,0x01,0x75,0x08,0x81,0x01,0x95,0x06,0x75,0x08,0x15,0x00,
        0x25,0x65,0x05,0x07,0x19,0x00,0x29,0x65,0x81,0x00,0xC0,
        0x05,0x0C,0x09,0x01,0xA1,0x01,0x85,0x02,0x15,0x00,0x26,0xFF,0x03,0x19,0x00,0x2A,0xFF,0x03,
        0x75,0x10,0x95,0x01,0x81,0x00,0xC0
    ).map { it.toByte() }.toByteArray()

    private fun adapter() = (getSystemService(BLUETOOTH_SERVICE) as BluetoothManager).adapter

    override fun configureFlutterEngine(e: FlutterEngine) {
        super.configureFlutterEngine(e)
        MethodChannel(e.dartExecutor.binaryMessenger, "tvr/native").setMethodCallHandler { c, r ->
            try {
                when (c.method) {
                    "isTv" -> r.success((getSystemService(UI_MODE_SERVICE) as UiModeManager).currentModeType == Configuration.UI_MODE_TYPE_TELEVISION)
                    "a11yOn" -> r.success(RemoteService.inst != null)
                    "a11yOpen" -> { startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)); r.success(true) }
                    "a11yKey" -> { RemoteService.inst?.press(c.arguments as String); r.success(RemoteService.inst != null) }
                    "apps" -> r.success(apps())
                    "launch" -> { launch(c.argument<String>("pkg"), c.argument<String>("url")); r.success(true) }
                    "hidStart" -> r.success(hidStart())
                    "hidDevices" -> r.success(adapter().bondedDevices.map { mapOf("name" to it.name, "address" to it.address) })
                    "hidConnect" -> r.success(hid?.connect(adapter().getRemoteDevice(c.arguments as String)) ?: false)
                    "hidKey" -> r.success(hidKey(c.arguments as String))
                    "hidChar" -> r.success(hidChar(c.arguments as String))
                    "volume" -> {
                        val am = getSystemService(AUDIO_SERVICE) as AudioManager
                        val dir = when (c.arguments as String) {
                            "volup" -> AudioManager.ADJUST_RAISE
                            "voldown" -> AudioManager.ADJUST_LOWER
                            else -> AudioManager.ADJUST_TOGGLE_MUTE
                        }
                        am.adjustStreamVolume(AudioManager.STREAM_MUSIC, dir, AudioManager.FLAG_SHOW_UI)
                        r.success(true)
                    }
                    "setText" -> r.success(RemoteService.inst?.setText(c.arguments as String) ?: false)
                    "hasField" -> r.success(RemoteService.inst?.hasField() ?: false)
                    else -> r.notImplemented()
                }
            } catch (t: Throwable) { r.error("err", t.message, null) }
        }
    }

    private fun apps(): List<Map<String, String>> {
        val pm = packageManager
        val a = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LEANBACK_LAUNCHER), 0)
        val b = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
        return (a + b).map { mapOf("name" to it.loadLabel(pm).toString(), "pkg" to it.activityInfo.packageName) }
            .distinctBy { it["pkg"] }.sortedBy { it["name"] }
    }

    private fun launch(pkg: String?, url: String?) {
        val i = if (!pkg.isNullOrEmpty())
            (packageManager.getLeanbackLaunchIntentForPackage(pkg) ?: packageManager.getLaunchIntentForPackage(pkg))
        else Intent(Intent.ACTION_VIEW, Uri.parse(url))
        i?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (i != null) (RemoteService.inst ?: this).startActivity(i)
    }

    private fun hidStart(): Boolean {
        if (Build.VERSION.SDK_INT < 28) return false
        if (Build.VERSION.SDK_INT >= 31 &&
            checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), 7); return false
        }
        if (hid != null) return true
        adapter().getProfileProxy(this, object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(p: Int, proxy: BluetoothProfile) {
                val h = proxy as BluetoothHidDevice
                hid = h
                h.registerApp(
                    BluetoothHidDeviceAppSdpSettings("TV Remote", "Remote", "TVR", BluetoothHidDevice.SUBCLASS1_COMBO, descriptor),
                    null, null, ex,
                    object : BluetoothHidDevice.Callback() {
                        override fun onConnectionStateChanged(d: BluetoothDevice, s: Int) {
                            if (s == BluetoothProfile.STATE_CONNECTED) host = d
                            else if (host == d) host = null
                        }
                    })
            }
            override fun onServiceDisconnected(p: Int) { hid = null }
        }, BluetoothProfile.HID_DEVICE)
        return true
    }

    private fun hidChar(s: String): Boolean {
        val h = hid ?: return false
        val d = host ?: return false
        if (s.isEmpty()) return false
        val ch = s[0]
        var mod = 0
        val code: Int
        when {
            ch in 'a'..'z' -> code = 0x04 + (ch - 'a')
            ch in 'A'..'Z' -> { mod = 2; code = 0x04 + (ch - 'A') }
            ch in '1'..'9' -> code = 0x1E + (ch - '1')
            ch == '0' -> code = 0x27
            ch == ' ' -> code = 0x2C
            ch == '.' -> code = 0x37
            ch == ',' -> code = 0x36
            ch == '-' -> code = 0x2D
            ch == '\'' -> code = 0x34
            ch == '/' -> code = 0x38
            ch == '@' -> { mod = 2; code = 0x1F }
            ch == '!' -> { mod = 2; code = 0x1E }
            ch == '?' -> { mod = 2; code = 0x38 }
            else -> return false
        }
        val r = ByteArray(8)
        r[0] = mod.toByte(); r[2] = code.toByte()
        h.sendReport(d, 1, r); h.sendReport(d, 1, ByteArray(8))
        return true
    }

    private fun hidKey(k: String): Boolean {
        val h = hid ?: return false
        val d = host ?: return false
        val kc = mapOf("up" to 0x52, "down" to 0x51, "left" to 0x50, "right" to 0x4F, "ok" to 0x28, "bksp" to 0x2A)
        val cc = mapOf("home" to 0x0223, "back" to 0x0224, "voice" to 0x00CF, "volup" to 0xE9, "voldown" to 0xEA, "mute" to 0xE2)
        if (kc.containsKey(k)) {
            val r = ByteArray(8); r[2] = kc[k]!!.toByte()
            h.sendReport(d, 1, r); h.sendReport(d, 1, ByteArray(8))
        } else if (cc.containsKey(k)) {
            val u = cc[k]!!
            h.sendReport(d, 2, byteArrayOf((u and 0xFF).toByte(), (u shr 8).toByte()))
            h.sendReport(d, 2, byteArrayOf(0, 0))
        }
        return true
    }
}
