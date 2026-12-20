package com.cuc.newclass

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.w3c.dom.Element

class CampusShortcutsTest {
    @Test
    fun identityTargetsPreserveExactPackageAndEncoding() {
        val pdd = requireNotNull(CampusIdentity.forTarget("pinduoduo"))
        assertEquals("com.xunmeng.pinduoduo", pdd.packageName)
        assertEquals("pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE", pdd.uri)
        val taobao = requireNotNull(CampusIdentity.forTarget("taobao"))
        assertEquals("com.taobao.taobao", taobao.packageName)
        assertEquals(
            "taobao://m.taobao.com/tbopen/index.html?h5Url=https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1011717%2Flast-mile-fe%2Fend-collect-platform%2Fidentity-code%3Fx-ssr%3Dtrue",
            taobao.uri,
        )
    }

    @Test
    fun rejectsUnknownTargetsAndActions() {
        for (value in listOf(null, "", "TAOBAO", " taobao", "taobao://example", "pinduoduo?tab=ID_CODE")) {
            assertNull(CampusIdentity.forTarget(value))
            assertNull(CampusIdentity.forAction("com.cuc.newclass.shortcut.$value"))
        }
        for (action in listOf(null, "taobao", "newclass://schedule", "com.cuc.newclass.shortcut.settings")) {
            assertNull(CampusIdentity.forAction(action))
            assertNull(CampusShortcutActivity.widgetUri(action))
        }
    }

    @Test
    fun manifestShortcutsMatchPinIdsAndOnlyDispatchKnownActions() {
        val shortcuts = elements("res/xml/campus_shortcuts.xml", "shortcut")
        assertEquals(4, shortcuts.size)
        assertEquals(
            setOf("pinduoduo", "taobao", "schedule", "electricity"),
            shortcuts.map { it.getAttribute("android:shortcutId") }.toSet(),
        )
        for (shortcut in shortcuts) {
            val id = shortcut.getAttribute("android:shortcutId")
            val intent = shortcut.getElementsByTagName("intent").item(0) as Element
            assertEquals("com.cuc.newclass", intent.getAttribute("android:targetPackage"))
            assertEquals(CampusShortcutActivity::class.java.name, intent.getAttribute("android:targetClass"))
            val action = intent.getAttribute("android:action")
            if (id == "schedule" || id == "electricity") {
                assertEquals("newclass://$id", CampusShortcutActivity.widgetUri(action))
                assertNull(CampusIdentity.forAction(action))
            } else {
                assertEquals(id, CampusIdentity.forAction(action)?.target)
                assertNull(CampusShortcutActivity.widgetUri(action))
            }
        }
    }

    @Test
    fun shortcutsHaveTheirOwnTaskAndOnlySystemCanBindTiles() {
        val activities = elements("AndroidManifest.xml", "activity")
        val dispatcher = activities.single { it.getAttribute("android:name") == ".CampusShortcutActivity" }
        assertEquals("\${applicationId}.shortcuts", dispatcher.getAttribute("android:taskAffinity"))
        assertEquals("true", dispatcher.getAttribute("android:excludeFromRecents"))
        val tiles = elements("AndroidManifest.xml", "service").filter {
            it.getAttribute("android:name").endsWith("IdentityTileService")
        }
        assertEquals(2, tiles.size)
        for (tile in tiles) {
            assertEquals("android.permission.BIND_QUICK_SETTINGS_TILE", tile.getAttribute("android:permission"))
            val action = tile.getElementsByTagName("action").item(0) as Element
            assertEquals("android.service.quicksettings.action.QS_TILE", action.getAttribute("android:name"))
        }
    }

    private fun elements(path: String, tag: String): List<Element> {
        val document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File("src/main/$path"))
        val nodes = document.getElementsByTagName(tag)
        return List(nodes.length) { nodes.item(it) as Element }
    }
}
