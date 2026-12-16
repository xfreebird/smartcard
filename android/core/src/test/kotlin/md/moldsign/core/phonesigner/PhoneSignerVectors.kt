package md.moldsign.core.phonesigner

import md.moldsign.core.MiniJson
import md.moldsign.core.SpecFiles
import md.moldsign.core.decodeHex
import md.moldsign.core.hex
import md.moldsign.core.obj

internal object PhoneSignerVectors {
    val root: Any? by lazy { MiniJson.parse(SpecFiles.read("spec/vectors/phone-signer.json")) }

    fun key(name: String): PhoneSignerECKey = root.obj("keys").obj(name).let {
        PhoneSignerECKey.restore(it.hex("private"), it.hex("public"))
    }
}

internal fun ByteArray.lowerHex(): String = joinToString("") { "%02x".format(it.toInt() and 0xFF) }

internal fun String.unhex(): ByteArray = decodeHex()
