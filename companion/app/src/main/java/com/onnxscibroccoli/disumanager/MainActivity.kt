package com.onnxscibroccoli.disumanager

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.app.AlertDialog
import android.content.Intent
import android.net.LocalSocket
import android.net.Uri
import android.net.LocalSocketAddress
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ListView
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
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : Activity() {
    private lateinit var statusText: TextView
    private lateinit var auditText: TextView
    private lateinit var moduleText: TextView
    private var moduleBackendAvailable = false
    private var magiskProviderAvailable = false
    private var kernelSuProviderAvailable = false

    private data class UiPendingRequest(
        val id: String, val uid: Int, val gid: Int, val pid: Int, val createdAt: Long, val command: String
    )
    private lateinit var repoText: TextView
    private lateinit var targetUid: EditText

    // THEORIZED / NOT YET DEVICE-VERIFIED: foreground approval pop-up.
    // While the Manager is visible it polls the authenticated request_list RPC and
    // opens the decision dialog for a newly observed pending request. Polling never
    // decides anything by itself; dismissal, errors and timeouts leave the broker's
    // default-deny in force. No SYSTEM_ALERT_WINDOW overlay is used.
    private val promptHandler = Handler(Looper.getMainLooper())
    private val promptPollIntervalMs = 2000L
    private val promptedRequestIds = LinkedHashSet<String>()
    private var promptDialogVisible = false
    private var promptPollingActive = false
    private val promptPollInFlight = AtomicBoolean(false)
    private var promptFollowUpPending = false
    private var autoPromptEnabled = false
    private val promptPoll = object : Runnable {
        override fun run() {
            if (!promptPollingActive) return
            pollPendingRequestsForPrompt()
            promptHandler.postDelayed(this, promptPollIntervalMs)
        }
    }

    private val socketPath = "/data/local/tmp/disu/su.sock"
    private val maxFrameBytes = 65536
    private val maxModuleZipBytes = 32 * 1024 * 1024
    private val maxExpandedModuleBytes = 128L * 1024 * 1024
    private val reposSha256 =
        "2d674cf273306f6b609dd12451c772900cfa19be9c8925d6cbe7c9fdda497953"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val page = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), dp(18), dp(18), dp(30))
            setBackgroundColor(Color.rgb(244, 247, 250))
        }

        val hero = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(4), dp(8), dp(4), dp(20))
        }
        hero.addView(TextView(this).apply {
            text = "DISU"
            textSize = 12f
            letterSpacing = 0.18f
            setTextColor(Color.rgb(23, 107, 97))
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        })
        hero.addView(TextView(this).apply {
            text = "Superuser Manager"
            textSize = 29f
            setTextColor(Color.rgb(21, 34, 53))
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(0, dp(3), 0, dp(4))
        })
        hero.addView(TextView(this).apply {
            text = "Access requests, permissions, modules and activity."
            textSize = 14f
            setTextColor(Color.rgb(93, 108, 128))
        })
        page.addView(hero)

        val connectionCard = card()
        connectionCard.addView(sectionTitle("Broker connection"))
        statusText = TextView(this).apply {
            text = "Checking DISU broker status…"
            textSize = 14f
            setTextColor(Color.rgb(52, 65, 83))
            setPadding(0, dp(4), 0, dp(10))
            setTextIsSelectable(true)
        }
        connectionCard.addView(statusText)
        connectionCard.addView(button("Refresh connection") {
            rpcAsync(JSONObject().put("op", "status"), statusText)
        })
        page.addView(connectionCard)

        val requestsCard = card()
        requestsCard.addView(sectionTitle("Superuser requests"))
        requestsCard.addView(bodyText(
            "Review the requesting app, UID and command before approving. Unknown requests remain denied."
        ))
        requestsCard.addView(button("Review pending requests") { showPendingRequests() })
        requestsCard.addView(button("Toggle in-app queue prompts") {
            autoPromptEnabled = !autoPromptEnabled
            statusText.text = if (autoPromptEnabled)
                "Foreground queue prompts enabled while DISU Manager is visible."
            else "Foreground queue prompts disabled. The background monitor is managed separately."
        })
        requestsCard.addView(button("Enable real-time background approvals") {
            getSharedPreferences("disu_monitor", MODE_PRIVATE).edit()
                .putBoolean("requested", true).apply()
            if (android.os.Build.VERSION.SDK_INT >= 23 &&
                !android.provider.Settings.canDrawOverlays(this)) {
                startActivity(Intent(
                    android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:$packageName")
                ))
            } else {
                startApprovalMonitor()
            }
        })
        requestsCard.addView(button("Stop background approval monitor") {
            getSharedPreferences("disu_monitor", MODE_PRIVATE).edit()
                .putBoolean("requested", false).apply()
            stopService(Intent(this, SuPromptMonitorService::class.java))
            Toast.makeText(this, "DISU background approval monitor stopped.", Toast.LENGTH_SHORT).show()
        })
        page.addView(requestsCard)

        val policyCard = card()
        policyCard.addView(sectionTitle("App permissions"))
        policyCard.addView(bodyText(
            "Grant access to a specific Android UID for a limited period, or revoke its access."
        ))
        targetUid = EditText(this).apply {
            hint = "Android app UID"
            inputType = android.text.InputType.TYPE_CLASS_NUMBER
            setSingleLine(true)
            textSize = 16f
            setPadding(dp(12), dp(8), dp(12), dp(8))
            background = roundedBackground(Color.WHITE, Color.rgb(218, 226, 235), 10)
        }
        policyCard.addView(targetUid, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, dp(52)
        ).apply { bottomMargin = dp(8) })
        policyCard.addView(button("Manage UID permission…") { showPolicyMenu() })
        policyCard.addView(button("View active grants — tap to revoke") { showActiveGrants() })
        page.addView(policyCard)

        val modulesCard = card()
        modulesCard.addView(sectionTitle("Module manager"))
        val reposOk = verifyBundledRepos()
        modulesCard.addView(bodyText(
            if (reposOk) "Repository catalog integrity verified. Browse sources and inspect packages before staging."
            else "Repository catalog integrity check failed. Catalog operations are unavailable until repaired."
        ))
        repoText = TextView(this).apply {
            text = "Checking DISU package backend…"
            textSize = 13f
            setTextColor(Color.rgb(23, 107, 97))
            setPadding(0, dp(8), 0, dp(8))
            setTextIsSelectable(true)
        }
        modulesCard.addView(repoText)
        modulesCard.addView(button("Browse module catalogs", enabled = reposOk) { showRepositoryPicker() })
        modulesCard.addView(button("Add custom repository") { showAddRepositoryDialog() })
        modulesCard.addView(button("Manage repositories") { showManageRepositoriesDialog() })
        moduleText = TextView(this).apply {
            text = "Staged packages: not loaded"
            textSize = 13f
            setTextColor(Color.rgb(52, 65, 83))
            setPadding(0, dp(10), 0, dp(6))
            setTextIsSelectable(true)
        }
        modulesCard.addView(moduleText)
        modulesCard.addView(button("Refresh staged packages") { showInstalledModules() })
        modulesCard.addView(button("Inspect module ZIP") { selectModuleZip() })
        modulesCard.addView(button("Refresh provider status") { probeModuleBackend() })
        modulesCard.addView(bodyText(
            "DISU staging is inert. If a real Magisk or KernelSU backend is detected, installation is explicitly delegated to that provider after a separate warning and confirmation. Provider installers may execute arbitrary module code as root."
        ))
        page.addView(modulesCard)

        val auditCard = card()
        auditCard.addView(sectionTitle("Security activity"))
        auditText = TextView(this).apply {
            text = "Audit log: not loaded"
            textSize = 12f
            setTextColor(Color.rgb(72, 84, 102))
            setTextIsSelectable(true)
            setPadding(0, dp(8), 0, dp(8))
        }
        auditCard.addView(auditText)
        auditCard.addView(button("Refresh audit log") {
            rpcAsync(JSONObject().put("op", "log").put("tail", 50), auditText)
        })
        page.addView(auditCard)

        val footer = TextView(this).apply {
            text = "Default-deny is enforced by the broker. UI state is never treated as authorization."
            textSize = 12f
            setTextColor(Color.rgb(104, 116, 133))
            setPadding(dp(4), dp(8), dp(4), 0)
        }
        page.addView(footer)
        setContentView(ScrollView(this).apply {
            isFillViewport = true
            setBackgroundColor(Color.rgb(244, 247, 250))
            addView(page)
        })

        rpcAsync(JSONObject().put("op", "status"), statusText)
        probeModuleBackend()
    }

    override fun onResume() {
        super.onResume()
        val monitorRequested = getSharedPreferences("disu_monitor", MODE_PRIVATE)
            .getBoolean("requested", false)
        if (monitorRequested && android.provider.Settings.canDrawOverlays(this)) {
            startApprovalMonitor()
        }
        promptPollingActive = true
        promptHandler.removeCallbacks(promptPoll)
        promptHandler.post(promptPoll)
    }


    private fun startApprovalMonitor() {
        if (android.os.Build.VERSION.SDK_INT >= 23 &&
            !android.provider.Settings.canDrawOverlays(this)) {
            Toast.makeText(this, "Enable Display over other apps for DISU Manager first.", Toast.LENGTH_LONG).show()
            return
        }
        val service = Intent(this, SuPromptMonitorService::class.java)
        try {
            if (android.os.Build.VERSION.SDK_INT >= 26) startForegroundService(service)
            else startService(service)
            Toast.makeText(this, "DISU real-time approval monitor starting.", Toast.LENGTH_SHORT).show()
        } catch (e: Exception) {
            Toast.makeText(this, "Could not start approval monitor: " + (e.message ?: e.javaClass.simpleName), Toast.LENGTH_LONG).show()
        }
    }

    override fun onPause() {
        promptPollingActive = false
        promptHandler.removeCallbacks(promptPoll)
        super.onPause()
    }

    private fun pollPendingRequestsForPrompt() {
        if (!autoPromptEnabled || promptDialogVisible ||
            !promptPollInFlight.compareAndSet(false, true)) return
        Thread {
            var handedToUi = false
            try {
                val result = try { rpc(JSONObject().put("op", "request_list")) } catch (_: Exception) { null }
                // Fail closed: an unavailable/unauthorized queue never opens or resolves a prompt.
                if (result == null || !result.optBoolean("ok", false)) return@Thread
                val body = result.optString("result", "")
                if (body == "no pending requests") return@Thread
                val pattern = Regex("^id=([a-z0-9-]+) uid=(\\d+) gid=(\\d+) pid=(\\d+) created_at=(\\d+) command=(.*)$")
                val pending = body.lineSequence().mapNotNull { line ->
                    val match = pattern.matchEntire(line) ?: return@mapNotNull null
                    UiPendingRequest(match.groupValues[1], match.groupValues[2].toInt(),
                        match.groupValues[3].toInt(), match.groupValues[4].toInt(),
                        match.groupValues[5].toLong(), match.groupValues[6])
                }.toList()
                runOnUiThread {
                    try {
                        // Recheck lifecycle and request identity on the UI thread; the set is main-thread-only.
                        if (!promptPollingActive || promptDialogVisible || !autoPromptEnabled ||
                            isFinishing || isDestroyed) return@runOnUiThread
                        val next = pending.firstOrNull { it.id !in promptedRequestIds } ?: return@runOnUiThread
                        promptedRequestIds.add(next.id)
                        if (promptedRequestIds.size > 256) promptedRequestIds.remove(promptedRequestIds.first())
                        showPendingRequestDecision(next)
                    } finally {
                        promptPollInFlight.set(false)
                    }
                }
                handedToUi = true
            } finally {
                if (!handedToUi) promptPollInFlight.set(false)
            }
        }.start()
    }
    private fun dp(value: Int): Int = (value * resources.displayMetrics.density + 0.5f).toInt()

    private fun roundedBackground(fill: Int, stroke: Int, radiusDp: Int): GradientDrawable =
        GradientDrawable().apply {
            setColor(fill)
            cornerRadius = dp(radiusDp).toFloat()
            setStroke(dp(1), stroke)
        }

    private fun card(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(dp(16), dp(14), dp(16), dp(16))
        background = roundedBackground(Color.WHITE, Color.rgb(229, 235, 242), 16)
        elevation = dp(1).toFloat()
        val params = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT
        )
        params.bottomMargin = dp(12)
        layoutParams = params
    }

    private fun bodyText(value: String): TextView = TextView(this).apply {
        text = value
        textSize = 13f
        setTextColor(Color.rgb(93, 108, 128))
        setPadding(0, 0, 0, dp(10))
    }

    private fun sectionTitle(value: String): TextView =
        TextView(this).apply {
            text = value
            textSize = 18f
            setTextColor(Color.rgb(21, 34, 53))
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(0, 0, 0, dp(8))
        }

    private fun button(label: String, enabled: Boolean = true, action: () -> Unit): Button =
        Button(this).apply {
            text = label
            isEnabled = enabled
            isAllCaps = false
            textSize = 14f
            minHeight = dp(48)
            setPadding(dp(14), dp(8), dp(14), dp(8))
            backgroundTintList = android.content.res.ColorStateList.valueOf(
                if (enabled) Color.rgb(23, 107, 97) else Color.rgb(177, 188, 198)
            )
            setTextColor(Color.WHITE)
            setOnClickListener { action() }
        }

    private fun probeModuleBackend() {
        repoText.text = "Checking DISU store and installed module providers…"
        Thread {
            val store = try { rpc(JSONObject().put("op", "module_list")) }
            catch (e: Exception) { JSONObject().put("ok", false).put("result", e.message) }
            val providers = try { rpc(JSONObject().put("op", "module_backend_status")) }
            catch (e: Exception) { JSONObject().put("ok", false).put("result", e.message) }
            val providerState = providers.optString("result", "")
            moduleBackendAvailable = store.optBoolean("ok", false)
            magiskProviderAvailable = providers.optBoolean("ok", false) &&
                providerState.contains("magisk=available")
            kernelSuProviderAvailable = providers.optBoolean("ok", false) &&
                providerState.contains("kernelsu=available")
            runOnUiThread {
                repoText.text = "DISU package store: " +
                    (if (moduleBackendAvailable) "available (inert staging)" else "unavailable") +
                    "\nMagisk provider: " + (if (magiskProviderAvailable) "detected" else "not detected") +
                    "\nKernelSU provider: " + (if (kernelSuProviderAvailable) "detected" else "not detected") +
                    "\n" + providerState
            }
        }.start()
    }

    private fun packageNamesForUid(uid: Int): String {
        return try { packageManager.getPackagesForUid(uid)?.joinToString() ?: "package not visible" }
        catch (_: SecurityException) { "package identity hidden by Android package visibility" }
    }

    private fun showPendingRequests() {
        statusText.text = "Checking pending superuser requests…"
        Thread {
            val result = try { rpc(JSONObject().put("op", "request_list")) }
            catch (e: Exception) { JSONObject().put("ok", false).put("result", e.message) }
            runOnUiThread {
                val body = result.optString("result", "No response")
                statusText.text = body
                if (!result.optBoolean("ok", false)) {
                    AlertDialog.Builder(this).setTitle("Request queue unavailable")
                        .setMessage(body).setPositiveButton("OK", null).show()
                    return@runOnUiThread
                }
                if (body == "no pending requests") {
                    Toast.makeText(this, body, Toast.LENGTH_SHORT).show()
                    return@runOnUiThread
                }
                val pattern = Regex("^id=([a-z0-9-]+) uid=(\\d+) gid=(\\d+) pid=(\\d+) created_at=(\\d+) command=(.*)$")
                val requests = body.lineSequence().mapNotNull { line ->
                    val match = pattern.matchEntire(line) ?: return@mapNotNull null
                    UiPendingRequest(match.groupValues[1], match.groupValues[2].toInt(),
                        match.groupValues[3].toInt(), match.groupValues[4].toInt(),
                        match.groupValues[5].toLong(), match.groupValues[6])
                }.toList()
                if (requests.isEmpty()) {
                    AlertDialog.Builder(this).setTitle("Pending requests")
                        .setMessage("The broker returned an unrecognized request record.\n\n$body")
                        .setPositiveButton("OK", null).show()
                    return@runOnUiThread
                }
                val labels = requests.map { request ->
                    val packages = packageNamesForUid(request.uid)
                    "UID ${request.uid} ($packages)\n${request.command}"
                }
                AlertDialog.Builder(this).setTitle("Pending superuser requests (${requests.size})")
                    .setItems(labels.toTypedArray()) { _, index -> showPendingRequestDecision(requests[index]) }
                    .setNegativeButton("Close", null).show()
            }
        }.start()
    }

    private fun showPendingRequestDecision(request: UiPendingRequest) {
        val packages = packageNamesForUid(request.uid)
        val created = java.text.DateFormat.getDateTimeInstance().format(java.util.Date(request.createdAt * 1000L))
        val message = "Package: $packages\nUID/GID: ${request.uid}/${request.gid}\nPID: ${request.pid}\n" +
            "Time: $created\nCommand: ${request.command}\n\n" +
            "Allow once resumes this waiting request only.\n" +
            "Allow always (bounded) grants this UID for a chosen duration.\n" +
            "Allow always (until reboot) keeps a revocable grant for this UID until reboot or revocation.\n" +
            "Deny, dismissing this dialog, or no answer within the broker's 45-second window denies the request."
        promptDialogVisible = true
        AlertDialog.Builder(this).setTitle("Superuser request ${request.id}").setMessage(message)
            .setPositiveButton("Allow once") { _, _ -> decidePendingRequest(request.id, "allow_once") }
            .setNeutralButton("Allow always…") { _, _ ->
                promptFollowUpPending = true
                showAllowAlwaysChoices(request)
            }
            .setNegativeButton("Deny") { _, _ -> decidePendingRequest(request.id, "deny") }
            .setOnDismissListener {
                if (promptFollowUpPending) promptFollowUpPending = false else promptDialogVisible = false
            }
            .show()
    }

    private fun showAllowAlwaysChoices(request: UiPendingRequest) {
        val labels = arrayOf(
            "Bounded: 15 minutes",
            "Bounded: 1 hour",
            "Bounded: 24 hours",
            "Until revoked (persistent across device reboot)"
        )
        promptDialogVisible = true
        AlertDialog.Builder(this).setTitle("Allow always for UID ${request.uid}?")
            .setItems(labels) { _, which ->
                when (which) {
                    0 -> decidePendingRequest(request.id, "grant", 900L)
                    1 -> decidePendingRequest(request.id, "grant", 3600L)
                    2 -> decidePendingRequest(request.id, "grant", 86400L)
                    else -> {
                        promptFollowUpPending = true
                        confirmPersistentGrant(request)
                    }
                }
            }
            .setNegativeButton("Deny") { _, _ -> decidePendingRequest(request.id, "deny") }
            .setOnDismissListener {
                if (promptFollowUpPending) promptFollowUpPending = false else promptDialogVisible = false
            }
            .show()
    }

    private fun confirmPersistentGrant(request: UiPendingRequest) {
        promptDialogVisible = true
        AlertDialog.Builder(this).setTitle("Persistent grant for UID ${request.uid}?")
            .setMessage(
                "This UID will be allowed to run root commands without another prompt across " +
                    "broker restarts and device reboots. Revoke it from App permissions. " +
                    "The broker records it in the audit log and stores expires_at=0 in policy.json. " +
                    "Confirm by accepting: I_ACCEPT_PERSISTENT_ROOT_RISK"
            )
            .setPositiveButton("I accept persistent root risk") { _, _ ->
                decidePendingRequest(request.id, "allow_always", 0L, "I_ACCEPT_PERSISTENT_ROOT_RISK")
            }
            .setNegativeButton("Deny") { _, _ -> decidePendingRequest(request.id, "deny") }
            .setOnDismissListener {
                if (promptFollowUpPending) promptFollowUpPending = false else promptDialogVisible = false
            }
            .show()
    }

    private fun decidePendingRequest(id: String, decision: String, ttl: Long = 0L, confirm: String? = null) {
        val request = JSONObject().put("op", "request_decide").put("id", id).put("decision", decision)
        if (decision == "grant") request.put("ttl", ttl)
        if (confirm != null) request.put("confirm", confirm)
        rpcAsync(request, statusText)
    }

    private fun showActiveGrants() {
        statusText.text = "Loading active grants…"
        Thread {
            val result = try { rpc(JSONObject().put("op", "list")) }
            catch (e: Exception) {
                JSONObject().put("ok", false).put("result", e.message ?: e.javaClass.simpleName)
            }
            runOnUiThread {
                val body = result.optString("result", "No response")
                statusText.text = body
                if (!result.optBoolean("ok", false)) {
                    AlertDialog.Builder(this).setTitle("Grants unavailable")
                        .setMessage(body).setPositiveButton("OK", null).show()
                    return@runOnUiThread
                }
                val grants = DisuRpcClient.parseActiveGrants(body).filter { it.active }
                if (grants.isEmpty()) {
                    Toast.makeText(this, "No active grants", Toast.LENGTH_SHORT).show()
                    return@runOnUiThread
                }
                val labels = grants.map { grant ->
                    val packages = packageManager.getPackagesForUid(grant.uid)?.joinToString()
                        ?: "no visible package mapping"
                    val expiry = if (grant.permanent) "Persistent — until revoked"
                        else "Expires " + java.text.DateFormat.getDateTimeInstance()
                            .format(java.util.Date(grant.expiresAt * 1000L))
                    "UID ${grant.uid} ($packages)\n$expiry — tap to revoke"
                }
                AlertDialog.Builder(this)
                    .setTitle("Active grants — tap once to revoke")
                    .setItems(labels.toTypedArray()) { _, which ->
                        val uid = grants[which].uid
                        rpcAsync(JSONObject().put("op", "deny").put("uid", uid.toLong()), statusText)
                    }
                    .setNegativeButton("Close", null)
                    .show()
            }
        }.start()
    }

    private fun showPolicyMenu() {
        val uid = targetUid.text.toString().toUIntOrNull()
        if (uid == null || uid > Int.MAX_VALUE.toUInt()) {
            Toast.makeText(this, "Enter a valid target UID first", Toast.LENGTH_SHORT).show()
            return
        }
        val options = arrayOf(
            "Allow 60 seconds",
            "Allow 1 hour",
            "Allow 365 days",
            "Allow always (persistent, until revoked)",
            "Deny / revoke"
        )
        AlertDialog.Builder(this)
            .setTitle("Policy for UID $uid")
            .setItems(options) { _, which ->
                when (which) {
                    4 -> rpcAsync(JSONObject().put("op", "deny").put("uid", uid.toLong()), statusText)
                    3 -> rpcAsync(
                        JSONObject().put("op", "grant")
                            .put("uid", uid.toLong())
                            .put("permanent", true),
                        statusText
                    )
                    else -> {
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

    private fun showRepositoryPicker() {
        val sources = ModuleRepositories.sources(this).filter { it.enabled }
        if (sources.isEmpty()) {
            Toast.makeText(this, "No enabled repositories", Toast.LENGTH_SHORT).show()
            return
        }
        AlertDialog.Builder(this)
            .setTitle("Select module repository")
            .setItems(sources.map { "${it.name} [${it.ecosystem}]" }.toTypedArray()) { _, which ->
                browseRepository(sources[which])
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun browseRepository(source: RepositorySource) {
        repoText.text = "Fetching ${source.name}…"
        Thread {
            val result = try { ModuleRepositories.fetchCatalog(this, source) to null }
            catch (e: Exception) { null to (e.message ?: e.javaClass.simpleName) }
            runOnUiThread {
                val modules = result.first
                if (modules == null) {
                    repoText.text = "${source.name}: catalog refresh failed — ${result.second}"
                    return@runOnUiThread
                }
                repoText.text = "${source.name}: ${modules.size} modules; source ${source.catalogUrl}"
                showModuleCatalog(source, modules)
            }
        }.start()
    }

    private fun showModuleCatalog(source: RepositorySource, modules: List<CatalogModule>) {
        val search = EditText(this).apply { hint = "Filter modules"; setSingleLine(true) }
        val list = ListView(this)
        val filtered = modules.toMutableList()
        val adapter = ArrayAdapter(this, android.R.layout.simple_list_item_1,
            filtered.map { "${it.name}  ·  ${it.version}\n${it.author}" })
        list.adapter = adapter
        list.setOnItemClickListener { _, _, position, _ -> showModuleDetails(filtered[position]) }
        search.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {
                val query = s?.toString()?.trim()?.lowercase().orEmpty()
                filtered.clear()
                filtered.addAll(modules.filter {
                    it.name.lowercase().contains(query) || it.id.lowercase().contains(query) ||
                        it.summary.lowercase().contains(query) || it.author.lowercase().contains(query)
                })
                adapter.clear()
                adapter.addAll(filtered.map { "${it.name}  ·  ${it.version}\n${it.author}" })
                adapter.notifyDataSetChanged()
            }
            override fun afterTextChanged(s: android.text.Editable?) {}
        })
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(16, 8, 16, 8)
            addView(search)
            addView(list, LinearLayout.LayoutParams(-1, 0, 1f))
        }
        AlertDialog.Builder(this)
            .setTitle("${source.name} (${modules.size})")
            .setView(layout)
            .setNegativeButton("Close", null)
            .show()
    }

    private fun showModuleDetails(module: CatalogModule) {
        moduleText.text = "Loading release metadata for ${module.name}…"
        Thread {
            val resolved = try { ModuleRepositories.resolveRelease(module) to null }
            catch (e: Exception) { null to (e.message ?: e.javaClass.simpleName) }
            runOnUiThread {
                val release = resolved.first
                if (release == null) {
                    AlertDialog.Builder(this).setTitle(module.name)
                        .setMessage("Release metadata unavailable: ${resolved.second}")
                        .setPositiveButton("OK", null).show()
                    return@runOnUiThread
                }
                val digest = release.expectedSha256 ?: "Not supplied by repository"
                val body = "${release.summary}\n\nAuthor: ${release.author}\n" +
                    "Version: ${release.version} (${release.versionCode})\n" +
                    "Source: ${release.sourceName}\nRelease: ${release.releaseUrl ?: release.zipUrl}\n" +
                    "SHA-256: $digest\nImmutable release: ${release.immutable}\n\n" +
                    "A catalog digest proves byte integrity only, not that a module is safe. " +
                    "The DISU package store is inert: it does not run install.sh, service.sh, " +
                    "uninstall.sh, or boot hooks."
                val actionLabel = if (moduleBackendAvailable) "Download and stage (inert)" else "Download for review only"
                AlertDialog.Builder(this).setTitle(release.name).setMessage(body)
                    .setPositiveButton(actionLabel) { _, _ ->
                        if (release.expectedSha256 == null) {
                            AlertDialog.Builder(this).setTitle("Unverified release")
                                .setMessage("This repository did not provide a SHA-256 digest. The app can calculate a local digest, but it cannot authenticate the publisher's intended bytes. Continue only if you trust this source.")
                                .setPositiveButton("Continue") { _, _ -> downloadAndStage(release, moduleBackendAvailable) }
                                .setNegativeButton("Cancel", null).show()
                        } else downloadAndStage(release, moduleBackendAvailable)
                    }
                    .setNegativeButton("Cancel", null).show()
            }
        }.start()
    }

    private fun downloadAndStage(module: CatalogModule, stage: Boolean) {
        moduleText.text = "Downloading ${module.name}…"
        Thread {
            val result = try {
                val downloaded = ModuleRepositories.download(module, cacheDir)
                if (!stage) {
                    Pair(downloaded, JSONObject().put("ok", true)
                        .put("result", "downloaded for review only; sha256=${downloaded.sha256}; path=${downloaded.file.absolutePath}"))
                } else {
                    val response = rpc(JSONObject().put("op", "module_install")
                        .put("id", module.id).put("path", downloaded.file.absolutePath)
                        .put("sha256", downloaded.sha256))
                    if (response.optBoolean("ok", false)) downloaded.file.delete()
                    Pair(downloaded, response)
                }
            } catch (e: Exception) { null to JSONObject().put("ok", false)
                .put("errno", -1).put("result", e.message ?: e.javaClass.simpleName) }
            runOnUiThread {
                val response = result.second
                val ok = response.optBoolean("ok", false)
                val message = response.optString("result", "No broker response")
                moduleText.text = if (!ok) "Stage failed: $message"
                    else (if (stage) "Staged (inert): " else "Downloaded for review: ") + message
                if (ok && stage) Toast.makeText(this, "Module stored; no scripts were executed", Toast.LENGTH_LONG).show()
                else if (ok) Toast.makeText(this, "Archive downloaded for review only", Toast.LENGTH_LONG).show()
                else Toast.makeText(this, "Module staging failed: $message", Toast.LENGTH_LONG).show()
            }
        }.start()
    }

    private fun showAddRepositoryDialog() {
        val name = EditText(this).apply { hint = "Repository name" }
        val url = EditText(this).apply { hint = "HTTPS index URL or GitHub owner/repository URL"; setSingleLine(true) }
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(24, 8, 24, 0)
            addView(name); addView(url)
        }
        AlertDialog.Builder(this).setTitle("Add repository")
            .setView(layout)
            .setPositiveButton("Choose adapter") { _, _ ->
                val adapters = arrayOf("Custom JSON v1", "GitHub owner/repository (disu-modules.json)", "Magisk MMRL JSON v2", "KernelSU catalog")
                val ids = arrayOf("custom-json-v1", "github-repo-json-v1", "magisk-mmrl-json-v2", "kernelsu-catalog")
                AlertDialog.Builder(this).setTitle("Repository format")
                    .setItems(adapters) { _, index ->
                        try {
                            ModuleRepositories.addCustom(this, name.text.toString(), url.text.toString(), ids[index])
                            repoText.text = "Added ${name.text}; new sources are disabled by default. Enable it in Manage repositories."
                        } catch (e: Exception) {
                            Toast.makeText(this, e.message ?: "Repository rejected", Toast.LENGTH_LONG).show()
                        }
                    }.show()
            }
            .setNegativeButton("Cancel", null).show()
    }

    private fun showManageRepositoriesDialog() {
        val sources = ModuleRepositories.sources(this)
        AlertDialog.Builder(this).setTitle("Repository settings")
            .setItems(sources.map { "${if (it.enabled) "[ON]" else "[OFF]"} ${it.name} ${if (it.bundled) "(bundled)" else ""}" }.toTypedArray()) { _, index ->
                val source = sources[index]
                val sync = if (source.lastSuccessfulSyncMillis == 0L) "Never synced"
                    else java.text.DateFormat.getDateTimeInstance().format(java.util.Date(source.lastSuccessfulSyncMillis))
                val detail = "${source.catalogUrl}\nAdapter: ${source.adapter}\nTrust: ${source.trustLabel}\nLast successful sync: $sync\nPinned index SHA-256: ${source.pinnedIndexSha256 ?: "not synced"}"
                val actions = if (source.bundled) arrayOf(if (source.enabled) "Disable" else "Enable")
                    else arrayOf(if (source.enabled) "Disable" else "Enable", "Remove")
                AlertDialog.Builder(this).setTitle(source.name).setMessage(detail).setItems(actions) { _, action ->
                    if (action == 1 && !source.bundled) {
                        try { ModuleRepositories.remove(this, source) }
                        catch (e: Exception) { Toast.makeText(this, e.message, Toast.LENGTH_LONG).show() }
                    } else ModuleRepositories.setEnabled(this, source, !source.enabled)
                    showManageRepositoriesDialog()
                }.setNegativeButton("Cancel", null).show()
            }.setNegativeButton("Close", null).show()
    }

    private fun showInstalledModules() {
        moduleText.text = "Reading staged module registry…"
        Thread {
            val result = try { rpc(JSONObject().put("op", "module_list")) }
            catch (e: Exception) { JSONObject().put("ok", false).put("result", e.message) }
            runOnUiThread {
                val body = result.optString("result", "No response")
                moduleText.text = body
                moduleBackendAvailable = result.optBoolean("ok", false)
                if (!result.optBoolean("ok", false) || body == "no modules") return@runOnUiThread
                val ids = Regex("(?:^|\\n)id=([A-Za-z0-9._-]+)").findAll(body).map { it.groupValues[1] }.toList()
                if (ids.isNotEmpty()) AlertDialog.Builder(this).setTitle("Staged modules")
                    .setItems(ids.toTypedArray()) { _, index -> showInstalledModuleActions(ids[index]) }
                    .setNegativeButton("Close", null).show()
            }
        }.start()
    }

    private fun showInstalledModuleActions(id: String) {
        Thread {
            val result = try { rpc(JSONObject().put("op", "module_inspect").put("id", id)) }
            catch (e: Exception) { JSONObject().put("ok", false).put("result", e.message) }
            runOnUiThread {
                val state = result.optString("result", "No response")
                if (!result.optBoolean("ok", false)) {
                    AlertDialog.Builder(this).setMessage(state).setPositiveButton("OK", null).show()
                    return@runOnUiThread
                }
                val enabled = state.contains("enabled=true")
                val actions = mutableListOf(
                    if (enabled) "Disable (DISU metadata only)" else "Enable (DISU metadata only)"
                )
                val providers = mutableListOf<String>()
                if (magiskProviderAvailable) {
                    actions.add("Install using Magisk (executes module installer)")
                    providers.add("magisk")
                }
                if (kernelSuProviderAvailable) {
                    actions.add("Install using KernelSU (executes module installer)")
                    providers.add("kernelsu")
                }
                actions.add("Remove staged package")
                AlertDialog.Builder(this).setTitle(id).setMessage(state)
                    .setItems(actions.toTypedArray()) { _, action ->
                        when {
                            action == 0 -> rpcAsync(JSONObject()
                                .put("op", if (enabled) "module_disable" else "module_enable")
                                .put("id", id), moduleText)
                            action > 0 && action <= providers.size ->
                                confirmProviderInstall(id, providers[action - 1])
                            else -> AlertDialog.Builder(this).setTitle("Remove staged package?")
                                .setMessage("This removes the inert private package and metadata. No module uninstall script will run.")
                                .setPositiveButton("Remove") { _, _ ->
                                    rpcAsync(JSONObject().put("op", "module_remove").put("id", id), moduleText)
                                }.setNegativeButton("Cancel", null).show()
                        }
                    }.setNegativeButton("Close", null).show()
            }
        }.start()
    }

    private fun confirmProviderInstall(id: String, provider: String) {
        val label = if (provider == "magisk") "Magisk" else "KernelSU"
        AlertDialog.Builder(this).setTitle("Install with $label?")
            .setMessage(
                "This hands the staged ZIP to the real $label installer. Its installer/customization scripts may execute with root privileges, alter /data/adb, change systemless mounts, install boot hooks, or require a reboot. DISU cannot roll back arbitrary provider scripts. Install only modules from sources you independently trust."
            )
            .setPositiveButton("I understand — install") { _, _ ->
                moduleText.text = "Delegating $id to $label…"
                rpcAsync(JSONObject().put("op", "module_provider_install")
                    .put("id", id).put("provider", provider)
                    .put("confirm", "INSTALL_MODULE_WITH_PROVIDER"), moduleText)
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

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
