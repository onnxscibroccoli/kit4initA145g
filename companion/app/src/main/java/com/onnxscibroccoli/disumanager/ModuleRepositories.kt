package com.onnxscibroccoli.disumanager

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.security.MessageDigest
import java.util.Locale

internal data class RepositorySource(
    val id: String,
    val name: String,
    val ecosystem: String,
    val adapter: String,
    val catalogUrl: String,
    val indexUrl: String,
    val description: String,
    val enabled: Boolean,
    val bundled: Boolean,
    val trustLabel: String,
    val lastSuccessfulSyncMillis: Long,
    val pinnedIndexSha256: String?
)

internal data class CatalogModule(
    val id: String,
    val name: String,
    val summary: String,
    val author: String,
    val version: String,
    val versionCode: Long,
    val sourceId: String,
    val sourceName: String,
    val detailUrl: String,
    val zipUrl: String,
    val expectedSha256: String?,
    val releaseUrl: String?,
    val immutable: Boolean
)

internal data class DownloadedModule(val file: File, val sha256: String, val verified: Boolean)

internal object ModuleRepositories {
    private const val PREFS = "module_repository_registry"
    private const val CUSTOM_KEY = "custom_sources"
    private const val DISABLED_KEY = "disabled_sources"
    private const val MAX_INDEX_BYTES = 8 * 1024 * 1024
    private const val MAX_ZIP_BYTES = 64 * 1024 * 1024
    private const val MAX_REDIRECTS = 4

    fun sources(context: Context): List<RepositorySource> {
        val root = JSONObject(
            context.assets.open("repos.json").bufferedReader(Charsets.UTF_8).use { it.readText() }
        )
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val disabled = prefs.getStringSet(DISABLED_KEY, emptySet()).orEmpty()
        val result = mutableListOf<RepositorySource>()
        val entries = root.optJSONArray("repositories") ?: JSONArray()
        for (i in 0 until entries.length()) {
            val item = entries.optJSONObject(i) ?: continue
            val adapter = item.optString("adapter")
            val index = item.optString("index_url").ifBlank {
                if (adapter == "kernelsu-catalog") "https://modules.kernelsu.org/api/v1/modules.json"
                else if (adapter == "magisk-mmrl-json-v2") "https://magisk-modules-alt-repo.github.io/json-v2/json/modules.json"
                else ""
            }
            result += RepositorySource(
                item.optString("id"), item.optString("name"), item.optString("ecosystem"),
                adapter, item.optString("catalog_url"), index, item.optString("description"),
                !disabled.contains(item.optString("id")), true, "upstream-reference",
                prefs.getLong("last_sync_${item.optString("id")}", 0L),
                prefs.getString("index_sha_${item.optString("id")}", null)
            )
        }
        val custom = prefs.getString(CUSTOM_KEY, "[]") ?: "[]"
        val customArray = JSONArray(custom)
        for (i in 0 until customArray.length()) {
            val item = customArray.optJSONObject(i) ?: continue
            val id = item.optString("id")
            result += RepositorySource(
                id, item.optString("name"), item.optString("ecosystem", "custom"),
                item.optString("adapter"), item.optString("catalog_url"), item.optString("index_url"),
                item.optString("description"), !disabled.contains(id), false, "user-added-unverified",
                prefs.getLong("last_sync_$id", 0L), prefs.getString("index_sha_$id", null)
            )
        }
        return result
    }

    fun addCustom(context: Context, name: String, indexUrl: String, adapter: String) {
        val cleanName = name.trim().take(80)
        if (cleanName.isBlank()) throw IOException("Repository name is required")
        if (adapter != "custom-json-v1" && adapter != "github-repo-json-v1" &&
            adapter != "magisk-mmrl-json-v2" && adapter != "kernelsu-catalog")
            throw IOException("Unsupported repository adapter")
        validateHttpsUrl(indexUrl)
        var effectiveIndexUrl = indexUrl.trim()
        if (adapter == "github-repo-json-v1") {
            val uri = URI(effectiveIndexUrl)
            val parts = uri.path.trim('/').split('/')
            if (!uri.host.equals("github.com", true) || parts.size != 2 ||
                !parts[0].matches(Regex("[A-Za-z0-9-]{1,39}")) ||
                !parts[1].removeSuffix(".git").matches(Regex("[A-Za-z0-9._-]{1,100}")))
                throw IOException("GitHub source must be https://github.com/OWNER/REPOSITORY")
            val owner = parts[0]
            val repo = parts[1].removeSuffix(".git")
            effectiveIndexUrl = "https://api.github.com/repos/$owner/$repo/contents/disu-modules.json"
        }
        val id = "custom-" + sha256(indexUrl.toByteArray(Charsets.UTF_8)).take(16)
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val array = JSONArray(prefs.getString(CUSTOM_KEY, "[]") ?: "[]")
        for (i in 0 until array.length()) {
            if (array.optJSONObject(i)?.optString("id") == id) throw IOException("Repository already exists")
        }
        val item = JSONObject()
            .put("id", id).put("name", cleanName).put("ecosystem", "custom")
            .put("adapter", adapter).put("catalog_url", indexUrl).put("index_url", effectiveIndexUrl)
            .put("description", "User-added source; provenance is not an endorsement.")
        array.put(item)
        val disabled = prefs.getStringSet(DISABLED_KEY, emptySet()).orEmpty().toMutableSet()
        disabled.add(id)
        prefs.edit().putString(CUSTOM_KEY, array.toString()).putStringSet(DISABLED_KEY, disabled).apply()
    }

    fun setEnabled(context: Context, source: RepositorySource, enabled: Boolean) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val disabled = prefs.getStringSet(DISABLED_KEY, emptySet()).orEmpty().toMutableSet()
        if (enabled) disabled.remove(source.id) else disabled.add(source.id)
        prefs.edit().putStringSet(DISABLED_KEY, disabled).apply()
    }

    fun remove(context: Context, source: RepositorySource) {
        if (source.bundled) throw IOException("Bundled repositories cannot be removed")
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val old = JSONArray(prefs.getString(CUSTOM_KEY, "[]") ?: "[]")
        val next = JSONArray()
        for (i in 0 until old.length()) {
            val item = old.optJSONObject(i) ?: continue
            if (item.optString("id") != source.id) next.put(item)
        }
        val disabled = prefs.getStringSet(DISABLED_KEY, emptySet()).orEmpty().toMutableSet()
        disabled.remove(source.id)
        prefs.edit().putString(CUSTOM_KEY, next.toString()).putStringSet(DISABLED_KEY, disabled).apply()
    }

    fun fetchCatalog(context: Context, source: RepositorySource): List<CatalogModule> {
        if (!source.enabled) throw IOException("Repository is disabled")
        val responseBytes = fetchBytes(source.indexUrl, if (source.adapter == "github-repo-json-v1") MAX_INDEX_BYTES * 2 else MAX_INDEX_BYTES)
        val bytes = if (source.adapter == "github-repo-json-v1") {
            val api = JSONObject(String(responseBytes, Charsets.UTF_8))
            if (api.optString("encoding") != "base64") throw IOException("GitHub index is not base64 encoded")
            android.util.Base64.decode(api.optString("content").replace("\n", ""), android.util.Base64.DEFAULT)
                .also { if (it.size > MAX_INDEX_BYTES) throw IOException("GitHub module index exceeds size limit") }
        } else responseBytes
        val indexSha = sha256(bytes)
        val root = JSONObject(String(bytes, Charsets.UTF_8))
        val modules = root.optJSONArray("modules") ?: throw IOException("Repository index has no modules array")
        val result = mutableListOf<CatalogModule>()
        for (i in 0 until modules.length()) {
            val item = modules.optJSONObject(i) ?: continue
            val id = item.optString("id").trim()
            val name = item.optString("name").trim()
            if (!id.matches(Regex("[A-Za-z0-9._-]{1,64}")) || name.isBlank()) continue
            when (source.adapter) {
                "kernelsu-catalog" -> {
                    val stable = item.optJSONObject("stable") ?: JSONObject()
                    val detail = item.optString("detail")
                    result += CatalogModule(
                        id, name, item.optString("summary"), item.optJSONArray("authors")?.let { authors ->
                            (0 until authors.length()).mapNotNull { authors.optJSONObject(it)?.optString("name") }.joinToString(", ")
                        } ?: "", stable.optString("version"), stable.optLong("versionCode"),
                        source.id, source.name, resolveUrl("https://modules.kernelsu.org/", detail), "", null, null, false
                    )
                }
                "magisk-mmrl-json-v2" -> {
                    val versions = item.optJSONArray("versions")
                    val latest = (0 until (versions?.length() ?: 0)).mapNotNull { versions?.optJSONObject(it) }
                        .maxByOrNull { it.optLong("versionCode") }
                    val zip = latest?.optString("zipUrl").orEmpty()
                    result += CatalogModule(
                        id, name, item.optString("description"), item.optString("author"),
                        latest?.optString("version") ?: item.optString("version"),
                        latest?.optLong("versionCode") ?: item.optLong("versionCode"),
                        source.id, source.name, item.optString("readme"), zip,
                        latest?.optString("sha256")?.takeIf { it.matches(Regex("[0-9a-fA-F]{64}")) },
                        item.optString("support").takeIf { it.startsWith("https://") }, false
                    )
                }
                "custom-json-v1", "github-repo-json-v1" -> {
                    val zip = item.optString("zipUrl")
                    if (!zip.startsWith("https://")) continue
                    result += CatalogModule(
                        id, name, item.optString("description"), item.optString("author"),
                        item.optString("version"), item.optLong("versionCode"), source.id, source.name,
                        item.optString("detailUrl"), zip,
                        item.optString("sha256").takeIf { it.matches(Regex("[0-9a-fA-F]{64}")) },
                        item.optString("releaseUrl").takeIf { it.startsWith("https://") },
                        item.optBoolean("immutable", false)
                    )
                }
                else -> throw IOException("Unknown repository adapter: ${source.adapter}")
            }
        }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putLong("last_sync_${source.id}", System.currentTimeMillis())
            .putString("index_sha_${source.id}", indexSha).apply()
        return result.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
    }

    fun resolveRelease(module: CatalogModule): CatalogModule {
        if (module.zipUrl.isNotBlank()) return module
        if (module.detailUrl.isBlank()) throw IOException("No module release metadata is available")
        val root = JSONObject(String(fetchBytes(module.detailUrl, MAX_INDEX_BYTES), Charsets.UTF_8))
        val releases = root.optJSONArray("releases") ?: JSONArray()
        val release = (0 until releases.length()).mapNotNull { releases.optJSONObject(it) }
            .filter { !it.optBoolean("prerelease", false) }
            .maxByOrNull { it.optLong("versionCode") }
            ?: root.optJSONObject("stable") ?: throw IOException("No stable module release found")
        val zip = release.optJSONObject("zip")
        val url = zip?.optString("url").orEmpty()
        if (url.isBlank()) throw IOException("Release ZIP URL is missing")
        val sha = zip?.optString("sha256")?.lowercase(Locale.US)
            ?.takeIf { it.matches(Regex("[0-9a-f]{64}")) }
        return module.copy(
            version = release.optString("version", release.optString("tag", module.version)),
            versionCode = release.optLong("versionCode", module.versionCode),
            zipUrl = url, expectedSha256 = sha,
            releaseUrl = release.optString("releaseUrl").takeIf { it.startsWith("https://") },
            immutable = release.optBoolean("immutable", false)
        )
    }

    fun download(module: CatalogModule, cacheDir: File): DownloadedModule {
        if (module.zipUrl.isBlank()) throw IOException("Module has no downloadable release")
        val bytes = fetchBytes(module.zipUrl, MAX_ZIP_BYTES)
        val actual = sha256(bytes)
        val expected = module.expectedSha256?.lowercase(Locale.US)
        if (expected != null && actual != expected) throw IOException("Release SHA-256 mismatch")
        val quarantine = File(cacheDir, "disu-quarantine")
        if (!quarantine.exists() && !quarantine.mkdir()) throw IOException("Cannot create private quarantine")
        quarantine.setReadable(false, false); quarantine.setWritable(false, false); quarantine.setExecutable(false, false)
        quarantine.setReadable(true, true); quarantine.setWritable(true, true); quarantine.setExecutable(true, true)
        val safeId = module.id.replace(Regex("[^A-Za-z0-9._-]"), "_").take(64)
        val suffix = System.currentTimeMillis().toString()
        val finalFile = File(quarantine, "$safeId-${module.versionCode}-$suffix.zip")
        val temp = File(quarantine, ".$safeId-${module.versionCode}-$suffix.part")
        java.io.FileOutputStream(temp).use { output ->
            output.write(bytes)
            output.flush()
            output.fd.sync()
        }
        if (!temp.renameTo(finalFile)) {
            temp.delete()
            throw IOException("Cannot publish downloaded module to quarantine")
        }
        return DownloadedModule(finalFile, actual, expected != null)
    }

    private fun fetchBytes(initialUrl: String, maxBytes: Int): ByteArray {
        var current = initialUrl
        repeat(MAX_REDIRECTS + 1) { redirectCount ->
            validateHttpsUrl(current)
            val connection = URL(current).openConnection() as HttpURLConnection
            connection.connectTimeout = 10000
            connection.readTimeout = 20000
            connection.instanceFollowRedirects = false
            connection.setRequestProperty("Accept", "application/json, application/zip, application/octet-stream")
            connection.setRequestProperty("User-Agent", "DISU-Manager/0.2")
            try {
                val code = connection.responseCode
                if (code in 300..399) {
                    if (redirectCount >= MAX_REDIRECTS) throw IOException("Too many HTTPS redirects")
                    current = connection.getHeaderField("Location")?.let { resolveUrl(current, it) }
                        ?: throw IOException("Redirect has no Location")
                    validateHttpsUrl(current)
                    return@repeat
                }
                if (code !in 200..299) throw IOException("HTTP $code from repository")
                val length = connection.contentLengthLong
                if (length > maxBytes) throw IOException("Repository response exceeds size limit")
                val output = ByteArrayOutputStream()
                connection.inputStream.use { input ->
                    val buffer = ByteArray(16384)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (output.size() + count > maxBytes) throw IOException("Repository response exceeds size limit")
                        output.write(buffer, 0, count)
                    }
                }
                return output.toByteArray()
            } finally {
                connection.disconnect()
            }
        }
        throw IOException("Repository redirect resolution failed")
    }

    private fun validateHttpsUrl(value: String) {
        val uri = try { URI(value) } catch (e: Exception) { throw IOException("Invalid repository URL", e) }
        val host = uri.host ?: throw IOException("Repository URL has no host")
        if (!"https".equals(uri.scheme, true) || uri.userInfo != null || uri.fragment != null ||
            host.equals("localhost", true) || host.endsWith(".localhost", true) ||
            host.matches(Regex("[0-9.]+")) || host.contains(":"))
            throw IOException("Only public HTTPS repository URLs are allowed")
        if (uri.port != -1 && uri.port != 443) throw IOException("Custom HTTPS ports are not allowed")
    }

    private fun resolveUrl(base: String, relative: String): String =
        try { URI(base).resolve(relative).toString() } catch (e: Exception) { throw IOException("Invalid release URL", e) }

    private fun sha256(value: ByteArray): String = MessageDigest.getInstance("SHA-256")
        .digest(value).joinToString("") { "%02x".format(it) }
}
