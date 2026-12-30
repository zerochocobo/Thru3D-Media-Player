package org.vrpassthroughplayer.plugin

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.Build
import org.json.JSONObject

/**
 * How the headset is attached to the network: the first of the three stretches a slow cloud drive,
 * SMB share or DLNA server has to be told apart on (headset to router, router to the internet, the
 * source itself; user request 2026-12-10). Band, negotiated rate and signal only: never the network
 * name, the access point or an address.
 */
internal object NetworkLink {
    /** "2.4", "5" or "6" for a Wi-Fi channel frequency in MHz; "" for anything else. */
    internal fun band(mhz: Int): String = when (mhz) {
        in 2400..2500 -> "2.4"
        in 4900..5924 -> "5"
        in 5925..7125 -> "6"
        else -> ""
    }

    /** The 802.11 generation of WifiInfo.getWifiStandard; "" when the system does not say. */
    internal fun standard(value: Int): String = when (value) {
        1 -> "legacy"
        4 -> "n"
        5 -> "ac"
        6 -> "ax"
        7 -> "ad"
        8 -> "be"
        else -> ""
    }

    internal fun transport(capabilities: NetworkCapabilities?): String = when {
        capabilities == null -> "none"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
        else -> "other"
    }

    @Suppress("DEPRECATION")
    fun snapshot(context: Context): JSONObject {
        val result = JSONObject()
        val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val capabilities = runCatching { connectivity?.getNetworkCapabilities(connectivity.activeNetwork) }.getOrNull()
        val kind = transport(capabilities)
        result.put("transport", kind)
        if (kind != "wifi") return result
        val info: WifiInfo? = (if (Build.VERSION.SDK_INT >= 29) capabilities?.transportInfo as? WifiInfo else null)
            ?: runCatching { (context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager)?.connectionInfo }.getOrNull()
        if (info == null) return result
        val frequency = info.frequency
        if (frequency > 0) result.put("frequency_mhz", frequency).put("band", band(frequency))
        if (info.linkSpeed > 0) result.put("tx_mbps", info.linkSpeed)
        if (Build.VERSION.SDK_INT >= 29 && info.rxLinkSpeedMbps > 0) result.put("rx_mbps", info.rxLinkSpeedMbps)
        // -127 is Android's "no reading".
        if (info.rssi in -126..0) result.put("rssi_dbm", info.rssi)
        if (Build.VERSION.SDK_INT >= 30) standard(info.wifiStandard).takeIf { it.isNotEmpty() }?.let { result.put("standard", it) }
        result.put("wifi_lock", MediaRadio.state())
        return result
    }

    internal fun row(link: JSONObject): String =
        listOf("transport", "band", "frequency_mhz", "standard", "tx_mbps", "rx_mbps", "rssi_dbm", "wifi_lock")
            .filter { link.has(it) }.joinToString(" ") { "$it=${link.get(it)}" }

    fun section(context: Context): String =
        "== Network link (headset to router; no network name or address) ==\n" + row(snapshot(context)) + "\n"
}
