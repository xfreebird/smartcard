package md.moldsign.app.infrastructure.demo

import android.net.Uri
import md.moldsign.app.application.PickedDocument
import md.moldsign.app.application.PreviewDataProvider
import md.moldsign.core.Document

/** Never opens a caller-supplied URI, even if a real document reaches the demo session. */
class DemoDataProvider : PreviewDataProvider {
    override fun inputs() = listOf("contract.pdf", "note.txt").map(::sample)
    override fun verificationInput() = sample("contract.pdf")
    override fun document(item: PickedDocument) = Document(item.name, sampleBytes(item.name))
    private fun sampleBytes(name: String) = if (name.endsWith(".txt")) "Sample note".toByteArray() else DemoFixtures.samplePdf
    override fun completedNames() = listOf("Application", "Invoice", "Agreement")
    override fun outputName(inputName: String): String {
        val name = inputName.removePrefix("DEMO-").substringBeforeLast('.')
        return "DEMO-$name-NOT-SIGNED.pdf"
    }
    override fun outputBytes() = DemoOutputRenderer.render()
    override fun protectionPreview(scenario: String): md.moldsign.app.application.ProtectionPreview? {
        if (!scenario.startsWith("protect-")) return null
        val decrypt = scenario.contains("decrypt")
        val certificate = scenario.contains("certificate")
        val suffix = if (certificate) ".asymmetric.p7m" else ".symmetric.p7m"
        return md.moldsign.app.application.ProtectionPreview(
            sourceName = if (decrypt) "contract.pdf$suffix" else "contract.pdf",
            completionSourceName = if (decrypt) "contract.txt.symmetric.p7m" else "contract.txt",
            decrypt = decrypt,
            completed = scenario.endsWith("complete"),
            certificate = certificate,
        )
    }
    override fun protectedOutputBytes(decrypt: Boolean): ByteArray {
        val password = "Example-only-2026".toCharArray()
        try {
            val encrypted = md.moldsign.core.protection.PasswordFileProtection.encrypt("Example document".toByteArray(), password)
            if (!decrypt) return encrypted
            return try { md.moldsign.core.protection.PasswordFileProtection.decrypt(encrypted, password) }
            finally { encrypted.fill(0) }
        } finally { password.fill('\u0000') }
    }
    override fun verificationPreview(name: String) = PickedDocument(
        Uri.parse("demo://capture/$name"), name, 39_142,
        if (name.endsWith(".xml")) "application/xml" else "application/pdf",
    )
    private fun sample(name: String) = PickedDocument(
        Uri.parse("demo://sample/$name"), name, sampleBytes(name).size.toLong(),
        if (name.endsWith(".txt")) "text/plain" else "application/pdf",
    )
}
