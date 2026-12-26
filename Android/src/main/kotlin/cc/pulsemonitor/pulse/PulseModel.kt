package cc.pulsemonitor.pulse

import android.app.Application
import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject

internal object Bridge {
    init {
        System.loadLibrary("PulseAndroid")
    }

    private external fun invoke(data: ByteArray): ByteArray

    fun execute(op: String, fields: Map<String, String> = emptyMap()): JSONObject {
        val payload = JSONObject(fields).put("op", op).toString().toByteArray()
        return JSONObject(invoke(payload).decodeToString())
    }

    // A blocking JNI call cannot see coroutine cancellation on its own.
    suspend fun downloadTheme(fields: Map<String, String>): JSONObject =
        suspendCancellableCoroutine { result ->
            val id = mapOf("requestID" to UUID.randomUUID().toString())
            val pool = Dispatchers.IO.asExecutor()
            result.invokeOnCancellation { pool.execute { execute("cancelTheme", id) } }
            pool.execute {
                if (result.isActive)
                    result.resumeWith(runCatching { execute("themeRepository", fields + id) })
            }
        }
}

private class PanelVault(context: Context) {
    private val storage = context.getSharedPreferences("access", Context.MODE_PRIVATE)
    private val alias = "Pulse.panels"

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let {
            return it
        }
        check(create)
        val params =
            KeyGenParameterSpec.Builder(
                    alias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(params) }
            .generateKey()
    }

    fun read(): String {
        val encoded = storage.getString("book", null) ?: return ""
        val body = Base64.decode(encoded, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, body, 0, 12))
        return Base64.encodeToString(cipher.doFinal(body, 12, body.size - 12), Base64.NO_WRAP)
    }

    fun save(value: String) {
        if (value.isEmpty()) {
            check(storage.edit().remove("book").commit())
            return
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        val encrypted = cipher.iv + cipher.doFinal(Base64.decode(value, Base64.NO_WRAP))
        check(
            storage
                .edit()
                .putString("book", Base64.encodeToString(encrypted, Base64.NO_WRAP))
                .commit()
        )
    }
}

internal typealias RowData = JSONObject

internal fun RowData.str(key: String) = if (isNull(key)) "" else optString(key)

internal fun RowData.flag(key: String) = optBoolean(key, false)

internal fun RowData.num(key: String): Double? = optDouble(key, Double.NaN).takeIf(Double::isFinite)

internal fun RowData.rows(key: String): List<RowData> =
    optJSONArray(key)?.let { array ->
        List(array.length()) { array.getJSONObject(it) }
    } ?: emptyList()

internal fun RowData.labels(key: String) =
    optJSONArray(key)?.let { a -> List(a.length()) { a.getString(it) } } ?: emptyList()

internal fun RowData.series(key: String): List<Double?> =
    optJSONArray(key)?.let { array ->
        List(array.length()) { array.optDouble(it, Double.NaN).takeIf(Double::isFinite) }
    } ?: emptyList()

internal class PulseModel(app: Application) : AndroidViewModel(app) {
    private val preferences = app.getSharedPreferences("appearance", Context.MODE_PRIVATE)
    private val vault = PanelVault(app)
    private val gate = Mutex()

    // Rotation, a font-size change or a new system appearance may recreate
    // the activity. Keep the selected probe snapshot in memory for this session.
    val nodeRoutes = mutableStateMapOf<Int, NodeRoute>()
    val lineSelection = mutableStateOf<LineSelection?>(null)
    var state by mutableStateOf(JSONObject())
        private set

    var ready by mutableStateOf(false)
        private set

    var busy by mutableStateOf(false)
        private set

    var issue by mutableStateOf("")
    var theme by mutableStateOf(ThemeLayout())
        private set

    var accents by mutableStateOf<List<RowData>>(emptyList())
        private set

    var presets by mutableStateOf<List<ThemeLayout>>(emptyList())
        private set

    var recent by mutableStateOf<List<ThemeLayout>>(emptyList())
        private set

    fun applyTheme(layout: ThemeLayout) {
        val edit = preferences.edit().putString("layout", layout.document())
        if (layout !in presets) {
            recent = listOf(layout) + recent.filterNot { it.name == layout.name }.take(7)
            edit.putString("recent", JSONArray(recent.map { it.document() }).toString())
        }
        edit.apply()
        theme = layout
    }

    var mode by mutableIntStateOf(preferences.getInt("mode", 0))
        private set

    val panels
        get() = state.rows("panels")

    val nodes
        get() = state.rows("servers")

    val selected
        get() = panels.find { it.str("id") == state.str("selected") }

    val connected
        get() = panels.isNotEmpty()

    private var ticker: Job? = null

    fun setAppearance(value: Int) {
        mode = value
        preferences.edit().putInt("mode", value).apply()
    }

    fun start() {
        if (ticker?.isActive == true) return
        ticker = viewModelScope.launch {
            if (!ready) {
                issue = ""
                val response = perform("restore") ?: return@launch
                accents = response.rows("accents")
                presets = response.rows("presets").map(::ThemeLayout)
                preferences.getString("recent", null)?.let { cache ->
                    recent =
                        withContext(Dispatchers.IO) {
                            val entries = runCatching { JSONArray(cache) }.getOrDefault(JSONArray())
                            (0 until minOf(8, entries.length())).mapNotNull { index ->
                                runCatching { ThemeLayout.read(entries.getString(index)) }
                                    .getOrNull()
                            }
                        }
                }
                preferences.getString("layout", null)?.let { saved ->
                    theme =
                        withContext(Dispatchers.IO) {
                            runCatching { ThemeLayout.read(saved) }.getOrDefault(ThemeLayout())
                        }
                }
            } else perform("start")
            ready = true
            while (isActive) {
                delay(1000)
                if (connected && !busy) perform("snapshot")
            }
        }
    }

    fun stop() {
        ticker?.cancel()
        ticker = null
        viewModelScope.launch { perform("stop") }
    }

    fun action(op: String, fields: Map<String, String> = emptyMap(), done: (RowData) -> Unit = {}) {
        if (busy) return
        issue = ""
        busy = true
        viewModelScope.launch {
            try {
                perform(op, fields)?.let(done)
            } finally {
                busy = false
            }
        }
    }

    suspend fun perform(op: String, fields: Map<String, String> = emptyMap()): JSONObject? {
        val reply = gate.withLock {
            // A synchronous JNI call may have changed the active account. Apply its
            // state and commit the vault even if the originating page disappeared.
            withContext(NonCancellable) {
                try {
                    val result =
                        withContext(Dispatchers.IO) {
                            val payload =
                                if (op == "restore") mapOf("book" to vault.read()) else fields
                            val response = Bridge.execute(op, payload)
                            (response.remove("vault") as? String)?.let(vault::save)
                            response
                        }
                    result.optJSONObject("state")?.let { next ->
                        if (
                            state.str("session") != next.str("session") ||
                                state.opt("group") != next.opt("group")
                        ) {
                            nodeRoutes.clear()
                            lineSelection.value = null
                        } else if (
                            lineSelection.value != null &&
                                nodes.map { it.str("id") }.toSet() !=
                                    next.rows("servers").map { it.str("id") }.toSet()
                        ) {
                            lineSelection.value = null
                        }
                        state = next
                    }
                    if (result.has("error")) {
                        issue = result.str("error")
                        null
                    } else result
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    issue = "无法访问本机保存的面板信息，请确认设备已解锁。"
                    null
                }
            }
        }
        currentCoroutineContext().ensureActive()
        return reply
    }
}
