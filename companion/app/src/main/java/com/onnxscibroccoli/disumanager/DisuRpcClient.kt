package com.onnxscibroccoli.disumanager

import android.net.LocalSocket
import android.net.LocalSocketAddress
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.nio.charset.StandardCharsets

internal data class PendingSuRequest(
    val id: String,
    val uid: Int,
    val gid: Int,
    val pid: Int,
    val createdAt: Long,
    val command: String
)

internal data class ActiveSuGrant(
    val uid: Int,
    val expiresAt: Long,
    val permanent: Boolean,
    val active: Boolean
)

internal object DisuRpcClient {
    const val DEFAULT_SOCKET_PATH = "/data/local/tmp/disu/su.sock"
    private const val DISU_MAGIC = 0x44495355
    private const val DISU_VERSION = 1
    private const val OP_CTL_REQ = 0x09
    private const val OP_CTL_RESP = 0x0a
    private const val MAX_FRAME_BYTES = 65536

    private val pendingPattern = Regex(
        "^id=([a-z0-9-]+) uid=(\\d+) gid=(\\d+) pid=(\\d+) created_at=(\\d+) command=(.*)$"
    )
    private val grantPattern = Regex(
        "^uid=(\\d+) expires_at=(\\d+)(?: permanent=(true|false))? active=(true|false)$"
    )

    @Throws(IOException::class)
    fun rpc(request: JSONObject, socketPath: String = DEFAULT_SOCKET_PATH): JSONObject {
        val payload = request.toString().toByteArray(StandardCharsets.UTF_8)
        if (payload.isEmpty() || payload.size > MAX_FRAME_BYTES) {
            throw IOException("Request size outside protocol bounds")
        }
        LocalSocket().use { socket ->
            socket.connect(
                LocalSocketAddress(socketPath, LocalSocketAddress.Namespace.FILESYSTEM)
            )
            val output = DataOutputStream(socket.outputStream)
            writeLe32(output, DISU_MAGIC)
            writeLe16(output, DISU_VERSION)
            writeLe16(output, OP_CTL_REQ)
            writeLe32(output, payload.size)
            output.write(payload)
            output.flush()
            val input = DataInputStream(socket.inputStream)
            val magic = readLe32(input)
            val version = readLe16(input)
            val opcode = readLe16(input)
            val length = readLe32(input)
            if (magic != DISU_MAGIC || version != DISU_VERSION || opcode != OP_CTL_RESP ||
                length < 0 || length > MAX_FRAME_BYTES
            ) {
                throw IOException("Invalid DISU response frame")
            }
            val response = ByteArray(length)
            input.readFully(response)
            return JSONObject(String(response, StandardCharsets.UTF_8))
        }
    }

    fun parsePendingRequests(body: String): List<PendingSuRequest> {
        if (body.isBlank() || body == "no pending requests") return emptyList()
        return body.lineSequence().mapNotNull { line ->
            val match = pendingPattern.matchEntire(line.trim()) ?: return@mapNotNull null
            PendingSuRequest(
                id = match.groupValues[1],
                uid = match.groupValues[2].toInt(),
                gid = match.groupValues[3].toInt(),
                pid = match.groupValues[4].toInt(),
                createdAt = match.groupValues[5].toLong(),
                command = match.groupValues[6]
            )
        }.toList()
    }

    fun parseActiveGrants(body: String): List<ActiveSuGrant> {
        if (body.isBlank() || body == "no grants") return emptyList()
        return body.lineSequence().mapNotNull { line ->
            val match = grantPattern.matchEntire(line.trim()) ?: return@mapNotNull null
            val expiresAt = match.groupValues[2].toLong()
            val permanentField = match.groupValues[3]
            val permanent = if (permanentField.isNotEmpty()) permanentField == "true" else expiresAt == 0L
            ActiveSuGrant(
                uid = match.groupValues[1].toInt(),
                expiresAt = expiresAt,
                permanent = permanent,
                active = match.groupValues[4] == "true"
            )
        }.toList()
    }

    private fun writeLe16(out: DataOutputStream, value: Int) {
        out.writeByte(value and 0xff)
        out.writeByte((value ushr 8) and 0xff)
    }

    private fun writeLe32(out: DataOutputStream, value: Int) {
        out.writeByte(value and 0xff)
        out.writeByte((value ushr 8) and 0xff)
        out.writeByte((value ushr 16) and 0xff)
        out.writeByte((value ushr 24) and 0xff)
    }

    private fun readLe16(input: DataInputStream): Int {
        val a = input.readUnsignedByte()
        val b = input.readUnsignedByte()
        return a or (b shl 8)
    }

    private fun readLe32(input: DataInputStream): Int {
        val a = input.readUnsignedByte()
        val b = input.readUnsignedByte()
        val c = input.readUnsignedByte()
        val d = input.readUnsignedByte()
        return a or (b shl 8) or (c shl 16) or (d shl 24)
    }
}
