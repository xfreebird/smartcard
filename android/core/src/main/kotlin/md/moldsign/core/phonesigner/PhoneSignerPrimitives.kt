package md.moldsign.core.phonesigner

import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.interfaces.ECPrivateKey
import java.security.interfaces.ECPublicKey
import java.security.spec.ECFieldFp
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPrivateKeySpec
import java.security.spec.ECPublicKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

// The five primitives of the phone-signer link (spec/phone-signer.md §3) on the platform's own providers:
// P-256 ECDH, HKDF-SHA256, HMAC-SHA256, AES-256-GCM and SHA-256. Nothing here is written by hand except
// reading a compressed point, which involves public values only.

enum class PhoneSignerHandshakeFailure {
    /** The record is not a handshake message of the expected kind and size. */
    Malformed,

    /** The computer that opened the session is not one this phone is paired with. */
    UnknownPeer,

    /** A key, the pairing secret or the transcript did not match. */
    AuthenticationFailed,
}

class PhoneSignerHandshakeException(val failure: PhoneSignerHandshakeFailure) : Exception(failure.name)

internal fun malformedHandshake() = PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed)
internal fun failedAuthentication() = PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.AuthenticationFailed)

internal object PhoneSignerPrimitives {
    private val curve: ECParameterSpec by lazy {
        AlgorithmParameters.getInstance("EC").run {
            init(ECGenParameterSpec("secp256r1"))
            getParameterSpec(ECParameterSpec::class.java)
        }
    }
    private val prime: BigInteger by lazy { (curve.curve.field as ECFieldFp).p }
    private val random = SecureRandom()

    val parameters: ECParameterSpec get() = curve

    /** The point a 33-byte compressed form names, or null when it is not on the curve. */
    fun decompress(point: ByteArray): ECPoint? {
        if (point.size != 33 || (point[0] != 2.toByte() && point[0] != 3.toByte())) return null
        val x = BigInteger(1, point.copyOfRange(1, 33))
        if (x >= prime) return null
        // y² = x³ + ax + b; the prime is 3 mod 4, so a square root is one modular power.
        val square = x.pow(3).add(curve.curve.a.multiply(x)).add(curve.curve.b).mod(prime)
        var y = square.modPow(prime.add(BigInteger.ONE).shiftRight(2), prime)
        if (y.multiply(y).mod(prime) != square) return null
        if (y.testBit(0) != (point[0] == 3.toByte())) y = prime.subtract(y)
        return ECPoint(x, y)
    }

    fun compress(point: ECPoint): ByteArray =
        byteArrayOf(if (point.affineY.testBit(0)) 3 else 2) + fixed(point.affineX)

    fun isPoint(point: ByteArray): Boolean = decompress(point) != null

    /** [value] as exactly 32 big-endian bytes. */
    fun fixed(value: BigInteger): ByteArray {
        val bytes = value.toByteArray()
        return when {
            bytes.size == 32 -> bytes
            bytes.size > 32 -> bytes.copyOfRange(bytes.size - 32, bytes.size)
            else -> ByteArray(32 - bytes.size) + bytes
        }
    }

    fun sha256(vararg parts: ByteArray): ByteArray =
        MessageDigest.getInstance("SHA-256").run { parts.forEach(::update); digest() }

    fun hmac(key: ByteArray, data: ByteArray): ByteArray =
        Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(key, "HmacSHA256")); doFinal(data) }

    /** RFC 5869 with SHA-256. */
    fun hkdf(material: ByteArray, salt: ByteArray, info: ByteArray, count: Int): ByteArray {
        val key = hmac(salt, material)
        var block = ByteArray(0)
        var output = ByteArray(0)
        var counter = 1
        while (output.size < count) {
            block = hmac(key, block + info + byteArrayOf(counter.toByte()))
            output += block
            counter++
        }
        return output.copyOf(count)
    }

    /** Ciphertext followed by the 16-byte tag. */
    fun seal(plaintext: ByteArray, key: ByteArray, nonce: ByteArray, authenticating: ByteArray): ByteArray {
        if (key.size != 32 || nonce.size != 12) throw malformedHandshake()
        return try {
            Cipher.getInstance("AES/GCM/NoPadding").run {
                init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
                updateAAD(authenticating)
                doFinal(plaintext)
            }
        } catch (_: Exception) {
            throw failedAuthentication()
        }
    }

    fun open(sealed: ByteArray, key: ByteArray, nonce: ByteArray, authenticating: ByteArray): ByteArray {
        if (key.size != 32 || nonce.size != 12 || sealed.size < 16) throw failedAuthentication()
        return try {
            Cipher.getInstance("AES/GCM/NoPadding").run {
                init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
                updateAAD(authenticating)
                doFinal(sealed)
            }
        } catch (_: Exception) {
            throw failedAuthentication()
        }
    }

    fun random(count: Int): ByteArray = ByteArray(count).also(random::nextBytes)
}

/** A P-256 private key used for key agreement only. */
class PhoneSignerECKey private constructor(
    private val key: PrivateKey,
    /** The 32-byte scalar. */
    val rawRepresentation: ByteArray,
    /** Compressed point, 33 bytes. */
    val publicPoint: ByteArray,
) {
    /** Raw ECDH x coordinate (32 bytes), the form every platform library returns. */
    fun agree(point: ByteArray): ByteArray {
        val other = PhoneSignerPrimitives.decompress(point) ?: throw malformedHandshake()
        return try {
            val public = KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(other, PhoneSignerPrimitives.parameters))
            KeyAgreement.getInstance("ECDH").run {
                init(key)
                doPhase(public, true)
                generateSecret()
            }.also { if (it.size != 32) throw failedAuthentication() }
        } catch (failure: PhoneSignerHandshakeException) {
            throw failure
        } catch (_: Exception) {
            throw failedAuthentication()
        }
    }

    companion object {
        fun generate(): PhoneSignerECKey {
            val pair = KeyPairGenerator.getInstance("EC").run {
                initialize(ECGenParameterSpec("secp256r1"))
                generateKeyPair()
            }
            return PhoneSignerECKey(pair.private, PhoneSignerPrimitives.fixed((pair.private as ECPrivateKey).s),
                PhoneSignerPrimitives.compress((pair.public as ECPublicKey).w))
        }

        /**
         * A stored key: the scalar and its public point, as [generate] produced them. The pair is checked with a
         * key agreement against a fresh key, so a damaged store is refused instead of answering with a point
         * that is not this key's.
         */
        fun restore(rawRepresentation: ByteArray, publicPoint: ByteArray): PhoneSignerECKey {
            if (rawRepresentation.size != 32 || !PhoneSignerPrimitives.isPoint(publicPoint)) throw malformedHandshake()
            val scalar = BigInteger(1, rawRepresentation)
            if (scalar.signum() == 0 || scalar >= PhoneSignerPrimitives.parameters.order) throw malformedHandshake()
            val key = try {
                KeyFactory.getInstance("EC").generatePrivate(ECPrivateKeySpec(scalar, PhoneSignerPrimitives.parameters))
            } catch (_: Exception) {
                throw malformedHandshake()
            }
            val restored = PhoneSignerECKey(key, rawRepresentation.copyOf(), publicPoint.copyOf())
            val probe = generate()
            if (!MessageDigest.isEqual(restored.agree(probe.publicPoint), probe.agree(publicPoint))) throw malformedHandshake()
            return restored
        }
    }
}
