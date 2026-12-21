package com.onnxscibroccoli.disumanager

import android.app.Activity
import android.app.AlertDialog
import android.os.Bundle
import android.widget.Toast
import org.json.JSONObject
import java.text.DateFormat
import java.util.Date

/**
 * Real-time translucent GUI superuser approval pop-up.
 * Launched by the DISU broker via ACTION_SU_PROMPT when an ungranted su request arrives.
 * Always re-verifies the pending request against the live broker via SO_PEERCRED-authenticated
 * request_list RPC before displaying controls; Intent extras are never trusted as authorization.
 */
class SuPromptActivity : Activity() {
    private var activeDialog: AlertDialog? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The persistent overlay monitor is authoritative while active. The broker's
        // legacy am-start remains a best-effort fallback, but must not duplicate UI.
        if (SuPromptMonitorService.isRunning) {
            finish()
            return
        }
        setFinishOnTouchOutside(false)
        val requestedId = intent?.getStringExtra(EXTRA_REQUEST_ID).orEmpty()
        verifyAndShowPrompt(requestedId)
    }

    override fun onDestroy() {
        activeDialog?.dismiss()
        activeDialog = null
        super.onDestroy()
    }

    private fun packageNamesForUid(uid: Int): String {
        return try {
            packageManager.getPackagesForUid(uid)?.joinToString() ?: "package not visible"
        } catch (_: SecurityException) {
            "package identity hidden by Android package visibility"
        }
    }

    private fun verifyAndShowPrompt(requestedId: String) {
        Thread {
            val response = try {
                DisuRpcClient.rpc(JSONObject().put("op", "request_list"))
            } catch (e: Exception) {
                JSONObject().put("ok", false).put("result", e.message ?: e.javaClass.simpleName)
            }
            val ok = response.optBoolean("ok", false)
            val body = response.optString("result", "")
            val pendingList = if (ok) DisuRpcClient.parsePendingRequests(body) else emptyList()
            // A stale or malformed request ID must never redirect approval to another request.
            val target = if (requestedId.isNotEmpty()) {
                pendingList.firstOrNull { it.id == requestedId }
            } else {
                null
            }
            runOnUiThread {
                if (isFinishing || isDestroyed) return@runOnUiThread
                if (!ok) {
                    Toast.makeText(
                        this,
                        "DISU broker unavailable: $body",
                        Toast.LENGTH_LONG
                    ).show()
                    finish()
                    return@runOnUiThread
                }
                if (target == null) {
                    Toast.makeText(
                        this,
                        "Superuser request expired or already handled",
                        Toast.LENGTH_SHORT
                    ).show()
                    finish()
                    return@runOnUiThread
                }
                showDecisionDialog(target)
            }
        }.start()
    }

    private fun showDecisionDialog(request: PendingSuRequest) {
        val packages = packageNamesForUid(request.uid)
        val created = DateFormat.getTimeInstance().format(Date(request.createdAt * 1000L))
        val message = "PackageManager UID mapping: $packages\n" +
            "UID: ${request.uid}  GID: ${request.gid}  PID: ${request.pid}\n" +
            "Time: $created\n" +
            "Command: ${request.command}\n\n" +
            "Allow Once: permits this single request only.\n" +
            "Allow Always: persists a revocable root grant for UID ${request.uid}.\n" +
            "Deny: rejects immediately (default-deny)."

        activeDialog?.dismiss()
        activeDialog = AlertDialog.Builder(this)
            .setTitle("Superuser Request (${request.id})")
            .setMessage(message)
            .setCancelable(false)
            .setPositiveButton("Allow Once") { _, _ ->
                submitDecision(request.id, "allow_once")
            }
            .setNeutralButton("Allow Always") { _, _ ->
                confirmPersistentGrant(request)
            }
            .setNegativeButton("Deny") { _, _ ->
                submitDecision(request.id, "deny")
            }
            .setOnCancelListener {
                finish()
            }
            .show()
    }

    private fun confirmPersistentGrant(request: PendingSuRequest) {
        AlertDialog.Builder(this)
            .setTitle("Allow Always for UID ${request.uid}?")
            .setMessage(
                "This is a persistent root grant. It survives broker restarts and device reboots " +
                    "until revoked from App permissions or disu-ctl. The broker stores expires_at=0 " +
                    "in its root-owned policy.json. Continue only if you accept this risk."
            )
            .setPositiveButton("I accept — Allow Always") { _, _ ->
                submitDecision(request.id, "allow_always")
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun submitDecision(requestId: String, decision: String) {
        Thread {
            val payload = JSONObject()
                .put("op", "request_decide")
                .put("id", requestId)
                .put("decision", decision)
            if (decision == "allow_always") {
                payload.put("confirm", "I_ACCEPT_PERSISTENT_ROOT_RISK")
            }
            val result = try {
                DisuRpcClient.rpc(payload)
            } catch (e: Exception) {
                JSONObject().put("ok", false).put("result", e.message ?: e.javaClass.simpleName)
            }
            runOnUiThread {
                val ok = result.optBoolean("ok", false)
                val summary = result.optString("result", if (ok) "Decision applied" else "Decision failed")
                Toast.makeText(this, summary, Toast.LENGTH_SHORT).show()
                finish()
            }
        }.start()
    }

    companion object {
        const val ACTION_SU_PROMPT = "com.onnxscibroccoli.disumanager.ACTION_SU_PROMPT"
        const val EXTRA_REQUEST_ID = "request_id"
    }
}
