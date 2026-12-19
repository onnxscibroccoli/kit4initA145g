package com.onnxscibroccoli.disumanager

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.LocalSocket
import android.net.Uri
import android.net.LocalSocketAddress
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.zip.ZipInputStream

class MainActivity : Activity() {
    private lateinit var statusText: TextView
    private lateinit var auditText: TextView
    private lateinit var moduleText: TextView
    private lateinit var repoText: TextView
    private lateinit var targetUid: EditText

    private val socketPath = "/data/local/tmp/disu/su.sock"
    private val maxFrameBytes = 65536
    private val maxModuleZipBytes = 32 * 1024 * 1024
    private val maxExpandedModuleBytes = 128L * 1024 * 1024
    private val reposSha256 =
        "2d674cf273306f6b609dd12451c772900cfa19be9c8925d6cbe7c9fdda497953"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(24, 28, 24, 24)
        }
        root.addView(TextView(this).apply { text = "DISU Manager"; textSize = 26f })
        root.addView(TextView(this).apply {
            text = "Privileged actions require a broker grant. The broker authenticates this app " +
                "using kernel SO_PEERCRED; unknown UIDs remain denied. Do not grant access to apps " +
                "you do not trust."
            textSize = 14f
            setPadding(0, 14, 0, 18)
        })
        statusText = TextView(this).apply {
            text = "Backend status: not checked"
            textSize = 15f
        }
        root.addView(statusText)
        root.addView(button("Refresh status") {
            rpcAsync(JSONObject().put("op", "status"), statusText)
        })
        root.addView(sectionTitle("Policy"))
        targetUid = EditText(this).apply {
            hint = "Target Android UID"
            inputType = android.text.InputType.TYPE_CLASS_NUMBER
            setSingleLine(true)
        }
        root.addView(targetUid)
        root.addView(button("Policy decision…") { showPolicyMenu() })
        root.addView(button("List grants") {
            rpcAsync(JSONObject().put("op", "list"), statusText)
        })
        root.addView(sectionTitle("Audit"))
        auditText = TextView(this).apply {
            text = "Audit log: not loaded"
            textSize = 12f
            setTextIsSelectable(true)
            setPadding(0, 8, 0, 8)
        }
        root.addView(auditText)
        root.addView(button("Refresh audit tail") {
            rpcAsync(JSONObject().put("op", "log").put("tail", 50), auditText)
        })
        root.addView(sectionTitle("Modules"))
        val reposOk = verifyBundledRepos()
        root.addView(TextView(this).apply {
            text = if (reposOk) "Repository catalog: SHA-256 verified"
                else "Repository catalog: INTEGRITY CHECK FAILED"
            textSize = 13f
            setPadding(0, 4, 0, 8)
        })
        repoText = TextView(this).apply {
            text = if (reposOk) "Loading bundled repository sources…" else "Repository sources unavailable"
            textSize = 13f
            setTextIsSelectable(true)
        }
        root.addView(repoText)
        if (reposOk) {
            val sources = loadBundledRepos()
            for (i in 0 until sources.length()) {
                val source = sources.optJSONObject(i) ?: continue
                val name = source.optString("name", "Unnamed source")
                val ecosystem = source.optString("ecosystem", "custom")
                val catalogUrl = source.optString("catalog_url")
                val description = source.optString("description")
                root.addView(TextView(this).apply {
                    text = "$name [$ecosystem]\\n$description\\n$catalogUrl"
                    textSize = 13f
                    setPadding(0, 8, 0, 4)
                    setTextIsSelectable(true)
                })
                if (catalogUrl.startsWith("https://")) {
                    root.addView(button("Open $name") {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(catalogUrl)))
                    })
                }
            }
            repoText.text = "Bundled sources are browseable references. Catalog synchronization, custom-source adapters, and module installation remain staged work."
        }
        moduleText = TextView(this).apply {
            text = "No module archive inspected"
            textSize = 13f
            setTextIsSelectable(true)
        }
        root.addView(moduleText)
        root.addView(button("Inspect module ZIP") { selectModuleZip() })
        val moduleActions = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        moduleActions.addView(button("Enable", enabled = false) {})
        moduleActions.addView(button("Disable", enabled = false) {})
        moduleActions.addView(button("Remove", enabled = false) {})
        root.addView(moduleActions)
        root.addView(TextView(this).apply {
            text = "Module lifecycle actions are disabled: the privileged module RPC/install backend " +
                "has not passed its broker execution gate. ZIP inspection does not install or execute code."
            textSize = 12f
            setPadding(0, 8, 0, 0)
        })
        setContentView(ScrollView(this).apply { addView(root) })
    }

    private fun sectionTitle(value: String): TextView =
        TextView(this).apply {
            text = value
            textSize = 19f
            setPadding(0, 22, 0, 8)
        }

    private fun button(label: String, enabled: Boolean = true, action: () -> Unit): Button =
        Button(this).apply {
            text = label
            isEnabled = enabled
            setOnClickListener { action() }
        }

    private fun showPolicyMenu() {
        val uid = targetUid.text.toString().toUIntOrNull()
        if (uid == null || uid > Int.MAX_VALUE.toUInt()) {
            Toast.makeText(this, "Enter a valid target UID first", Toast.LENGTH_SHORT).show()
            return
        }
        val options = arrayOf(
            "Allow once (60 seconds)",
            "Allow session (1 hour)",
            "Allow 365 days",
            "Deny / revoke"
        )
        AlertDialog.Builder(this)
            .setTitle("Policy for UID $uid")
            .setItems(options) { _, which ->
                if (which == 3) {
                    rpcAsync(JSONObject().put("op", "deny").put("uid", uid.toLong()), statusText)
                } else {
                    val ttl = when (which) {
                        0 -> 60L
                        1 -> 3600L
                        else -> 31_536_000L
                    }
                    rpcAsync(
                        JSONObject().put("op", "grant")
                            .put("uid", uid.toLong())
                            .put("ttl", ttl),
                        statusText
                    )
                }
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun rpcAsync(request: JSONObject, target: TextView) {
        target.text = "Requesting broker…"
        Thread {
            val result = try {
                rpc(request)
            } catch (e: Exception) {
                JSONObject()
                    .put("ok", false)
                    .put("errno", -1)
                    .put("result", e.message ?: e.javaClass.simpleName)
            }
            runOnUiThread {
                val ok = result.optBoolean("ok", false)
                val value = result.optString("result", "empty response")
                target.text = (if (ok) "OK: " else "Denied/error: ") +
                    value + if (ok) "" else " (errno ${result.optInt("errno", -1)})"
            }
        }.start()
    }

    @Throws(IOException::class)
    private fun rpc(request: JSONObject): JSONObject {
        val payload = request.toString().toByteArray(StandardCharsets.UTF_8)
        if (payload.isEmpty() || payload.size > maxFrameBytes) {
            throw IOException("Request size outside protocol bounds")
        }
        LocalSocket().use { socket ->
            socket.connect(
                LocalSocketAddress(socketPath, LocalSocketAddress.Namespace.FILESYSTEM)
            )
            val output = DataOutputStream(socket.outputStream)
            writeLe32(output, 0x44495355)
            writeLe16(output, 1)
            writeLe16(output, 0x09)
            writeLe32(output, payload.size)
            output.write(payload)
            output.flush()
            val input = DataInputStream(socket.inputStream)
            val magic = readLe32(input)
            val version = readLe16(input)
            val opcode = readLe16(input)
            val length = readLe32(input)
            if (magic != 0x44495355 || version != 1 || opcode != 0x0a ||
                length < 0 || length > maxFrameBytes
            ) throw IOException("Invalid DISU response frame")
            val response = ByteArray(length)
            input.readFully(response)
            return JSONObject(String(response, StandardCharsets.UTF_8))
        }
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

    private fun verifyBundledRepos(): Boolean =
        try {
            val json = assets.open("repos.json").use { it.readBytes() }
            sha256(json) == reposSha256 &&
                JSONObject(String(json, StandardCharsets.UTF_8)).optInt("schema_version") == 1
        } catch (_: Exception) {
            false
        }

    private fun loadBundledRepos(): JSONArray =
        JSONObject(
            String(assets.open("repos.json").use { it.readBytes() }, StandardCharsets.UTF_8)
        ).optJSONArray("repositories") ?: JSONArray()

    private fun selectModuleZip() {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/zip"
        }
        startActivityForResult(intent, REQUEST_MODULE_ZIP)
    }

    @Deprecated("Uses the platform document picker for API 26 compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_MODULE_ZIP || resultCode != RESULT_OK) return
        val uri = data?.data ?: return
        moduleText.text = "Inspecting archive…"
        Thread {
            val result = try {
                val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                    val out = ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val count = stream.read(buffer)
                        if (count < 0) break
                        total += count
                        if (total > maxModuleZipBytes) throw IOException("ZIP exceeds 32 MiB limit")
                        out.write(buffer, 0, count)
                    }
                    out.toByteArray()
                } ?: throw IOException("Unable to open selected ZIP")
                "ZIP SHA-256: ${sha256(bytes)}\n${inspectModuleProp(bytes)}"
            } catch (e: Exception) {
                "ZIP inspection failed: ${e.message ?: e.javaClass.simpleName}"
            }
            runOnUiThread { moduleText.text = result }
        }.start()
    }

    @Throws(IOException::class)
    private fun inspectModuleProp(bytes: ByteArray): String {
        var moduleProp: String? = null
        ZipInputStream(ByteArrayInputStream(bytes)).use { zip ->
            var entry = zip.nextEntry
            var entryCount = 0
            var expandedBytes = 0L
            while (entry != null) {
                entryCount++
                if (entryCount > 4096) throw IOException("Too many ZIP entries")
                val normalized = entry.name.replace('\\', '/')
                if (normalized.startsWith("/") ||
                    normalized.split('/').any { it == ".." } ||
                    normalized.contains(':')
                ) throw IOException("Unsafe ZIP path")
                val moduleOut = if (normalized == "module.prop") ByteArrayOutputStream() else null
                val buffer = ByteArray(8192)
                while (true) {
                    val count = zip.read(buffer)
                    if (count < 0) break
                    if (count == 0) continue
                    expandedBytes += count.toLong()
                    if (expandedBytes > maxExpandedModuleBytes) {
                        throw IOException("Expanded ZIP exceeds 128 MiB limit")
                    }
                    if (moduleOut != null) {
                        if (moduleOut.size() + count > 64 * 1024) {
                            throw IOException("module.prop exceeds 64 KiB")
                        }
                        moduleOut.write(buffer, 0, count)
                    }
                }
                if (moduleOut != null) moduleProp = moduleOut.toString("UTF-8")
                zip.closeEntry()
                entry = zip.nextEntry
            }
        }
        val prop = moduleProp ?: throw IOException("module.prop missing from ZIP root")
        val fields = prop.lineSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() && !it.startsWith("#") && it.contains("=") }
            .associate {
                val index = it.indexOf('=')
                it.substring(0, index).trim() to it.substring(index + 1).trim()
            }
        val id = fields["id"].orEmpty()
        val name = fields["name"].orEmpty()
        if (!id.matches(Regex("[A-Za-z0-9._-]{1,64}")) || name.isBlank()) {
            throw IOException("module.prop has invalid id/name")
        }
        return "Module archive inspected (not installed)\nid: $id\nname: $name\n" +
            "version: ${fields["version"].orEmpty()}\n" +
            "versionCode: ${fields["versionCode"].orEmpty()}"
    }

    private fun sha256(value: ByteArray): String =
        MessageDigest.getInstance("SHA-256")
            .digest(value)
            .joinToString("") { "%02x".format(it) }

    companion object {
        private const val REQUEST_MODULE_ZIP = 4107
    }
}
