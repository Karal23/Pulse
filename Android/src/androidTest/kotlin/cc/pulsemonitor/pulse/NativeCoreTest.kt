package cc.pulsemonitor.pulse

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

// Invokes the actual JNI library in the test process. The DEBUG URLProtocol
// handles only reserved .test hosts. No real panel, preferences or vault.
@RunWith(AndroidJUnit4::class)
class NativeCoreTest {
    private fun request(op: String, vararg args: Pair<String, String>): RowData {
        val reply = Bridge.execute(op, mapOf(*args))
        assertFalse("$op failed: ${reply.str("error")}", reply.has("error"))
        return reply
    }

    private fun connect(address: String, vararg args: Pair<String, String>) =
        request("connect", "address" to address, *args).getJSONObject("state")

    private fun removeNewServer(context: Pair<String, String>, name: String, code: String = "") {
        val rows = request("manage", context).rows("managed")
        val id = "id" to rows.single { it.str("name") == name }.str("id")
        val stale = Bridge.execute("deleteNode", mapOf(context, id, "expectedName" to "原名称"))
        assertTrue(stale.has("error"))
        request("deleteNode", context, id, "expectedName" to name, "code" to code)
        val remaining = request("manage", context).rows("managed")
        assertEquals(rows.map { it.str("id") } - id.second, remaining.map { it.str("id") })
        assertTrue(
            Bridge.execute("deleteNode", mapOf(context, id, "expectedName" to name)).has("error")
        )
    }

    private fun checkPanelTasks(context: Pair<String, String>, code: String = "") {
        val servers = request("manage", context).rows("managed")
        val first = "id" to servers.first().str("id")
        fun selected(): String {
            val tasks = request("assignments", context, first).getJSONObject("assignments")
            assertEquals("广州联通", tasks.rows("tasks").single().str("name"))
            assertFalse(tasks.toString().contains("target"))
            return tasks.str("selection")
        }
        assertEquals("[7]", selected())
        val wrong = "id" to servers[1].str("id")
        assertTrue(
            Bridge.execute("saveAssignments", mapOf(context, wrong, "selection" to "[]"))
                .has("error")
        )
        assertTrue(
            Bridge.execute("saveAssignments", mapOf(context, first, "selection" to "[55]"))
                .has("error")
        )
        request("saveAssignments", context, first, "selection" to "[]", "code" to code)
        request("manage", context)
        assertEquals("[]", selected())
        request("saveAssignments", context, first, "selection" to "[7]", "code" to code)
        request("manage", context)
        assertEquals("[7]", selected())
        request("addNode", context, "name" to "临时节点", "code" to code)
        removeNewServer(context, "临时节点", code)
    }

    @Test
    fun importingPreservesActiveAndOlderThemes() {
        val preset = ThemeLayout()
        val presets = listOf(preset)
        var shelf = emptyList<ThemeLayout>()
        for (i in 1..10) shelf = shelf.saving(preset.copy(name = "星图 $i"), presets)
        val current = shelf.first()
        val edited = current.copy(radius = 18)
        shelf = shelf.saving(edited, presets)
        assertEquals("星图 10 2", shelf.first().name)
        assertEquals(shelf, shelf.saving(edited, presets))
        assertEquals(11, shelf.size)
        assertTrue(current in shelf)
        val copy = shelf.first()
        val changed = copy.copy(compact = !copy.compact)
        shelf = shelf.saving(changed, presets, copy)
        assertEquals(changed, shelf.first())
        assertFalse(copy in shelf)
        assertEquals("星图 1", shelf.last().name)
        assertEquals("Pulse 2", shelf.saving(preset, presets).first().name)
        val longName = "星".repeat(32)
        val long = preset.copy(name = longName)
        val duplicate = listOf(long).saving(long.copy(radius = 12), presets).first()
        assertEquals(32, duplicate.name.length)
        assertTrue(duplicate.name.endsWith(" 2"))
        assertThrows(IllegalArgumentException::class.java) {
            shelf.saving(preset.copy(name = "    "), presets)
        }
        assertEquals(11, shelf.size)
    }

    @Test
    fun vectorThemeSurvivesEditingAndExport() {
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        val document = assets.open("Pulse-Prism.pulsetheme").bufferedReader().use { it.readText() }
        val imported = ThemeLayout.read(document)
        assertNotNull(imported.style.skin)
        val edited = imported.copy(name = "自选", compact = !imported.compact)
        val data = edited.document()
        assertTrue(data.toByteArray().size <= 32768)
        assertEquals(edited, ThemeLayout.read(data))
        val invalid = RowData(data)
        invalid.getJSONObject("style").getJSONObject("skin").put("url", "file.test")
        assertTrue(Bridge.execute("theme", mapOf("document" to invalid.toString())).has("error"))
    }

    @Test
    fun themesCannotReadAPanelOrModifyItsSession() {
        val base = ThemeLayout()
        assertEquals(base, ThemeLayout.read(base.document()))
        val edited = base.copy(name = "读数", home = listOf("status"), compact = true)
        assertEquals(edited, ThemeLayout.read(edited.document()))
        val malformed = RowData(edited.document()).put("address", "private.test")
        val result = Bridge.execute("theme", mapOf("document" to malformed.toString()))
        assertTrue(result.has("error"))
        assertFalse(result.has("state"))
        assertFalse(result.has("vault"))
        assertFalse(edited.document().contains("private.test"))
        val extended =
            edited.copy(style = ThemeDesign(layout = "grid", gauge = "ring", history = "step"))
        assertEquals(extended, ThemeLayout.read(extended.document()))
        val reply = request("themeRepository", "address" to "github.test/lab/orbit")
        assertFalse(reply.has("vault"))
        assertFalse(reply.has("state"))
        val imported = ThemeLayout(reply)
        assertEquals("折光", imported.name)
        assertEquals(listOf("cpu", "memory", "quota"), imported.style.metrics)
        assertEquals(imported, ThemeLayout.read(imported.document()))
        val entries = request("themeRepository", "address" to "github.test/lab/collection")
        val choices = entries.rows("choices")
        assertEquals(listOf("岛屿", "折光"), choices.map { it.str("title") })
        assertEquals("Themes/岛屿.pulsetheme", choices.first().str("path"))
        val pick =
            request(
                "themeRepository",
                "address" to "github.test/lab/collection",
                "choice" to choices.first().str("path"),
            )
        assertEquals("青屿", ThemeLayout(pick).name)
        assertTrue(
            Bridge.execute("themeRepository", mapOf("address" to "github.test/lab/invalid"))
                .has("error")
        )
    }

    @Test
    fun cancelThemeImport() = runBlocking {
        val cancelled = async { Bridge.downloadTheme(mapOf("address" to "github.test/lab/slow")) }
        delay(250)
        withTimeout(3000) {
            cancelled.cancelAndJoin()
            assertTrue(cancelled.isCancelled)
            val retry = Bridge.downloadTheme(mapOf("address" to "github.test/lab/orbit"))
            assertEquals("折光", ThemeLayout(retry).name)
        }
    }

    @Test
    fun monitorSessionAndPrivacy() {
        check(BuildConfig.DEBUG)
        val initial = request("restore")
        try {
            assertEquals(
                listOf("Pulse", "青屿", "暮光", "星轨"),
                initial.rows("presets").map { it.str("name") },
            )
            val fleet = connect("fleet.test")
            assertEquals(6, fleet.rows("servers").size)
            assertEquals(6, fleet.getInt("online"))
            val delayed = fleet.rows("servers").single { it.rising() }
            assertTrue(delayed.flag("online"))
            assertEquals("1 条线路延迟升高", delayed.str("attention"))
            assertEquals(1, fleet.rows("servers").count { it.has("attention") })
            assertEquals("630 GB", fleet.traffic("remaining"))
            assertFalse(fleet.flag("manager"))
            for (op in listOf("deleteNode", "saveSite", "assignments", "saveAssignments")) {
                assertTrue(
                    Bridge.execute(op, mapOf("session" to fleet.str("session"))).has("error")
                )
            }
            val id = fleet.rows("servers").first().str("id")
            val pin = request("pin", "id" to id).getJSONObject("state")
            assertTrue(pin.rows("servers").first { it.str("id") == id }.flag("pinned"))
            val history = request("history", "id" to id, "hours" to "1").getJSONObject("history")
            assertTrue(history.series("dates").size > 1)
            assertEquals(3, history.rows("lines").size)
            assertEquals(history.series("dates").size, history.series("cpu").size)
            assertEquals(history.series("dates").size, history.series("tcp_conn").size)
            assertEquals(history.series("dates").size, history.series("load0").size)
            assertTrue(history.getDouble("cpuScale") >= history.getDouble("cpuPeak"))
            val line = history.rows("lines").first()
            val end = history.series("dates").last()!!
            val focused =
                request(
                        "history",
                        "id" to id,
                        "hours" to "1",
                        "probe" to line.str("probe"),
                        "start" to (end - 90.0).toString(),
                        "duration" to "91",
                    )
                    .getJSONObject("history")
            assertEquals(end, focused.getDouble("arrival"), 0.01)
            val missing =
                request(
                        "history",
                        "id" to id,
                        "hours" to "1",
                        "probe" to line.str("probe"),
                        "start" to "0",
                        "duration" to "90",
                    )
                    .getJSONObject("history")
            assertFalse(missing.has("arrival"))
            for (line in history.rows("lines")) {
                assertEquals(history.series("dates").size, line.series("ping").size)
                assertEquals(history.series("dates").size, line.series("loss").size)
            }
            val komari = connect("komari.test")
            assertEquals("Komari", komari.rows("servers").first().str("kind"))
            assertEquals(2, komari.rows("servers").size)
            val hub = connect("hub.test")
            assertEquals("极简探针", hub.rows("servers").first().str("kind"))
            assertEquals(1, hub.getInt("online"))
            request("select")
            var combined: RowData? = null
            repeat(40) {
                if (combined?.rows("servers")?.size != 10) {
                    Thread.sleep(120)
                    request("snapshot").optJSONObject("state")?.let { combined = it }
                }
            }
            assertEquals(10, combined?.rows("servers")?.size)
            assertEquals(9, combined?.getInt("online"))
            assertFalse(combined!!.flag("manager"))

            val privateUser = connect("private.test", "backend" to "cf", "password" to "sample")
            assertFalse(privateUser.flag("manager"))
            assertFalse(privateUser.toString().contains("\"password\":"))
            assertTrue(
                Bridge.execute(
                        "connect",
                        mapOf("backend" to "cf", "address" to "gate.test", "password" to "sample"),
                    )
                    .has("error")
            )
            val agent =
                connect(
                    "gate.test",
                    "backend" to "cf",
                    "password" to "sample",
                    "agent" to "Pulse-Test/1.0",
                )
            assertTrue(agent.rows("servers").isNotEmpty())

            val admin =
                connect(
                    "team.test",
                    "login" to "true",
                    "backend" to "cf",
                    "user" to "operator",
                    "credential" to "sample",
                )
            assertTrue(admin.flag("manager"))
            assertEquals(4, admin.rows("servers").size)
            assertFalse(admin.toString().contains("\"token\":"))
            val context = "session" to admin.str("session")
            val managed = request("manage", context).rows("managed")
            assertEquals(4, managed.size)
            val quotas = request("usage", context)
            assertEquals(5, quotas.rows("usage").size)
            assertEquals(28470, quotas.rows("usage").first().getInt("today"))
            assertEquals(quotas.num("updated"), request("usage", context).num("updated"))
            val cfSite = request("site", context).getJSONObject("site")
            assertFalse(cfSite.toString().contains("app_password"))
            assertFalse(cfSite.toString().contains("sample"))
            assertTrue(cfSite.flag("appPasswordEnabled"))
            assertEquals(8, cfSite.rows("probes").size)
            assertTrue(cfSite.flag("showPrice"))
            request("saveSite", context, "showPrice" to "false")
            assertFalse(request("site", context).getJSONObject("site").flag("showPrice"))
            request("saveSite", context, "showPrice" to "true")
            val staleEdit =
                Bridge.execute(
                    "saveNode",
                    mapOf(context, "id" to managed.first().str("id"), "name" to "过期编辑"),
                )
            assertTrue(staleEdit.str("error").contains("配置已变更"))
            val row = request("manage", context).rows("managed").first()
            val rule =
                RowData().apply {
                    put("id", "cpu-warning")
                    put("metric", "cpu")
                    put("threshold", "87")
                    put("name", "处理器占用")
                    put("mode", "average")
                    put("intervalMinutes", "6")
                    put("servers", org.json.JSONArray(listOf(row.str("id"))))
                }
            request("site", context)
            assertTrue(Bridge.execute("saveSite", mapOf(context, "hours" to "[24]")).has("error"))
            assertTrue(
                Bridge.execute("saveSite", mapOf(context, "trafficAlert" to "101")).has("error")
            )
            val rules = org.json.JSONArray().put(rule).toString()
            request(
                "saveSite",
                context,
                "hours" to "[0,2,20]",
                "label.ct" to "沿海线路",
                "address.ct" to "sample.test:443",
                "offlineMinutes" to "5",
                "reminderHour" to "14",
                "trafficAlert" to "94",
                "rules" to rules,
            )
            val saved = request("site", context).getJSONObject("site")
            assertEquals("[0,2,20]", saved.str("hours"))
            assertEquals("沿海线路", saved.str("label.ct"))
            assertEquals("sample.test:443", saved.str("address.ct"))
            assertEquals("5", saved.str("offlineMinutes"))
            assertEquals("14", saved.str("reminderHour"))
            assertEquals("94", saved.str("trafficAlert"))
            assertEquals(row.str("id"), saved.rows("rules").single().labels("servers").single())
            request("saveSite", context, "rules" to "[]")
            assertTrue(request("site", context).getJSONObject("site").rows("rules").isEmpty())
            request("manage", context)
            val target = "id" to row.str("id")
            val invalid =
                Bridge.execute("saveNode", mapOf(context, target, "expiry" to "2029-02-29"))
            assertTrue(invalid.str("error").contains("到期日"))
            request(
                "saveNode",
                context,
                target,
                "name" to "东京 · 编辑",
                "limit" to "420",
                "expiry" to "2030-08-09",
                "address.cu" to "line.test:443",
                "collectInterval" to "5",
                "pingMode" to "icmp",
                "silenceOffline" to "true",
            )
            val updated = request("manage", context).rows("managed").first()
            assertEquals("东京 · 编辑", updated.str("name"))
            assertEquals(row.str("group"), updated.str("group"))
            assertEquals("420", updated.str("limit"))
            assertEquals("2030-08-09", updated.str("expiry"))
            assertEquals("edge.test:443", updated.str("address.ct"))
            assertEquals("0", updated.str("address.node_1"))
            assertEquals("line.test:443", updated.str("address.cu"))
            assertEquals("5", updated.str("collectInterval"))
            assertEquals("icmp", updated.str("pingMode"))
            assertTrue(updated.flag("silenceOffline"))
            val ids = org.json.JSONArray(managed.map { it.str("id") }.reversed())
            request("order", context, "order" to ids.toString())
            assertEquals(
                managed.last().str("id"),
                request("manage", context).rows("managed").first().str("id"),
            )
            request("addNode", context, "name" to "新节点")
            assertEquals(5, request("manage", context).rows("managed").size)
            removeNewServer(context, "新节点")
            val logout = request("signOut").getJSONObject("state")
            assertFalse(logout.flag("manager"))
            assertNotEquals(admin.str("session"), logout.str("session"))
            assertTrue(Bridge.execute("manage", mapOf(context)).has("error"))
            assertTrue(
                Bridge.execute(
                        "deleteNode",
                        mapOf(context, target, "expectedName" to updated.str("name")),
                    )
                    .has("error")
            )
            val auth =
                connect(
                    "k-lock.test",
                    "login" to "true",
                    "backend" to "komari",
                    "user" to "operator",
                    "credential" to "sample",
                    "code" to "111111",
                )
            assertTrue(auth.flag("manager"))
            val kSession = "session" to auth.str("session")
            val kNode = request("manage", kSession).rows("managed").first()
            request(
                "saveNode",
                kSession,
                "id" to kNode.str("id"),
                "group" to "生产组",
                "code" to "111111",
            )
            assertEquals("生产组", request("manage", kSession).rows("managed").first().str("group"))
            assertTrue(request("site", kSession).getJSONObject("site").str("name").isNotEmpty())
            checkPanelTasks(kSession, "111111")
            val lite = connect("lite.test")
            val visible = lite.rows("servers")
            assertEquals(6, visible.size)
            assertEquals(5, visible.count { it.flag("online") })
            assertTrue(visible.all { it.str("kind") == "Lite" })
            assertEquals("TW", visible.first().str("region"))
            assertEquals("USD 3.25", visible.first().str("residual"))
            assertTrue(lite.flag("monthlyPartial"))
            assertEquals("已统计 5/6 台", quotaSummary(lite.getInt("limited"), lite.getInt("measured")))
            assertEquals("node-0", lite.str("lowest"))
            repeat(4) {
                val summary = request("lines", "force" to "true")
                assertEquals(0, summary.getInt("failedLines"))
                val results = summary.getJSONObject("state").rows("servers")
                assertEquals(
                    visible.map { it.str("id") }.toSet(),
                    results.map { it.str("id") }.toSet(),
                )
                assertTrue(results.filter { it.flag("online") }.all { it.rows("lines").size == 3 })
            }
            val liteLogin =
                connect(
                    "lite-lock.test",
                    "login" to "true",
                    "user" to "operator",
                    "credential" to "sample",
                    "code" to "111111",
                )
            assertTrue(liteLogin.flag("manager"))
            assertEquals(7, liteLogin.rows("servers").size)
            val liteSession = "session" to liteLogin.str("session")
            val liteRow = request("manage", liteSession).rows("managed").first()
            val targetLite = "id" to liteRow.str("id")
            val configured =
                request("nodeConfiguration", liteSession, targetLite).getJSONObject("configured")
            assertEquals("400", configured.str("limit"))
            request("saveNode", liteSession, targetLite, "group" to "示例", "code" to "111111")
            assertEquals("示例", request("manage", liteSession).rows("managed").first().str("group"))
            checkPanelTasks(liteSession, "111111")
            val lockedHub =
                connect(
                    "hub-lock.test",
                    "backend" to "monitor",
                    "login" to "true",
                    "credential" to "sample",
                )
            assertTrue(lockedHub.flag("manager"))
            val hSession = "session" to lockedHub.str("session")
            request("site", hSession)
            request("saveSite", hSession, "name" to "站点 · 测试")
            assertEquals("站点 · 测试", request("site", hSession).getJSONObject("site").str("name"))
            val hNode = request("manage", hSession).rows("managed").first()
            request("saveNode", hSession, "id" to hNode.str("id"), "name" to "测试节点")
            assertEquals("测试节点", request("manage", hSession).rows("managed").first().str("name"))
            checkPanelTasks(hSession)

            val nezha = connect("nezha.test")
            assertEquals(6, nezha.rows("servers").size)
            assertEquals(5, nezha.getInt("online"))
            assertTrue(nezha.has("cumulative") && !nezha.has("monthly"))
            assertFalse(nezha.flag("manager"))
            val japan = nezha.rows("servers").first()
            assertEquals("Nezha Zero", japan.str("kind"))
            assertEquals("亚太", japan.str("group"))
            assertTrue(japan.flag("latencyOnly"))
            assertEquals(29, japan.getInt("days"))
            assertEquals(183L * 1073741824, japan.getLong("remaining"))
            assertFalse(japan.has("net_rx_monthly"))
            assertEquals("CPU", japan.rows("sensors").single().str("name"))
            val nzSeries = request("history", "id" to "1", "hours" to "24").getJSONObject("history")
            assertEquals(3, nzSeries.rows("lines").size)
            assertTrue(nzSeries.rows("lines").all { it.has("median") && it.has("p95") })
            val brief = request("history", "id" to "1", "hours" to "1").getJSONObject("history")
            assertTrue(brief.rows("lines").all { it.has("mean") && it.has("peak") && !it.has("p95") })
            assertTrue(nzSeries.rows("lines").all { it.series("loss").all { n -> n == null } })
            assertNull(nzSeries.num("cpuPeak"))
            assertEquals(0, request("lines").getInt("failedLines"))
            val locked = "address" to "nz-lock.test"
            assertEquals("nezha", request("identify", locked).str("loginBackend"))
            assertEquals("nezha", request("connect", locked).str("loginBackend"))
            val viewed = connect(
                locked.second, "backend" to "nezha", "login" to "true",
                "viewer" to "true", "credential" to "sample",
            )
            assertEquals(7, viewed.rows("servers").size)
            assertFalse(viewed.flag("manager"))
            val signedOut = request("signOut").getJSONObject("state")
            assertFalse(signedOut.rows("servers").any { it.str("id") == "7" })
            val large = connect("forty.test")
            val nodes = large.rows("servers")
            assertEquals(40, nodes.size)
            assertEquals(37, nodes.count { it.flag("online") })
            val groups = nodes.map { it.rows("lines") }
            val current = lossCoverage(groups, null)
            assertEquals(4, current.hosts)
            assertEquals(4, current.affected)
            assertEquals(111, current.observed)
            assertTrue(current.fullLoss > 0)
            val last = lossCoverage(groups, large.series("intervals").lastIndex)
            assertEquals(12, last.affected)
            assertEquals(111, last.observed)
            val lines = groups.flatten()
            assertTrue(lines.any { it.num("loss") == 100.0 && it.num("ping") == null })
            for (line in lines) {
                assertEquals(
                    large.series("intervals").size,
                    line.getJSONArray("elevatedHistory").length(),
                )
                if (!line.flag("active")) {
                    assertNull(line.num("ping"))
                    assertNull(line.num("loss"))
                }
            }
        } finally {
            request("stop")
        }
    }
}
