package dev.paperpacket.app.policy

import android.content.Context
import android.net.ConnectivityManager
import android.net.VpnService
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.InetSocketAddress
import java.nio.ByteBuffer
import java.nio.channels.DatagramChannel
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

/**
 * Per-app, per-mode firewall implementing Appendix A (spec 5.3), set as
 * the always-on VPN (with lockdown) by PolicyManager.
 *
 * Default-deny, keyed by app UID:
 *  - Packet (this app): allowed only while a manual sync window is open.
 *  - OneDrive: allowed only during a sync window.
 *  - Outlook / Teams: allowed in both modes, at any time (never limited
 *    to a sync window — spec 5.3, Appendix A).
 *  - Termux (the user's own shell): allowed only while Maintenance
 *    Mode is active. In Work Mode it is also suspended, so it cannot
 *    even run.
 *  - Everything else, including system apps not listed: denied.
 *
 * Forwarding: UDP flows are relayed through protect()ed DatagramChannels
 * (DNS and QUIC-class traffic from allowed apps). TCP is handled by
 * [TcpForwarder], which is deliberately a seam: a correct userspace TCP
 * relay needs a full TCP stack (sequence translation, retransmission,
 * window management — the NetGuard problem), and a half-correct one
 * would silently corrupt allowed apps' connections. Until it lands on
 * the device, TCP packets for allowed UIDs are dropped and counted, and
 * the drop counter is the acceptance signal for AT-13 follow-up work.
 * TODO(device): implement TcpForwarder against the real traffic mix
 * (Outlook/Teams/OneDrive sync are the allowed TCP consumers) and verify
 * with AT-13/AT-36 on the tablet.
 *
 * IPv6: the tunnel claims ::/0 so denied apps cannot leak over IPv6;
 * IPv6 packets are dropped in v1 (allowed apps fall back to IPv4).
 */
class PacketVpnService : VpnService() {

    private var tun: ParcelFileDescriptor? = null
    @Volatile private var running = false
    private var out: FileOutputStream? = null
    private val outLock = Any()

    private data class FlowKey(
        val srcIp: Int, val srcPort: Int, val dstIp: Int, val dstPort: Int,
    )

    private class UdpFlow(
        val channel: DatagramChannel,
        val clientIp: Int, val clientPort: Int,
        val serverIp: Int, val serverPort: Int,
        @Volatile var lastSeenMs: Long,
    )

    private val udpFlows = ConcurrentHashMap<FlowKey, UdpFlow>()

    @Volatile var droppedTcpAllowed = 0L
        private set
    @Volatile var droppedDenied = 0L
        private set
    @Volatile var forwardedUdp = 0L
        private set

    override fun onStartCommand(intent: android.content.Intent?, flags: Int, startId: Int): Int {
        if (running) return START_STICKY
        val fd = Builder()
            .setSession("Packet")
            .addAddress(TUN_IP, 32)
            .addRoute("0.0.0.0", 0)
            .addAddress(TUN_IP6, 128)
            .addRoute("::", 0)
            .setMtu(1500)
            .setBlocking(true)
            .establish()
        if (fd == null) {
            Log.e(TAG, "VPN establish() returned null — consent missing?")
            stopSelf()
            return START_NOT_STICKY
        }
        tun = fd
        running = true
        out = FileOutputStream(fd.fileDescriptor)
        thread(name = "packet-vpn-pump", isDaemon = true) { pump(FileInputStream(fd.fileDescriptor)) }
        thread(name = "packet-vpn-flow-reaper", isDaemon = true) { reapFlows() }
        Log.i(TAG, "firewall up")
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        udpFlows.values.forEach { runCatching { it.channel.close() } }
        udpFlows.clear()
        runCatching { tun?.close() }
        super.onDestroy()
    }

    override fun onRevoke() {
        // The user or system revoked the VPN. Stand down plainly; the
        // lockdown state is visible in the app (spec 6.1 honesty rule).
        Log.w(TAG, "VPN revoked")
        onDestroy()
        stopSelf()
    }

    // --- packet pump ---------------------------------------------------------

    private fun pump(input: FileInputStream) {
        val buffer = ByteArray(32767)
        while (running) {
            val len = try {
                input.read(buffer)
            } catch (e: Exception) {
                if (running) Log.w(TAG, "tun read failed: ${e.message}")
                break
            }
            if (len <= 0) continue
            handlePacket(buffer, len)
        }
    }

    private fun handlePacket(packet: ByteArray, len: Int) {
        if (len < 1) return
        val version = (packet[0].toInt() shr 4) and 0xF
        if (version != 4) {
            // IPv6: dropped in v1 (see class doc) — including for denied
            // apps, which is the point of claiming the route.
            droppedDenied++
            return
        }
        val ihl = (packet[0].toInt() and 0xF) * 4
        if (len < ihl + 4) return
        val protocol = packet[9].toInt() and 0xFF
        val srcIp = readIp(packet, 12)
        val dstIp = readIp(packet, 16)
        val srcPort = readPort(packet, ihl)
        val dstPort = readPort(packet, ihl + 2)
        val uid = lookupUid(protocol, srcIp, srcPort, dstIp, dstPort)
        if (!isUidAllowed(uid)) {
            droppedDenied++
            return
        }
        when (protocol) {
            IP_PROTO_UDP -> forwardUdp(packet, len, ihl, srcIp, srcPort, dstIp, dstPort)
            IP_PROTO_TCP -> {
                // TODO(device): TcpForwarder (see class doc).
                droppedTcpAllowed++
            }
            else -> droppedDenied++ // allowed UID, unhandled protocol: drop
        }
    }

    private fun lookupUid(
        protocol: Int, srcIp: Int, srcPort: Int, dstIp: Int, dstPort: Int,
    ): Int {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val local = InetSocketAddress(intToIp(srcIp), srcPort)
        val remote = InetSocketAddress(intToIp(dstIp), dstPort)
        return try {
            cm.getConnectionOwnerUid(protocol, local, remote)
        } catch (e: Exception) {
            -1
        }
    }

    private val uidDecisionCache = ConcurrentHashMap<Int, Boolean>()
    private var uidCacheModeStamp = ""

    private fun isUidAllowed(uid: Int): Boolean {
        if (uid < 0) return false
        val modeStamp = "${ModeManager.currentMode(this)}:" +
            ModeManager.isSyncWindowOpen(this)
        if (modeStamp != uidCacheModeStamp) {
            uidDecisionCache.clear()
            uidCacheModeStamp = modeStamp
        }
        uidDecisionCache[uid]?.let { return it }
        val config = PolicyConfig.load(this)
        val packages = packageManager.getPackagesForUid(uid)?.toSet() ?: emptySet()
        val syncOpen = ModeManager.isSyncWindowOpen(this)
        val decision = when {
            uid == android.os.Process.myUid() -> syncOpen
            packages.contains(config.packageForRole("outlook")) -> true
            packages.contains(config.packageForRole("teams")) -> true
            packages.contains(config.packageForRole("onedrive")) -> syncOpen
            packages.contains(config.packageForRole("termux")) ->
                ModeManager.isMaintenanceActive(this)
            else -> false
        }
        uidDecisionCache[uid] = decision
        return decision
    }

    // --- UDP forwarding --------------------------------------------------------

    private fun forwardUdp(
        packet: ByteArray, len: Int, ihl: Int,
        srcIp: Int, srcPort: Int, dstIp: Int, dstPort: Int,
    ) {
        val udpLen = readPort(packet, ihl + 4)
        val payloadAt = ihl + 8
        val payloadLen = (udpLen - 8).coerceIn(0, len - payloadAt)
        if (payloadLen < 0) return
        val key = FlowKey(srcIp, srcPort, dstIp, dstPort)
        val flow = udpFlows.computeIfAbsent(key) {
            val channel = DatagramChannel.open()
            protect(channel.socket())
            channel.connect(InetSocketAddress(intToIp(dstIp), dstPort))
            val created = UdpFlow(channel, srcIp, srcPort, dstIp, dstPort,
                System.currentTimeMillis())
            thread(name = "packet-vpn-udp-reply", isDaemon = true) {
                replyLoop(created)
            }
            created
        }
        flow.lastSeenMs = System.currentTimeMillis()
        try {
            flow.channel.write(ByteBuffer.wrap(packet, payloadAt, payloadLen))
            forwardedUdp++
        } catch (e: Exception) {
            udpFlows.remove(key)
            runCatching { flow.channel.close() }
        }
    }

    private fun replyLoop(flow: UdpFlow) {
        val buf = ByteBuffer.allocate(32767)
        while (running && flow.channel.isOpen) {
            buf.clear()
            val n = try {
                flow.channel.read(buf)
            } catch (e: Exception) {
                break
            }
            if (n <= 0) continue
            flow.lastSeenMs = System.currentTimeMillis()
            val payload = ByteArray(n)
            buf.flip()
            buf.get(payload)
            val reply = buildUdpPacket(
                srcIp = flow.serverIp, srcPort = flow.serverPort,
                dstIp = flow.clientIp, dstPort = flow.clientPort,
                payload = payload,
            )
            synchronized(outLock) {
                out?.write(reply)
                out?.flush()
            }
        }
    }

    private fun reapFlows() {
        while (running) {
            Thread.sleep(15_000)
            val cutoff = System.currentTimeMillis() - 60_000
            for ((key, flow) in udpFlows) {
                if (flow.lastSeenMs < cutoff) {
                    udpFlows.remove(key)
                    runCatching { flow.channel.close() }
                }
            }
        }
    }

    // --- packet construction -----------------------------------------------------

    private fun buildUdpPacket(
        srcIp: Int, srcPort: Int, dstIp: Int, dstPort: Int, payload: ByteArray,
    ): ByteArray {
        val ipHeaderLen = 20
        val udpLen = 8 + payload.size
        val total = ipHeaderLen + udpLen
        val pkt = ByteArray(total)
        pkt[0] = 0x45
        pkt[1] = 0
        writeShort(pkt, 2, total)
        writeShort(pkt, 4, (System.nanoTime() and 0xFFFF).toInt())
        writeShort(pkt, 6, 0x4000) // don't fragment
        pkt[8] = 64 // TTL
        pkt[9] = IP_PROTO_UDP.toByte()
        writeIp(pkt, 12, srcIp)
        writeIp(pkt, 16, dstIp)
        writeShort(pkt, 10, checksum(pkt, 0, ipHeaderLen))
        writeShort(pkt, ipHeaderLen, srcPort)
        writeShort(pkt, ipHeaderLen + 2, dstPort)
        writeShort(pkt, ipHeaderLen + 4, udpLen)
        writeShort(pkt, ipHeaderLen + 6, 0) // checksum filled below
        payload.copyInto(pkt, ipHeaderLen + 8)
        writeShort(pkt, ipHeaderLen + 6, udpChecksum(pkt, srcIp, dstIp, ipHeaderLen, udpLen))
        return pkt
    }

    private fun checksum(data: ByteArray, offset: Int, length: Int): Int {
        var sum = 0L
        var i = offset
        val end = offset + length
        while (i + 1 < end) {
            sum += ((data[i].toInt() and 0xFF) shl 8) or (data[i + 1].toInt() and 0xFF)
            i += 2
        }
        if (i < end) sum += (data[i].toInt() and 0xFF) shl 8
        while (sum shr 16 != 0L) sum = (sum and 0xFFFF) + (sum shr 16)
        return (sum.inv() and 0xFFFF).toInt()
    }

    private fun udpChecksum(
        pkt: ByteArray, srcIp: Int, dstIp: Int, udpOffset: Int, udpLen: Int,
    ): Int {
        var sum = 0L
        sum += (srcIp shr 16) and 0xFFFF
        sum += srcIp and 0xFFFF
        sum += (dstIp shr 16) and 0xFFFF
        sum += dstIp and 0xFFFF
        sum += IP_PROTO_UDP
        sum += udpLen
        var i = udpOffset
        val end = udpOffset + udpLen
        while (i + 1 < end) {
            sum += ((pkt[i].toInt() and 0xFF) shl 8) or (pkt[i + 1].toInt() and 0xFF)
            i += 2
        }
        if (i < end) sum += (pkt[i].toInt() and 0xFF) shl 8
        while (sum shr 16 != 0L) sum = (sum and 0xFFFF) + (sum shr 16)
        val result = (sum.inv() and 0xFFFF).toInt()
        return if (result == 0) 0xFFFF else result
    }

    private fun readIp(packet: ByteArray, offset: Int): Int =
        ((packet[offset].toInt() and 0xFF) shl 24) or
            ((packet[offset + 1].toInt() and 0xFF) shl 16) or
            ((packet[offset + 2].toInt() and 0xFF) shl 8) or
            (packet[offset + 3].toInt() and 0xFF)

    private fun writeIp(packet: ByteArray, offset: Int, ip: Int) {
        packet[offset] = (ip shr 24).toByte()
        packet[offset + 1] = (ip shr 16).toByte()
        packet[offset + 2] = (ip shr 8).toByte()
        packet[offset + 3] = ip.toByte()
    }

    private fun readPort(packet: ByteArray, offset: Int): Int =
        ((packet[offset].toInt() and 0xFF) shl 8) or (packet[offset + 1].toInt() and 0xFF)

    private fun writeShort(packet: ByteArray, offset: Int, value: Int) {
        packet[offset] = (value shr 8).toByte()
        packet[offset + 1] = value.toByte()
    }

    private fun intToIp(ip: Int): String =
        "${(ip shr 24) and 0xFF}.${(ip shr 16) and 0xFF}.${(ip shr 8) and 0xFF}.${ip and 0xFF}"

    companion object {
        const val TAG = "PacketVpnService"
        private const val TUN_IP = "10.111.0.2"
        private const val TUN_IP6 = "fd00:111::2"
        private const val IP_PROTO_TCP = 6
        private const val IP_PROTO_UDP = 17
    }
}
