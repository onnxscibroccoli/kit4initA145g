package com.onnxscibroccoli.disumanager

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.net.LocalSocket
import android.net.LocalSocketAddress
import java.io.IOException

class MainActivity : Activity() {
    private lateinit var status: TextView
    private val socketPath = "/data/local/tmp/disu/su.sock"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(28, 32, 28, 24)
        }
        val title = TextView(this).apply {
            text = "DISU Manager"
            textSize = 26f
        }
        val warning = TextView(this).apply {
            text = "SECURITY WARNING\nRoot grants allow an application to execute commands with UID 0. " +
                "Only authorize trusted callers. Global allow-all is intentionally disabled by default."
            textSize = 15f
            setPadding(0, 20, 0, 20)
        }
        status = TextView(this).apply {
            textSize = 16f
            text = "Backend status: not checked"
        }
        val refresh = Button(this).apply {
            text = "Check daemon"
            setOnClickListener { checkDaemon() }
        }
        val note = TextView(this).apply {
            text = "This build is the companion UI foundation. Grant/revoke controls remain disabled until " +
                "the authenticated policy-control protocol and init-domain daemon are installed and verified."
            textSize = 14f
            setPadding(0, 18, 0, 0)
        }
        root.addView(title)
        root.addView(warning)
        root.addView(status)
        root.addView(refresh)
        root.addView(note)
        setContentView(ScrollView(this).apply { addView(root) })
    }

    private fun checkDaemon() {
        status.text = "Backend status: checking…"
        Thread {
            val result = try {
                LocalSocket().use { socket ->
                    socket.connect(LocalSocketAddress(socketPath, LocalSocketAddress.Namespace.FILESYSTEM))
                    "Socket reachable. Protocol negotiation is not yet enabled in this daemon build."
                }
            } catch (e: IOException) {
                "Unavailable: ${e.javaClass.simpleName}: ${e.message ?: "connection failed"}"
            }
            runOnUiThread { status.text = "Backend status: $result" }
        }.start()
    }
}
