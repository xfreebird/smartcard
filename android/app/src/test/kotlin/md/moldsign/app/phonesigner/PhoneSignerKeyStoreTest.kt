package md.moldsign.app.phonesigner

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import md.moldsign.core.phonesigner.PhoneSignerPeer
import md.moldsign.core.phonesigner.TestComputer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/**
 * The phone's long-term key and its list of computers on disk. The Android Keystore itself is a device check
 * (Robolectric has none): here the files are sealed with a key held by the test.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class PhoneSignerKeyStoreTest {
    private val directory = File(ApplicationProvider.getApplicationContext<Application>().noBackupFilesDir, "phone-signer-store")
        .apply { deleteRecursively() }
    private val seal = TestSeal()
    private val store = PhoneSignerKeyStore(directory, seal)
    private val office = TestComputer("Birou – Ștefan").peer(pairedAt = 1_700_000_000_000)
    private val home = TestComputer("Acasă").peer(pairedAt = 1_700_000_100_000)

    @Test fun theIdentityIsCreatedOnceAndReadBack() {
        assertTrue(store.peers.isEmpty())
        val first = requireNotNull(store.identity())
        assertArrayEquals(first.publicKey, requireNotNull(store.identity()).publicKey)
        // Another instance over the same files, as after the app was closed.
        val again = requireNotNull(PhoneSignerKeyStore(directory, seal).identity())
        assertArrayEquals(first.publicKey, again.publicKey)
        assertArrayEquals(first.rawRepresentation, again.rawRepresentation)
        // The private key is not on disk in the clear.
        val stored = File(directory, "identity").readBytes()
        assertFalse(stored.asList().windowed(32).any { it == first.rawRepresentation.asList() })
        assertFalse(File(directory, "identity.new").exists())
    }

    @Test fun computersAreKeptInOrderWithTheirNamesAndDates() {
        assertTrue(store.save(listOf(office, home)))
        val read = PhoneSignerKeyStore(directory, seal).peers
        assertEquals(listOf("Birou – Ștefan", "Acasă"), read.map { it.name })
        assertArrayEquals(office.key, read[0].key)
        assertEquals(1_700_000_100_000, read[1].pairedAt)
        assertTrue(store.save(listOf(home)))
        assertEquals(listOf("Acasă"), store.peers.map { it.name })
        // Names are not readable in the file either.
        assertFalse(String(File(directory, "computers").readBytes(), Charsets.ISO_8859_1).contains("Acas"))
    }

    @Test fun aListThatDoesNotOpenTrustsNobody() {
        store.identity()
        store.save(listOf(office))
        val computers = File(directory, "computers")
        // The identity file in place of the list: sealed here, but for another purpose.
        computers.writeBytes(File(directory, "identity").readBytes())
        assertTrue(store.peers.isEmpty())
        computers.writeBytes(byteArrayOf(1, 2, 3))
        assertTrue(store.peers.isEmpty())
        // Sealed here, but not a list.
        computers.writeBytes(seal.seal("{}".toByteArray(), "computers"))
        assertTrue(store.peers.isEmpty())
        computers.writeBytes(seal.seal("""[{"key":"%%%","name":"x","pairedAt":1}]""".toByteArray(), "computers"))
        assertTrue(store.peers.isEmpty())
        computers.writeBytes(seal.seal("""[{"name":"x"}]""".toByteArray(), "computers"))
        assertTrue(store.peers.isEmpty())
        // A key that is not a compressed point, next to a good entry: the whole list is refused.
        val good = java.util.Base64.getEncoder().encodeToString(office.key)
        val short = java.util.Base64.getEncoder().encodeToString(ByteArray(32) { 2 })
        computers.writeBytes(seal.seal("""[{"key":"$good","name":"a","pairedAt":1},{"key":"$short","name":"b","pairedAt":1}]""".toByteArray(), "computers"))
        assertTrue(store.peers.isEmpty())
        computers.writeBytes(seal.seal("""[{"key":"$good","name":"a","pairedAt":1}]""".toByteArray(), "computers"))
        assertEquals(listOf("a"), store.peers.map { it.name })
    }

    @Test fun aKeyThatComputersDependOnIsNeverReplaced() {
        val first = requireNotNull(store.identity())
        store.save(listOf(office))
        val identity = File(directory, "identity")
        val good = identity.readBytes()
        // Damaged: pairing is unavailable, but the pairings are not silently undone.
        identity.writeBytes(good.copyOf().also { it[it.size - 1] = (it[it.size - 1] + 1).toByte() })
        assertNull(store.identity())
        assertEquals(1, store.peers.size)
        // Sealed here but not a key pair: a scalar with a point that is not its own.
        val other = requireNotNull(PhoneSignerKeyStore(File(directory, "other"), seal).identity())
        identity.writeBytes(seal.seal(first.rawRepresentation + other.publicKey, "identity"))
        assertNull(store.identity())
        identity.writeBytes(seal.seal(ByteArray(10), "identity"))
        assertNull(store.identity())
        identity.writeBytes(good)
        assertArrayEquals(first.publicKey, requireNotNull(store.identity()).publicKey)

        // With no computer depending on it, an unreadable key is replaced by a fresh one.
        store.save(emptyList())
        identity.writeBytes(byteArrayOf(9, 9, 9))
        val fresh = requireNotNull(store.identity())
        assertFalse(fresh.publicKey.contentEquals(first.publicKey))
        assertArrayEquals(fresh.publicKey, requireNotNull(store.identity()).publicKey)
    }

    @Test fun aKeystoreThatCannotBeUsedNowChangesNothing() {
        val first = requireNotNull(store.identity())
        store.save(listOf(office))
        seal.failing = true
        assertNull(store.identity())
        assertTrue(store.peers.isEmpty())
        assertFalse(store.save(listOf(office, home)))
        seal.failing = false
        assertArrayEquals(first.publicKey, requireNotNull(store.identity()).publicKey)
        assertEquals(listOf("Birou – Ștefan"), store.peers.map { it.name })

        // A new phone whose Keystore refuses: no identity, and nothing half written.
        val refused = PhoneSignerKeyStore(File(directory, "refused"), TestSeal().also { it.failing = true })
        assertNull(refused.identity())
        assertFalse(File(directory, "refused/identity").exists())
    }

    @Test fun forgettingEverythingStartsFromAFreshKey() {
        val first = requireNotNull(store.identity())
        store.save(listOf(office))
        store.reset()
        assertEquals(1, seal.discards)
        assertFalse(File(directory, "identity").exists())
        assertTrue(store.peers.isEmpty())
        val next = requireNotNull(store.identity())
        assertFalse(next.publicKey.contentEquals(first.publicKey))
        // Files left over from a key the Keystore no longer has are unreadable, like a damaged file.
        store.save(listOf(home))
        seal.key = null
        assertTrue(store.peers.isEmpty())
        assertNotNull(store.identity())
    }

    @Test fun theDeviceNameIsTheOwnersOrTheModel() {
        assertEquals("Telefonul Anei", PhoneSignerDeviceName.of(" Telefonul Anei ", "Google", "Pixel 8"))
        assertEquals("Google Pixel 8", PhoneSignerDeviceName.of(null, "google", "Pixel 8"))
        assertEquals("Acme A1234", PhoneSignerDeviceName.of("  ", "Acme", "A1234"))
        assertEquals("samsung SM-A515F", PhoneSignerDeviceName.of(null, "", "samsung SM-A515F"))
        assertEquals("Samsung Galaxy", PhoneSignerDeviceName.of(null, "samsung", "Samsung Galaxy"))
        assertEquals("Fairphone", PhoneSignerDeviceName.of(null, "Fairphone", null))
        assertEquals("Android", PhoneSignerDeviceName.of(null, null, " "))
        assertTrue(PhoneSignerDeviceName.of(ApplicationProvider.getApplicationContext<Application>()).isNotBlank())
        assertTrue(PhoneSignerPeer(office.key, "x").pairedAt > 0)
    }
}
