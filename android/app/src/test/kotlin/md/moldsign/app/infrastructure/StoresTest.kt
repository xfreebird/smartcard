package md.moldsign.app.infrastructure

import android.app.Application
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import md.moldsign.app.application.BookmarkIcon
import md.moldsign.app.application.BrowserBookmark
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.testing.awaitMain
import md.moldsign.app.testing.resetStaticAndroidState
import md.moldsign.core.ActivityEntry
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/** Private preferences and file stores: bookmarks, activity history, signed outputs and protected files. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class StoresTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    @Before fun setUp() { resetStaticAndroidState(); FakeMediaStore.install() }
    @After fun tearDown() = scope.cancel()

    @Test fun bookmarksStartWithBuiltinsAndStayEditable() {
        val builtin = BrowserBookmark("builtin:https://msign.gov.md/", "MSign", "https://msign.gov.md/", BookmarkIcon.Document, builtinImage = 1)
        val store = BrowserBookmarksStore(app, listOf(builtin))
        assertEquals(listOf(builtin), store.load())
        assertFalse(store.addOrUpdate(null, "  ", "https://example.md", BookmarkIcon.Star, false))
        assertFalse(store.addOrUpdate(null, "Bad", "javascript:alert(1)", BookmarkIcon.Star, false))
        assertTrue(store.addOrUpdate(null, " Example ", "example.md", BookmarkIcon.Star, false))
        assertFalse(store.addOrUpdate(null, "Another name", "https://example.md/", BookmarkIcon.Person, false))
        assertFalse(store.addOrUpdate(builtin, "Replaced", "https://EXAMPLE.md", BookmarkIcon.Globe, false))
        val added = store.load().last()
        assertEquals("Example", added.title)
        assertEquals("https://example.md", added.url)
        assertTrue(store.addOrUpdate(builtin, "MSign portal", "https://msign.gov.md/", BookmarkIcon.Document, keepWebsiteImage = true))
        assertEquals(1, store.load().first().builtinImage)
        store.remove(added)
        assertEquals(listOf("MSign portal"), store.load().map { it.title })
        store.remove(store.load().single())
        assertTrue("an emptied list stays empty", BrowserBookmarksStore(app, listOf(builtin)).load().isEmpty())
        app.getSharedPreferences("browser-bookmarks", 0).edit().putString("items", "not json").commit()
        assertEquals(listOf(builtin), BrowserBookmarksStore(app, listOf(builtin)).load())
    }

    @Test fun mpassUpgradePreservesCustomEntriesEmptyListsAndSubsequentRemoval() {
        val old = BrowserBookmark("builtin:https://msign.gov.md/", "MSign", "https://msign.gov.md/", builtinImage = 1)
        val mpass = BrowserBookmark("builtin:https://mpass.gov.md/", "MPass", "https://mpass.gov.md/", builtinImage = 2)
        val previous = BrowserBookmarksStore(app, listOf(old))
        val upgraded = BrowserBookmarksStore(app, listOf(old, mpass))
        assertTrue(previous.addOrUpdate(null, "Mine", "example.org", BookmarkIcon.Star, false))
        assertEquals(listOf("MSign", "Mine", "MPass"), upgraded.load().map { it.title })
        assertEquals(2, upgraded.load().last().builtinImage)
        upgraded.remove(mpass)
        assertEquals(listOf("MSign", "Mine"), upgraded.load().map { it.title })
        app.getSharedPreferences("browser-bookmarks", 0).edit().clear().commit()
        assertTrue(previous.addOrUpdate(null, "My login", "https://MPass.gov.md", BookmarkIcon.Person, false))
        assertEquals(listOf("MSign", "My login"), upgraded.load().map { it.title })
        app.getSharedPreferences("browser-bookmarks", 0).edit().clear().commit()
        previous.remove(old)
        assertTrue(upgraded.load().isEmpty())
    }

    @Test fun activityHistoryPersistsAndPrunesUnreachableDocuments() {
        val log = ActivityLog(app, scope)
        val present = File(app.filesDir, "present-semnat.pdf").apply { writeText("%PDF") }
        log.document("present-semnat.pdf", Uri.fromFile(present), ok = true, subtitle = "Signed", signedOutput = true)
        log.document("gone-semnat.pdf", Uri.fromFile(File(app.filesDir, "gone.pdf")), ok = true, subtitle = "Signed", signedOutput = true)
        log.document("foreign.pdf", Uri.parse("content://elsewhere/doc"), ok = true, subtitle = "Verified")
        log.browser("msign.gov.md", ok = false, subtitle = "Failed")
        log.document("protected.txt.symmetric.p7m", ProtectedFileStore(app).save("protected.txt.symmetric.p7m", "x".toByteArray()), ok = true,
            subtitle = "Encrypted", protectionOperation = "encrypt")
        assertEquals(5, log.entries.value.size)
        log.prune()
        awaitMain { log.entries.value.size == 3 }
        assertEquals(setOf("present-semnat.pdf", "protected.txt.symmetric.p7m", "msign.gov.md"), log.entries.value.map { it.title }.toSet())
        // The document library is not pruned with the history.
        assertEquals(3, log.signedDocuments.value.size)

        // The pruned list is written from the background prune; a new log reads it back.
        awaitMain { ActivityLog(app, scope).entries.value == log.entries.value }
        val reloaded = ActivityLog(app, scope)
        reloaded.removeSignedDocuments(setOf(reloaded.signedDocuments.value.first().id))
        assertEquals(2, reloaded.signedDocuments.value.size)
        reloaded.clear()
        assertTrue(ActivityLog(app, scope).entries.value.isEmpty())
        assertEquals(ActivityEntry.Kind.Document, reloaded.signedDocuments.value.first().kind)
    }

    @Test fun signedOutputsGoToDownloadsAndProtectedFilesStayPrivate() {
        val uri = SignedFileStore(app).save("contract-semnat.pdf", "application/pdf", "%PDF signed".toByteArray())
        assertEquals("media", uri.authority)
        assertEquals(listOf("contract-semnat.pdf"), FakeMediaStore.names())
        assertArrayEquals("%PDF signed".toByteArray(), app.contentResolver.openInputStream(uri)!!.use { it.readBytes() })
        assertTrue(SignedFileStore.inDownloads)

        val store = ProtectedFileStore(app)
        val first = store.save("../report.p7m", "a".toByteArray())
        val second = store.save("..", "b".toByteArray())
        assertEquals("${app.packageName}.protected-files", first.authority)
        assertTrue(first.path!!.endsWith("/.._report.p7m"))
        assertTrue(second.path!!.endsWith("/document"))
        assertArrayEquals("b".toByteArray(), app.contentResolver.openInputStream(second)!!.use { it.readBytes() })
    }

    @Test fun savedIdentitiesKeepOnlyVerifiedPublicMetadata() {
        val store = md.moldsign.app.pin.SavedCardIdentities(app)
        val identity = md.moldsign.core.CertificateSummary.parse(md.moldsign.core.ChainCerts.chain.first())
        store.save(identity)
        store.save(identity.copy(der = null))
        store.save(identity.copy(sha1Hex = "0000"))
        assertEquals(listOf(identity.sha1Hex), store.read().map { it.sha1Hex })
        app.getSharedPreferences("saved_card_identities", 0).edit().putString("forged", "AAAA").putString(identity.sha1Hex.lowercase() + "x", "%%").commit()
        assertEquals(listOf(identity.sha1Hex), store.read().map { it.sha1Hex })
        store.delete(identity.sha1Hex)
        assertTrue(store.read().isEmpty())
    }

    @Test fun stampBrokerAsksOnlyWhenEnabled() {
        val broker = md.moldsign.app.application.StampBroker(app)
        val identity = md.moldsign.core.CertificateSummary.parse(md.moldsign.core.ChainCerts.chain.first())
        val document = md.moldsign.core.Document("cerere.pdf", "%PDF-1.7\n".toByteArray())
        broker.enabled = false
        assertEquals(md.moldsign.core.PdfStampDecision.Proceed(null), broker.obtain(document, identity, "https://msign.gov.md"))
        broker.enabled = true
        val answer = Thread {
            val end = System.currentTimeMillis() + 30_000
            while (broker.pending.value == null && System.currentTimeMillis() < end) Thread.sleep(5)
            val pending = requireNotNull(broker.pending.value)
            assertEquals("cerere.pdf", pending.item.doc.name)
            assertEquals("https://msign.gov.md", pending.requester)
            pending.answer(md.moldsign.core.PdfStampDecision.Cancel)
        }.apply { start() }
        assertEquals(md.moldsign.core.PdfStampDecision.Cancel, broker.obtain(document, identity, "https://msign.gov.md"))
        answer.join(30_000)
        assertEquals(null, broker.pending.value)
        broker.cancelPending()
    }
}
