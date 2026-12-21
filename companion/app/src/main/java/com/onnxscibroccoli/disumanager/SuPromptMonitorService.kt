package com.onnxscibroccoli.disumanager

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.content.pm.ServiceInfo
import org.json.JSONObject
import java.text.DateFormat
import java.util.Date
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * User-started foreground monitor for DISU requests.
 *
 * Android 10+ background activity launch restrictions make broker-side am start
 * best-effort only. This service is started while MainActivity is foreground,
 * keeps a visible FGS notification, polls the authenticated broker control socket,
 * and renders approvals using TYPE_APPLICATION_OVERLAY only after the user grants
 * SYSTEM_ALERT_WINDOW in Settings. Missing permission or RPC errors never approve.
 */
class SuPromptMonitorService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadScheduledExecutor()
    private val pollBusy = AtomicBoolean(false)
    private var windowManager: WindowManager? = null
    private var overlayView: View? = null
    private var activeRequestId: String? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        startAsForeground()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        if (!Settings.canDrawOverlays(this)) {
            stopSelf()
            return
        }
        isRunning = true
        executor.scheduleWithFixedDelay({ pollRequests() }, 0L, 900L, TimeUnit.MILLISECONDS)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        isRunning = false
        executor.shutdownNow()
        main.post { removeOverlay() }
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "DISU approval monitor", NotificationManager.IMPORTANCE_LOW)
                    .apply { description = "Keeps the user-enabled DISU approval monitor active." }
            )
        }
    }

    private fun startAsForeground() {
        val open = Intent(this, MainActivity::class.java)
        val pending = PendingIntent.getActivity(
            this, 41, open,
            PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle("DISU approval monitor active")
            .setContentText("Watching authenticated superuser requests")
            .setContentIntent(pending)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun pollRequests() {
        if (!pollBusy.compareAndSet(false, true)) return
        try {
            if (!Settings.canDrawOverlays(this)) {
                main.post { removeOverlay() }
                return
            }
            val response = DisuRpcClient.rpc(JSONObject().put("op", "request_list"))
            if (!response.optBoolean("ok", false)) {
                main.post { updateNotification("Broker denied monitor access; approvals remain default-deny") }
                return
            }
            val requests = DisuRpcClient.parsePendingRequests(response.optString("result", ""))
            val next = requests.firstOrNull()
            main.post {
                if (next == null) {
                    removeOverlay()
                } else if (activeRequestId != next.id) {
                    removeOverlay()
                    showRequest(next)
                }
            }
        } catch (_: Exception) {
            main.post { updateNotification("Broker unavailable; no request can be approved") }
        } finally {
            pollBusy.set(false)
        }
    }

    private fun updateNotification(message: String) {
        val manager = getSystemService(NotificationManager::class.java)
        val open = PendingIntent.getActivity(
            this, 41, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        )
        val notification = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID)
            else Notification.Builder(this))
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle("DISU approval monitor active")
            .setContentText(message)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        manager.notify(NOTIFICATION_ID, notification)
    }

    private fun showRequest(request: PendingSuRequest) {
        val packages = try {
            packageManager.getPackagesForUid(request.uid)?.joinToString() ?: "No package mapped"
        } catch (_: Exception) {
            "PackageManager lookup unavailable"
        }
        val created = DateFormat.getTimeInstance().format(Date(request.createdAt * 1000L))
        val details = "Verified UID: " + request.uid + "   GID: " + request.gid +
            "\nVerified PID: " + request.pid +
            "\nPackageManager: " + packages +
            "\nTime: " + created +
            "\nCommand: " + request.command +
            "\n\nAllow Once: this request only.\nAllow Always: persistent until revoked.\nDeny: reject with EACCES."
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(18), dp(20), dp(18))
            setBackgroundColor(Color.rgb(250, 252, 255))
            filterTouchesWhenObscured = true
        }
        panel.addView(TextView(this).apply {
            text = "DISU — Superuser request"
            textSize = 21f
            setTextColor(Color.rgb(18, 43, 67))
            setPadding(0, 0, 0, dp(10))
        })
        panel.addView(ScrollView(this).apply {
            addView(TextView(this@SuPromptMonitorService).apply {
                text = details
                textSize = 15f
                setTextColor(Color.rgb(35, 48, 62))
                setTextIsSelectable(true)
            })
        }, LinearLayout.LayoutParams(-1, dp(190)))
        panel.addView(actionButton("ALLOW ONCE") { submitDecision(request, "allow_once") })
        panel.addView(actionButton("ALLOW ALWAYS") { showPersistentConfirmation(request) })
        panel.addView(actionButton("DENY") { submitDecision(request, "deny") })
        attachOverlay(panel, request.id)
    }

    private fun showPersistentConfirmation(request: PendingSuRequest) {
        removeOverlay()
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(18), dp(20), dp(18))
            setBackgroundColor(Color.rgb(255, 248, 238))
            filterTouchesWhenObscured = true
        }
        panel.addView(TextView(this).apply {
            text = "CONFIRM PERMANENT ROOT GRANT"
            textSize = 19f
            setTextColor(Color.rgb(92, 45, 12))
        })
        panel.addView(TextView(this).apply {
            text = "Grant UID " + request.uid +
                " persistent root execution. The grant survives broker restarts and reboots until revoked. Only continue if this is intentional."
            textSize = 15f
            setTextColor(Color.DKGRAY)
            setPadding(0, dp(12), 0, dp(12))
        })
        panel.addView(actionButton("I ACCEPT — ALLOW ALWAYS") {
            submitDecision(request, "allow_always")
        })
        panel.addView(actionButton("CANCEL") { showRequest(request) })
        attachOverlay(panel, request.id)
    }

    private fun actionButton(label: String, action: () -> Unit): Button {
        return Button(this).apply {
            text = label
            isAllCaps = false
            filterTouchesWhenObscured = true
            setOnClickListener { action() }
        }
    }

    private fun attachOverlay(view: View, requestId: String) {
        if (!Settings.canDrawOverlays(this)) return
        val params = WindowManager.LayoutParams(
            (resources.displayMetrics.widthPixels * 0.90f).toInt(),
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_DIM_BEHIND,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.CENTER
            dimAmount = 0.48f
            if (Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_NEVER
        }
        try {
            windowManager?.addView(view, params)
            overlayView = view
            activeRequestId = requestId
        } catch (_: SecurityException) {
            updateNotification("Overlay permission missing; open DISU Manager to enable it")
        } catch (_: Exception) {
            updateNotification("Could not display approval overlay; request will time out denied")
        }
    }

    private fun removeOverlay() {
        val view = overlayView ?: return
        try { windowManager?.removeView(view) } catch (_: Exception) {}
        overlayView = null
        activeRequestId = null
    }

    private fun submitDecision(request: PendingSuRequest, decision: String) {
        executor.execute {
            try {
                val payload = JSONObject()
                    .put("op", "request_decide")
                    .put("id", request.id)
                    .put("decision", decision)
                if (decision == "allow_always") {
                    payload.put("confirm", "I_ACCEPT_PERSISTENT_ROOT_RISK")
                }
                val response = DisuRpcClient.rpc(payload)
                val ok = response.optBoolean("ok", false)
                val message = response.optString("result", "Decision rejected")
                main.post {
                    removeOverlay()
                    updateNotification(if (ok) message else "Decision failed: " + message)
                }
            } catch (e: Exception) {
                main.post {
                    removeOverlay()
                    updateNotification("Decision RPC failed; broker timeout remains default-deny")
                }
            }
        }
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density + 0.5f).toInt()

    companion object {
        private const val CHANNEL_ID = "disu_approval_monitor"
        private const val NOTIFICATION_ID = 4401
        const val ACTION_START = "com.onnxscibroccoli.disumanager.START_APPROVAL_MONITOR"
        const val ACTION_STOP = "com.onnxscibroccoli.disumanager.STOP_APPROVAL_MONITOR"
        @Volatile var isRunning: Boolean = false
            private set
    }
}
