package md.moldsign.app.ui

import android.content.ClipboardManager
import android.content.ContentValues
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.provider.MediaStore
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import md.moldsign.app.MainActivity
import md.moldsign.app.R
import md.moldsign.app.testing.FakeMediaStore
import md.moldsign.app.ui.screens.IdentityPreview
import md.moldsign.app.ui.theme.MoldSignTheme
import md.moldsign.core.IdentityDocument
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowToast
import java.io.ByteArrayOutputStream

/** Exercise the post-unlock UI independently of device biometrics, using a generated solid-colour JPEG. */
// The v2 rule dispatches the completion of an IO export back to the UI test thread.
class IdentityPreviewUiTest : AppUiTest(createEmptyComposeRule()) {
    private val address = "Strada Exemplu 123, Chișinău, Republica Moldova"
    private val preview = mutableStateOf(document(byteArrayOf()))
    private val saved = mutableStateOf(false)

    private fun document(portrait: ByteArray) = IdentityDocument(
        documentNumber = "T00000001", surname = "TEST", givenNames = "ANA", nationality = "MDA",
        issuingState = "MDA", sex = "F", birthDate = "050315", expiryDate = "350315", portrait = portrait,
        fullName = "TEST ANA-MARIA", fullBirthDate = "19050315", address = address, birthPlace = "Chișinău",
    )

    private fun jpeg(): ByteArray {
        val bitmap = Bitmap.createBitmap(36, 48, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(android.graphics.Color.BLUE)
        val bytes = ByteArrayOutputStream()
        check(bitmap.compress(Bitmap.CompressFormat.JPEG, 95, bytes))
        bitmap.recycle()
        return bytes.toByteArray()
    }

    private fun show(isSaved: Boolean): ActivityScenario<MainActivity> {
        FakeMediaStore.install()
        saved.value = isSaved
        preview.value = document(jpeg())
        return launch("cards", "sign").also { scenario ->
            scenario.onActivity { activity ->
                activity.setContent {
                    MoldSignTheme(darkTheme = false) {
                        Column(Modifier.verticalScroll(rememberScrollState())) {
                            IdentityPreview(preview.value, saved = saved.value)
                        }
                    }
                }
            }
            until("the decoded portrait") { showsDescription(string(R.string.eidui_photo_filename)) }
        }
    }

    @Test @Config(qualifiers = "ro-rRO-w800dp-h600dp")
    fun onlySavedDetailsCanBeCopiedAndFullBirthYearAndLongValuesSurvive() {
        show(isSaved = false).use {
            val copyAddress = string(R.string.eidui_copy_value, string(R.string.eidui_address))
            assertTrue(shows("TEST ANA-MARIA"))
            assertTrue(shows("15 03 1905"))
            assertTrue(shows("15 03 2035"))
            assertTrue(shows(address))
            assertFalse(showsDescription(copyAddress))
            assertFalse(shows(string(R.string.eidui_export)))
            compose.runOnIdle { saved.value = true }
            awaitText(copyAddress)
            clickDescription(copyAddress)
            val clipboard = requireNotNull(app.getSystemService(ClipboardManager::class.java))
            val clip = requireNotNull(clipboard.primaryClip)
            assertEquals(1, clip.itemCount)
            assertEquals(address, clip.getItemAt(0).text.toString())
            assertTrue(clip.description.extras?.getBoolean("android.content.extra.IS_SENSITIVE") == true)
            clickDescription(string(R.string.eidui_copy_value, string(R.string.eidui_birth)))
            assertEquals("15 03 1905", clipboard.primaryClip?.getItemAt(0)?.text.toString())

            // A failed decode on the next card must not leave the previous portrait available to export.
            compose.runOnIdle {
                preview.value = IdentityDocument("T00000002", "TEST", "ION", "MDA", "MDA", "M",
                    "851023", "361023", byteArrayOf(1))
            }
            awaitText(string(R.string.eidui_photo_unavailable))
            assertTrue(shows("TEST ION"))
            assertFalse(shows(address))
            assertFalse(showsDescription(string(R.string.eidui_photo_filename)))
            assertFalse(shows(string(R.string.eidui_export)))
        }
    }

    @Test fun savingToPhotosPublishesOneCompletePngInTheAppAlbum() {
        show(isSaved = true).use {
            clickText(string(R.string.eidui_export))
            awaitText(string(R.string.eidui_export_files))
            clickMenuItem(string(R.string.eidui_export_photos))
            awaitExport()
            val item = FakeMediaStore.items.values.single()
            assertFalse(item.pending)
            assertEquals("Pictures/eSemnBun", item.relativePath)
            assertEquals("image/png", item.mime)
            assertEquals(string(R.string.eidui_photo_filename) + ".png", item.name)
            assertPng(item.file.readBytes())
        }
    }

    @Test fun cancellingFilesDoesNotExportAndRetryWritesOnlyToTheChosenDestination() {
        show(isSaved = true).use { scenario ->
            clickText(string(R.string.eidui_export))
            clickMenuItem(string(R.string.eidui_export_files))
            answerPicker(scenario, cancel = true)
            assertTrue(FakeMediaStore.items.isEmpty())
            assertTrue(showsDescription(string(R.string.eidui_photo_filename)))
            clickText(string(R.string.eidui_export))
            clickMenuItem(string(R.string.eidui_export_files))
            val destination = requireNotNull(app.contentResolver.insert(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                ContentValues().apply { put(MediaStore.MediaColumns.DISPLAY_NAME, "custom-name.png") },
            ))
            answerPicker(scenario, destination)
            awaitExport()
            val file = FakeMediaStore.items.values.single().file
            assertEquals(listOf("custom-name.png"), FakeMediaStore.names())
            assertPng(file.readBytes())
        }
    }

    private fun awaitExport() {
        val success = string(R.string.eidui_exported)
        val failure = string(R.string.eidui_export_error)
        until("photo export finished") { ShadowToast.getTextOfLatestToast() in listOf(success, failure) }
        assertEquals(success, ShadowToast.getTextOfLatestToast())
    }

    private fun assertPng(bytes: ByteArray) {
        assertTrue(bytes.take(4) == listOf(0x89.toByte(), 'P'.code.toByte(), 'N'.code.toByte(), 'G'.code.toByte()))
        val image = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size))
        assertEquals(36, image.width)
        assertEquals(48, image.height)
        image.recycle()
    }
}
