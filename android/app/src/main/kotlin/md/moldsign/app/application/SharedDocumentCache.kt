package md.moldsign.app.application

import java.io.File
import java.util.UUID

/** Session-only imported documents; shared by the composition and SAF adapter. */
const val SHARED_DOCUMENT_CACHE = "shared"

/**
 * Copies of files shared to "Semnează" live for one process. Each process copies into a folder of its own, so
 * removing the earlier sessions' copies at start can never take a file that is being shared to this one: a share
 * that starts the app copies its files while that removal is still running on another thread.
 */
object SharedDocumentSession {
    private val id = UUID.randomUUID().toString()

    fun directory(cacheDir: File): File = File(cacheDir, "$SHARED_DOCUMENT_CACHE/$id")

    fun removeEarlierSessions(cacheDir: File) {
        File(cacheDir, SHARED_DOCUMENT_CACHE).listFiles().orEmpty().filter { it.name != id }.forEach { it.deleteRecursively() }
    }
}
