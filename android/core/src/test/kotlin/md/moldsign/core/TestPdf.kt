package md.moldsign.core

import java.nio.charset.StandardCharsets.ISO_8859_1
import java.nio.charset.StandardCharsets.UTF_8

/** Small PDFs written from object bodies, with a correct classic cross-reference table. */
internal object TestPdf {
    fun build(objects: List<Pair<Int, String>>, root: Int, trailerExtra: String = ""): ByteArray {
        val out = StringBuilder("%PDF-1.7\n%\u00E2\u00E3\u00CF\u00D3\n")
        val offsets = HashMap<Int, Int>()
        for ((number, body) in objects) {
            offsets[number] = out.length
            out.append("$number 0 obj\n$body\nendobj\n")
        }
        val size = (objects.maxOfOrNull { it.first } ?: 0) + 1
        val start = out.length
        out.append("xref\n0 $size\n0000000000 65535 f \n")
        for (number in 1 until size) {
            val offset = offsets[number]
            out.append(if (offset != null) "%010d 00000 n \n".format(offset) else "0000000000 65535 f \n")
        }
        out.append("trailer\n<< /Size $size /Root $root 0 R $trailerExtra >>\nstartxref\n$start\n%%EOF\n")
        return out.toString().toByteArray(ISO_8859_1)
    }

    /** The update a signing call appended, as Latin-1 text. */
    fun update(signed: ByteArray, original: ByteArray): String = String(signed, original.size, signed.size - original.size, ISO_8859_1)

    /** Every ASCIIHex stream in [text], decoded. */
    fun hexStreams(text: String): List<String> {
        val out = ArrayList<String>()
        var from = 0
        while (true) {
            val open = text.indexOf("/Filter /ASCIIHexDecode", from)
            if (open < 0) break
            val start = text.indexOf("stream\n", open).takeIf { it >= 0 }?.plus(7) ?: break
            val end = text.indexOf(">\nendstream", start).takeIf { it >= 0 } ?: break
            out += String(text.substring(start, end).decodeHex(), UTF_8)
            from = end
        }
        return out
    }
}
