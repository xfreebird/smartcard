package md.moldsign.app.pin

import md.moldsign.app.phonesigner.TestSeal
import md.moldsign.core.ChainCerts
import md.moldsign.core.TestCeiCard
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/**
 * The card access number kept with a saved Romanian identity card: sealed, for that certificate only, and gone
 * when the card refuses it. The number is the synthetic card's; the seal is a key in memory, not the Keystore.
 */
class CardAccessNumbersTest {
    private val directory: File = Files.createTempDirectory("access-numbers").toFile()
    private val seal = TestSeal()
    private val numbers = CardAccessNumbers(directory, seal)
    private val card = TestCeiCard.certificate
    private val moldovan = ChainCerts.chain.first()

    @After fun clean() { directory.deleteRecursively() }

    @Test fun aNumberIsKeptForItsCardAndReadAgainAfterARestart() {
        assertNull(numbers.number(card))
        assertTrue(numbers.save(TestCeiCard.ACCESS_NUMBER, card))
        assertEquals(TestCeiCard.ACCESS_NUMBER, numbers.number(card))
        assertEquals("the same device reads it after a restart", TestCeiCard.ACCESS_NUMBER, CardAccessNumbers(directory, seal).number(card))
        // Sealed: the digits are not in the file, and the file does not carry the certificate's usual identifier.
        val file = directory.listFiles().orEmpty().single()
        assertFalse(String(file.readBytes(), Charsets.ISO_8859_1).contains(TestCeiCard.ACCESS_NUMBER))
        numbers.forget(card)
        assertNull(numbers.number(card))
        assertTrue(directory.listFiles().orEmpty().isEmpty())
    }

    @Test fun onlyAPlausibleNumberOfARomanianCardIsKept() {
        for (number in listOf("", "12345", "1234567", "12345a", "１２３４５６")) assertFalse(number, numbers.save(number, card))
        assertFalse("a Moldovan card has no access number", numbers.save(TestCeiCard.ACCESS_NUMBER, moldovan))
        assertFalse(numbers.save(TestCeiCard.ACCESS_NUMBER, null))
        assertNull(numbers.number(null))
        assertTrue(directory.listFiles().orEmpty().isEmpty())
    }

    @Test fun whatCannotBeOpenedIsTheSameAsNothingKept() {
        assertTrue(numbers.save(TestCeiCard.ACCESS_NUMBER, card))
        val file = directory.listFiles().orEmpty().single()
        // A record moved to another card's name does not open: the seal is bound to the certificate.
        val other = card.copyOf().also { it[it.lastIndex] = (it.last() + 1).toByte() }
        val moved = File(directory, md.moldsign.core.Sha.sha256(other).let { digest -> digest.joinToString("") { "%02x".format(it) } })
        file.copyTo(moved)
        assertNull(numbers.number(other))
        assertFalse("and it is removed", moved.exists())
        // Another device's key, or a key that was lost.
        assertNull(CardAccessNumbers(directory, TestSeal()).number(card))
        assertNull("nothing stays behind to be tried again", numbers.number(card))
    }

    @Test fun aKeystoreThatFailsKeepsNothingAndBreaksNothing() {
        seal.failing = true
        assertFalse(numbers.save(TestCeiCard.ACCESS_NUMBER, card))
        assertNull(numbers.number(card))
        seal.failing = false
        assertTrue(numbers.save(TestCeiCard.ACCESS_NUMBER, card))
        seal.failing = true
        assertNull(numbers.number(card))
    }
}
