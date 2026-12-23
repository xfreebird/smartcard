package md.moldsign.core

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets.UTF_8

/**
 * Turns a simple SVG drawing into PDF drawing operators for the picture on the signature stamp. Ported from Swift
 * `SVGEmblem`; spec/pdf/stamp-vectors.json holds what both must write, character for character.
 *
 * Supported: `svg`, `g`, `path` (every path command, arcs included), `rect`, `circle`, `ellipse`, `line`,
 * `polyline`, `polygon`; `fill`, `stroke`, `stroke-width`, `fill-rule`, line caps and joins, `transform`, given as
 * attributes, in `style="…"` or by a `<style>` block with class, element or id selectors.
 * Not supported, and refused instead of drawn wrong: text, embedded images, `use`, gradients and patterns,
 * clipping, masks and filters. Opacity is ignored (the shape is drawn solid) unless it is zero.
 * The parser reads no external entities and resolves no references, so a hostile file can only fail. It is this
 * file's own tokenizer on purpose: a platform XML parser would treat document types and entities differently.
 */
internal object SvgEmblem {
    /** Drawing operators for a box of [width] x [height] units with the origin at the bottom left. */
    class Form(val content: String, val width: Double, val height: Double)

    const val MAXIMUM_INPUT = 512 * 1024
    const val MAXIMUM_OUTPUT = 2 * 1024 * 1024
    private const val MAXIMUM_ELEMENTS = 50_000
    private const val MAXIMUM_DEPTH = 64
    private const val MAXIMUM_PATH_STEPS = 400_000

    fun failure(): CardError = CardError.Format(PdfSigningFailure.EMBLEM)

    @Volatile
    private var coatOfArms: Form? = null

    fun form(emblem: PdfStampEmblem): Form? = when (emblem) {
        PdfStampEmblem.None, is PdfStampEmblem.Raster -> null
        is PdfStampEmblem.Svg -> convert(emblem.bytes)
        PdfStampEmblem.CoatOfArms -> coatOfArms ?: synchronized(this) {
            coatOfArms ?: convert(StampPdf.resource("coat-of-arms.svg")).also { coatOfArms = it }
        }
    }

    fun convert(svg: ByteArray): Form {
        if (svg.size > MAXIMUM_INPUT) throw failure()
        // The text must be UTF-8; the tokenizer then works on its bytes.
        try {
            UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(svg))
        } catch (error: CharacterCodingException) {
            throw failure()
        }
        val root = Xml.parse(svg)
        if (root.name != "svg") throw failure()
        var box = numbers(root.attributes["viewBox"] ?: "")
        if (box.size != 4) {
            val width = length(root.attributes["width"]) ?: throw failure()
            val height = length(root.attributes["height"]) ?: throw failure()
            box = listOf(0.0, 0.0, width, height)
        }
        if (!(box[2] > 0 && box[3] > 0 && box.all { it.isFinite() && Math.abs(it) < 1e7 })) throw failure()
        val renderer = Renderer(rules(root))
        renderer.out.append("1 0 0 -1 ${fmt(-box[0])} ${fmt(box[1] + box[3])} cm\n")
        renderer.draw(root, Style(), 0, isRoot = true)
        if (renderer.shapes <= 0) throw failure()
        return Form(renderer.out.toString(), box[2], box[3])
    }

    // ---------------------------------------------------------------- numbers

    /**
     * At most [decimals] decimals, no trailing zeros, never "-0". Written with integer arithmetic after one rounding
     * step (`floor(|value| * 10^decimals + 0.5)`) so that every port prints the same digits.
     */
    fun fmt(value: Double, decimals: Int = 3): String {
        if (!value.isFinite() || Math.abs(value) >= 1e9) return "0"
        var unit = 1L
        repeat(decimals) { unit *= 10 }
        val total = Math.floor(Math.abs(value) * unit.toDouble() + 0.5).toLong()
        if (total == 0L) return "0"
        var text = (total / unit).toString()
        val fraction = total % unit
        if (fraction != 0L) text += "." + fraction.toString().padStart(decimals, '0').trimEnd('0')
        return if (value < 0) "-$text" else text
    }

    /** Every number in [text], as SVG writes them: "1.5.5" is 1.5 and .5, "10-5" is 10 and -5. */
    fun numbers(text: String): List<Double> {
        val scanner = NumberScanner(text)
        val out = ArrayList<Double>()
        while (true) out += scanner.number() ?: break
        return out
    }

    /** A length in user units; `px` or no unit as written, physical units at 96 per inch. */
    fun length(text: String?): Double? {
        if (text == null) return null
        val scanner = NumberScanner(text)
        val value = scanner.number() ?: return null
        return when (StampText.trimSpaces(text.substring(scanner.position))) {
            "", "px" -> value
            "pt" -> value * 96 / 72
            "mm" -> value * 96 / 25.4
            "cm" -> value * 96 / 2.54
            "in" -> value * 96
            else -> null
        }
    }

    /** Reads numbers, flags and commands. Only ASCII counts, so the characters of the text stand for its bytes. */
    class NumberScanner(val text: String) {
        var position = 0

        private fun separator(char: Char) = char == ' ' || char == '\t' || char == '\n' || char == '\r' || char == ','

        fun skipSeparators() {
            while (position < text.length && separator(text[position])) position++
        }

        fun number(): Double? {
            skipSeparators()
            val start = position
            fun digit(at: Int) = at < text.length && text[at] in '0'..'9'
            if (position < text.length && (text[position] == '-' || text[position] == '+')) position++
            var digits = 0
            while (digit(position)) { position++; digits++ }
            if (position < text.length && text[position] == '.') {
                position++
                while (digit(position)) { position++; digits++ }
            }
            if (digits == 0) {
                position = start
                return null
            }
            if (position < text.length && (text[position] == 'e' || text[position] == 'E')) {
                var exponent = position + 1
                if (exponent < text.length && (text[exponent] == '-' || text[exponent] == '+')) exponent++
                if (digit(exponent)) {
                    while (digit(exponent)) exponent++
                    position = exponent
                }
            }
            return text.substring(start, position).toDoubleOrNull()
        }

        /** One arc flag: a single 0 or 1, which may touch the next number. */
        fun flag(): Boolean? {
            skipSeparators()
            if (position >= text.length || (text[position] != '0' && text[position] != '1')) return null
            return text[position++] == '1'
        }

        fun command(): Char? {
            skipSeparators()
            if (position >= text.length) return null
            val char = text[position]
            if (!(char in 'A'..'Z' || char in 'a'..'z') || char == 'e' || char == 'E') return null
            position++
            return char
        }

        val atEnd: Boolean
            get() {
                var index = position
                while (index < text.length && separator(text[index])) index++
                return index >= text.length
            }
    }

    /**
     * A number as Swift's `Double(String)` reads one: the whole text, no spaces; decimal or hexadecimal, "inf",
     * "infinity", "nan" and "snan" in any case, the last two with an optional payload. Kotlin's own parser also
     * takes "1f" and refuses "0x10".
     */
    private fun number(text: String): Double? {
        val sign = if (text.startsWith("-")) -1.0 else 1.0
        val body = if (text.startsWith("-") || text.startsWith("+")) text.substring(1) else text
        val lower = body.lowercase()
        if (lower == "inf" || lower == "infinity") return sign * Double.POSITIVE_INFINITY
        if (NOT_A_NUMBER.matches(body)) return Double.NaN
        if (DECIMAL.matches(body)) return text.toDoubleOrNull()
        if (HEXADECIMAL.matches(body)) return (text + if (body.contains('p') || body.contains('P')) "" else "p0").toDoubleOrNull()
        return null
    }

    private val DECIMAL = Regex("""([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?""")
    private val HEXADECIMAL = Regex("""0[xX]([0-9a-fA-F]+\.?[0-9a-fA-F]*|\.[0-9a-fA-F]+)([pP][+-]?[0-9]+)?""")

    // The payload is a whole number as C writes one: decimal, octal after a 0, hexadecimal after "0x".
    private val NOT_A_NUMBER = Regex("""[sS]?[nN][aA][nN](\((0x[0-9a-fA-F]*|0[0-7]*|[1-9][0-9]*)?\))?""")

    // ---------------------------------------------------------------- style

    class Style(
        var fill: String = "black",
        var stroke: String = "none",
        var strokeWidth: String = "1",
        var fillRule: String = "nonzero",
        var lineCap: String = "butt",
        var lineJoin: String = "miter",
        var miterLimit: String = "4",
        var hidden: Boolean = false,
    ) {
        fun copy() = Style(fill, stroke, strokeWidth, fillRule, lineCap, lineJoin, miterLimit, hidden)
    }

    /** The CSS color names, each followed by its hex value. Shared with the other ports: spec/pdf/stamp-vectors.json. */
    val namedColors: Map<String, String> = run {
        val list = """
        aliceblue f0f8ff antiquewhite faebd7 aqua 00ffff aquamarine 7fffd4 azure f0ffff beige f5f5dc
        bisque ffe4c4 black 000000 blanchedalmond ffebcd blue 0000ff blueviolet 8a2be2 brown a52a2a
        burlywood deb887 cadetblue 5f9ea0 chartreuse 7fff00 chocolate d2691e coral ff7f50 cornflowerblue 6495ed
        cornsilk fff8dc crimson dc143c cyan 00ffff darkblue 00008b darkcyan 008b8b darkgoldenrod b8860b
        darkgray a9a9a9 darkgreen 006400 darkgrey a9a9a9 darkkhaki bdb76b darkmagenta 8b008b darkolivegreen 556b2f
        darkorange ff8c00 darkorchid 9932cc darkred 8b0000 darksalmon e9967a darkseagreen 8fbc8f darkslateblue 483d8b
        darkslategray 2f4f4f darkslategrey 2f4f4f darkturquoise 00ced1 darkviolet 9400d3 deeppink ff1493 deepskyblue 00bfff
        dimgray 696969 dimgrey 696969 dodgerblue 1e90ff firebrick b22222 floralwhite fffaf0 forestgreen 228b22
        fuchsia ff00ff gainsboro dcdcdc ghostwhite f8f8ff gold ffd700 goldenrod daa520 gray 808080
        green 008000 greenyellow adff2f grey 808080 honeydew f0fff0 hotpink ff69b4 indianred cd5c5c
        indigo 4b0082 ivory fffff0 khaki f0e68c lavender e6e6fa lavenderblush fff0f5 lawngreen 7cfc00
        lemonchiffon fffacd lightblue add8e6 lightcoral f08080 lightcyan e0ffff lightgoldenrodyellow fafad2 lightgray d3d3d3
        lightgreen 90ee90 lightgrey d3d3d3 lightpink ffb6c1 lightsalmon ffa07a lightseagreen 20b2aa lightskyblue 87cefa
        lightslategray 778899 lightslategrey 778899 lightsteelblue b0c4de lightyellow ffffe0 lime 00ff00 limegreen 32cd32
        linen faf0e6 magenta ff00ff maroon 800000 mediumaquamarine 66cdaa mediumblue 0000cd mediumorchid ba55d3
        mediumpurple 9370db mediumseagreen 3cb371 mediumslateblue 7b68ee mediumspringgreen 00fa9a mediumturquoise 48d1cc mediumvioletred c71585
        midnightblue 191970 mintcream f5fffa mistyrose ffe4e1 moccasin ffe4b5 navajowhite ffdead navy 000080
        oldlace fdf5e6 olive 808000 olivedrab 6b8e23 orange ffa500 orangered ff4500 orchid da70d6
        palegoldenrod eee8aa palegreen 98fb98 paleturquoise afeeee palevioletred db7093 papayawhip ffefd5 peachpuff ffdab9
        peru cd853f pink ffc0cb plum dda0dd powderblue b0e0e6 purple 800080 rebeccapurple 663399
        red ff0000 rosybrown bc8f8f royalblue 4169e1 saddlebrown 8b4513 salmon fa8072 sandybrown f4a460
        seagreen 2e8b57 seashell fff5ee sienna a0522d silver c0c0c0 skyblue 87ceeb slateblue 6a5acd
        slategray 708090 slategrey 708090 snow fffafa springgreen 00ff7f steelblue 4682b4 tan d2b48c
        teal 008080 thistle d8bfd8 tomato ff6347 turquoise 40e0d0 violet ee82ee wheat f5deb3
        white ffffff whitesmoke f5f5f5 yellow ffff00 yellowgreen 9acd32
        """.split(' ', '\n').filter { it.isNotEmpty() }
        val table = HashMap<String, String>()
        for (index in 0 until list.size - 1 step 2) table[list[index]] = list[index + 1]
        table
    }

    /** Red, green and blue from 0 to 1; null for "none". Anything that is not a plain color is refused. */
    fun color(text: String): Triple<Double, Double, Double>? {
        val value = StampText.trimSpaces(text).lowercase()
        if (value == "none" || value == "transparent") return null
        if (value == "currentcolor") return Triple(0.0, 0.0, 0.0)
        if (value.startsWith("#")) {
            val bytes = value.toByteArray(UTF_8)
            val digits = (1 until bytes.size).mapNotNull { PdfParser.hexValue(bytes.u8(it)) }
            if (digits.size == 3 && bytes.size == 4) {
                return Triple(digits[0] * 17 / 255.0, digits[1] * 17 / 255.0, digits[2] * 17 / 255.0)
            }
            if (digits.size == 6 && bytes.size == 7) {
                return Triple(((digits[0] shl 4) or digits[1]) / 255.0, ((digits[2] shl 4) or digits[3]) / 255.0, ((digits[4] shl 4) or digits[5]) / 255.0)
            }
            throw failure()
        }
        if (value.startsWith("rgb(") && value.endsWith(")")) {
            val parts = value.substring(4, value.length - 1).split(',').filter { it.isNotEmpty() }.map(StampText::trimSpaces)
            if (parts.size != 3) throw failure()
            // The smaller and the larger as Swift picks them, so that "nan" ends the same way there and here.
            fun clamped(number: Double, top: Double): Double {
                val raised = if (0.0 >= number) 0.0 else number
                return (if (top < raised) top else raised) / top
            }
            val channels = parts.mapNotNull { part ->
                if (part.endsWith("%")) number(part.dropLast(1))?.let { clamped(it, 100.0) } else number(part)?.let { clamped(it, 255.0) }
            }
            if (channels.size != 3) throw failure()
            return Triple(channels[0], channels[1], channels[2])
        }
        return color("#" + (namedColors[value] ?: throw failure()))
    }

    private class Rule(val element: String?, val className: String?, val id: String?, val declarations: List<Pair<String, String>>) {
        val rank: Int get() = if (id != null) 2 else if (className != null) 1 else 0
    }

    private fun declarations(text: String): List<Pair<String, String>> = text.split(';').filter { it.isNotEmpty() }.mapNotNull { part ->
        val colon = part.indexOf(':')
        if (colon < 0) return@mapNotNull null
        val name = StampText.trimSpacesAndLineEnds(part.substring(0, colon)).lowercase()
        val value = StampText.trimSpacesAndLineEnds(part.substring(colon + 1))
        if (name.isEmpty()) null else name to value
    }

    private fun rules(root: Xml.Node): List<Rule> {
        val sheets = ArrayList<String>()
        fun collect(node: Xml.Node, depth: Int) {
            if (depth >= MAXIMUM_DEPTH) return
            if (node.name == "style") sheets += node.text.toString()
            for (child in node.children) collect(child, depth + 1)
        }
        collect(root, 0)
        val rules = ArrayList<Rule>()
        for (sheet in sheets) {
            var css = sheet
            while (true) {
                val open = css.indexOf("/*")
                val close = if (open < 0) -1 else css.indexOf("*/", open + 2)
                if (close < 0) break
                css = css.removeRange(open, close + 2)
            }
            for (block in css.split('}').filter { it.isNotEmpty() }) {
                val brace = block.indexOf('{')
                if (brace < 0) continue
                val body = declarations(block.substring(brace + 1))
                for (selector in block.substring(0, brace).split(',').filter { it.isNotEmpty() }) {
                    val name = StampText.trimSpacesAndLineEnds(selector)
                    if (name.isEmpty() || name.contains(' ') || name.contains('>') || name.contains(':') || name.contains('[')) continue
                    val dot = name.indexOf('.')
                    if (name.startsWith("#")) {
                        rules += Rule(null, null, name.substring(1), body)
                    } else if (dot >= 0) {
                        rules += Rule(name.substring(0, dot).ifEmpty { null }, name.substring(dot + 1), null, body)
                    } else {
                        rules += Rule(name, null, null, body)
                    }
                }
            }
        }
        return rules.sortedBy { it.rank } // stable: rules of one rank keep their order
    }

    // ---------------------------------------------------------------- drawing

    private class Renderer(val rules: List<Rule>) {
        val out = StringBuilder()
        var shapes = 0
        var elements = 0

        /** Presentation attributes, then style rules, then the element's own `style`. */
        fun resolved(node: Xml.Node): Map<String, String> {
            val properties = HashMap(node.attributes)
            val classes = (node.attributes["class"] ?: "").split(' ').filter { it.isNotEmpty() }
            for (rule in rules) {
                if (rule.element != null && rule.element != node.name) continue
                if (rule.className != null && rule.className !in classes) continue
                if (rule.id != null && rule.id != node.attributes["id"]) continue
                for ((name, value) in rule.declarations) properties[name] = value
            }
            for ((name, value) in declarations(node.attributes["style"] ?: "")) properties[name] = value
            return properties
        }

        fun draw(node: Xml.Node, inherited: Style, depth: Int, isRoot: Boolean = false) {
            elements++
            if (depth >= MAXIMUM_DEPTH || elements > MAXIMUM_ELEMENTS || out.length > MAXIMUM_OUTPUT) throw failure()
            val properties = resolved(node)
            for (name in listOf("clip-path", "mask", "filter")) {
                val value = properties[name]
                if (value != null && StampText.trimSpaces(value) != "none") throw failure()
            }
            if (properties["display"]?.let(StampText::trimSpaces) == "none") return
            val style = inherited.copy()
            fun own(name: String): String? = properties[name]?.let(StampText::trimSpaces)?.takeIf { it != "inherit" && it.isNotEmpty() }
            own("fill")?.let { style.fill = it }
            own("stroke")?.let { style.stroke = it }
            own("stroke-width")?.let { style.strokeWidth = it }
            own("fill-rule")?.let { style.fillRule = it }
            own("stroke-linecap")?.let { style.lineCap = it }
            own("stroke-linejoin")?.let { style.lineJoin = it }
            own("stroke-miterlimit")?.let { style.miterLimit = it }
            own("visibility")?.let { style.hidden = it != "visible" }

            when (node.name) {
                "svg", "g", "a" -> {
                    if (node.name == "svg" && !isRoot) throw failure() // a drawing inside the drawing has its own coordinates
                    val matrix = if (isRoot) null else transform(properties["transform"])
                    if (matrix != null) out.append("q $matrix cm\n")
                    for (child in node.children) draw(child, style, depth + 1)
                    if (matrix != null) out.append("Q\n")
                    return
                }
                "switch" -> {
                    // Illustrator wraps the drawing in a switch beside a foreignObject for its own use.
                    node.children.firstOrNull { it.name != "foreignObject" }?.let { draw(it, style, depth + 1) }
                    return
                }
                "defs", "title", "desc", "metadata", "style", "namedview", "linearGradient", "radialGradient",
                "pattern", "clipPath", "mask", "filter", "symbol", "marker" -> return
                "path", "rect", "circle", "ellipse", "line", "polyline", "polygon" -> Unit
                else -> throw failure() // text, image, use, foreignObject and anything unknown
            }

            val path = Path()
            when (node.name) {
                "path" -> path.add(properties["d"] ?: "")
                "rect" -> {
                    val x = length(properties["x"]) ?: 0.0
                    val y = length(properties["y"]) ?: 0.0
                    val width = length(properties["width"])
                    val height = length(properties["height"])
                    if (width == null || height == null || !(width >= 0 && height >= 0)) throw failure()
                    var rx = length(properties["rx"])
                    var ry = length(properties["ry"])
                    if (rx == null) rx = ry
                    if (ry == null) ry = rx
                    path.rectangle(x, y, width, height, lower(upper(rx ?: 0.0, 0.0), width / 2), lower(upper(ry ?: 0.0, 0.0), height / 2))
                }
                "circle" -> {
                    val radius = length(properties["r"])
                    if (radius == null || !(radius >= 0)) throw failure()
                    path.ellipse(length(properties["cx"]) ?: 0.0, length(properties["cy"]) ?: 0.0, radius, radius)
                }
                "ellipse" -> {
                    val rx = length(properties["rx"])
                    val ry = length(properties["ry"])
                    if (rx == null || ry == null || !(rx >= 0 && ry >= 0)) throw failure()
                    path.ellipse(length(properties["cx"]) ?: 0.0, length(properties["cy"]) ?: 0.0, rx, ry)
                }
                "line" -> {
                    path.move(length(properties["x1"]) ?: 0.0, length(properties["y1"]) ?: 0.0)
                    path.line(length(properties["x2"]) ?: 0.0, length(properties["y2"]) ?: 0.0)
                    style.fill = "none"
                }
                else -> {
                    val points = numbers(properties["points"] ?: "")
                    if (points.size < 4 || points.size % 2 != 0) throw failure()
                    path.move(points[0], points[1])
                    for (index in 2 until points.size step 2) path.line(points[index], points[index + 1])
                    if (node.name == "polygon") path.close()
                }
            }
            fun invisible(name: String) = numbers(properties[name] ?: "1").firstOrNull() == 0.0
            val fill = if (style.hidden || invisible("opacity") || invisible("fill-opacity")) null else color(style.fill)
            val width = length(style.strokeWidth) ?: 1.0
            val stroke = if (style.hidden || invisible("opacity") || invisible("stroke-opacity") || width <= 0) null else color(style.stroke)
            if (path.operators.isEmpty() || (fill == null && stroke == null)) return
            shapes++
            val matrix = transform(properties["transform"])
            out.append("q\n")
            if (matrix != null) out.append("$matrix cm\n")
            if (fill != null) out.append("${fmt(fill.first)} ${fmt(fill.second)} ${fmt(fill.third)} rg\n")
            if (stroke != null) {
                out.append("${fmt(stroke.first)} ${fmt(stroke.second)} ${fmt(stroke.third)} RG ${fmt(width)} w\n")
                val cap = mapOf("butt" to 0, "round" to 1, "square" to 2)[StampText.trimSpaces(style.lineCap)]
                if (cap != null && cap != 0) out.append("$cap J\n")
                val join = mapOf("miter" to 0, "round" to 1, "bevel" to 2)[StampText.trimSpaces(style.lineJoin)]
                if (join != null && join != 0) out.append("$join j\n")
                val limit = numbers(style.miterLimit).firstOrNull()
                if (limit != null && limit >= 1 && limit != 4.0) out.append("${fmt(limit)} M\n")
            }
            out.append(path.operators)
            val evenOdd = StampText.trimSpaces(style.fillRule) == "evenodd"
            out.append(
                if (fill != null && stroke != null) (if (evenOdd) "B*\n" else "B\n")
                else if (fill != null) (if (evenOdd) "f*\n" else "f\n")
                else "S\n",
            )
            out.append("Q\n")
        }

        /** The `transform` attribute as the six numbers of one PDF matrix, or null without one. */
        fun transform(text: String?): String? {
            if (text == null || StampText.trimSpacesAndLineEnds(text).isEmpty()) return null
            var a = 1.0; var b = 0.0; var c = 0.0; var d = 1.0; var e = 0.0; var f = 0.0
            fun multiply(m0: Double, m1: Double, m2: Double, m3: Double, m4: Double, m5: Double) {
                val na = a * m0 + c * m1; val nb = b * m0 + d * m1
                val nc = a * m2 + c * m3; val nd = b * m2 + d * m3
                val ne = a * m4 + c * m5 + e; val nf = b * m4 + d * m5 + f
                a = na; b = nb; c = nc; d = nd; e = ne; f = nf
            }
            var rest: String = text
            while (true) {
                val open = rest.indexOf('(')
                if (open < 0) break
                val close = rest.indexOf(')', open)
                if (close < 0) throw failure()
                val name = rest.substring(0, open).trim(' ', ',', '\t', '\r', '\n')
                val values = numbers(rest.substring(open + 1, close))
                rest = rest.substring(close + 1)
                when {
                    name == "matrix" && values.size == 6 -> multiply(values[0], values[1], values[2], values[3], values[4], values[5])
                    name == "translate" && values.size == 1 -> multiply(1.0, 0.0, 0.0, 1.0, values[0], 0.0)
                    name == "translate" && values.size == 2 -> multiply(1.0, 0.0, 0.0, 1.0, values[0], values[1])
                    name == "scale" && values.size == 1 -> multiply(values[0], 0.0, 0.0, values[0], 0.0, 0.0)
                    name == "scale" && values.size == 2 -> multiply(values[0], 0.0, 0.0, values[1], 0.0, 0.0)
                    name == "rotate" && (values.size == 1 || values.size == 3) -> {
                        val angle = values[0] * Math.PI / 180
                        if (values.size == 3) multiply(1.0, 0.0, 0.0, 1.0, values[1], values[2])
                        multiply(cos(angle), sin(angle), -sin(angle), cos(angle), 0.0, 0.0)
                        if (values.size == 3) multiply(1.0, 0.0, 0.0, 1.0, -values[1], -values[2])
                    }
                    name == "skewX" && values.size == 1 -> multiply(1.0, 0.0, tan(values[0] * Math.PI / 180), 1.0, 0.0, 0.0)
                    name == "skewY" && values.size == 1 -> multiply(1.0, tan(values[0] * Math.PI / 180), 0.0, 1.0, 0.0, 0.0)
                    else -> throw failure()
                }
            }
            if (StampText.trimSpacesAndLineEnds(rest).isNotEmpty()) throw failure()
            val values = listOf(a, b, c, d, e, f)
            if (values.any { !it.isFinite() }) throw failure()
            // Six decimals for the scale part: three would distort small drawings.
            return values.take(4).joinToString(" ") { fmt(it, 6) } + " " + fmt(e) + " " + fmt(f)
        }
    }

    // StrictMath gives the same digits on every Java runtime and on Android.
    private fun cos(x: Double) = StrictMath.cos(x)
    private fun sin(x: Double) = StrictMath.sin(x)
    private fun tan(x: Double) = StrictMath.tan(x)

    // The smaller and the larger of two numbers as Swift's `min` and `max` choose them.
    private fun lower(x: Double, y: Double) = if (y < x) y else x
    private fun upper(x: Double, y: Double) = if (y >= x) y else x

    /** Path construction operators. Curves other than cubic Béziers are converted to them. */
    class Path {
        private val text = StringBuilder()
        val operators: CharSequence get() = text
        private var currentX = 0.0
        private var currentY = 0.0
        private var startX = 0.0
        private var startY = 0.0

        /** Second control point of the last cubic, or the control point of the last quadratic. */
        private var hasControl = false
        private var controlX = 0.0
        private var controlY = 0.0
        private var controlIsCubic = false

        fun move(x: Double, y: Double) {
            text.append("${fmt(x)} ${fmt(y)} m\n")
            currentX = x; currentY = y; startX = x; startY = y; hasControl = false
        }

        fun line(x: Double, y: Double) {
            text.append("${fmt(x)} ${fmt(y)} l\n")
            currentX = x; currentY = y; hasControl = false
        }

        fun cubic(x1: Double, y1: Double, x2: Double, y2: Double, x: Double, y: Double) {
            text.append("${fmt(x1)} ${fmt(y1)} ${fmt(x2)} ${fmt(y2)} ${fmt(x)} ${fmt(y)} c\n")
            currentX = x; currentY = y; hasControl = true; controlX = x2; controlY = y2; controlIsCubic = true
        }

        fun quadratic(x1: Double, y1: Double, x: Double, y: Double) {
            val fromX = currentX
            val fromY = currentY
            cubic(fromX + 2 * (x1 - fromX) / 3, fromY + 2 * (y1 - fromY) / 3, x + 2 * (x1 - x) / 3, y + 2 * (y1 - y) / 3, x, y)
            hasControl = true; controlX = x1; controlY = y1; controlIsCubic = false
        }

        fun close() {
            text.append("h\n")
            currentX = startX; currentY = startY; hasControl = false
        }

        fun rectangle(x: Double, y: Double, width: Double, height: Double, rx: Double, ry: Double) {
            if (!(width > 0 && height > 0)) return
            if (!(rx > 0 && ry > 0)) {
                move(x, y); line(x + width, y); line(x + width, y + height); line(x, y + height); close()
                return
            }
            val kx = rx * 0.5522847498
            val ky = ry * 0.5522847498
            move(x + rx, y)
            line(x + width - rx, y)
            cubic(x + width - rx + kx, y, x + width, y + ry - ky, x + width, y + ry)
            line(x + width, y + height - ry)
            cubic(x + width, y + height - ry + ky, x + width - rx + kx, y + height, x + width - rx, y + height)
            line(x + rx, y + height)
            cubic(x + rx - kx, y + height, x, y + height - ry + ky, x, y + height - ry)
            line(x, y + ry)
            cubic(x, y + ry - ky, x + rx - kx, y, x + rx, y)
            close()
        }

        fun ellipse(cx: Double, cy: Double, rx: Double, ry: Double) {
            if (!(rx > 0 && ry > 0)) return
            val kx = rx * 0.5522847498
            val ky = ry * 0.5522847498
            move(cx + rx, cy)
            cubic(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry)
            cubic(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy)
            cubic(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry)
            cubic(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy)
            close()
        }

        /** An elliptical arc from the current point (SVG 1.1 appendix F.6), as cubic Béziers of at most 90 degrees. */
        fun arc(radiusX: Double, radiusY: Double, rotation: Double, large: Boolean, sweep: Boolean, x: Double, y: Double) {
            val fromX = currentX
            val fromY = currentY
            var rx = Math.abs(radiusX)
            var ry = Math.abs(radiusY)
            if (!(rx > 0 && ry > 0 && (fromX != x || fromY != y))) {
                line(x, y)
                return
            }
            val phi = rotation * Math.PI / 180
            val cosPhi = cos(phi)
            val sinPhi = sin(phi)
            val dx = (fromX - x) / 2
            val dy = (fromY - y) / 2
            val x1 = cosPhi * dx + sinPhi * dy
            val y1 = -sinPhi * dx + cosPhi * dy
            val lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
            if (lambda > 1) {
                rx *= Math.sqrt(lambda)
                ry *= Math.sqrt(lambda)
            }
            val numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
            val denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
            var factor = if (denominator == 0.0) 0.0 else Math.sqrt(upper(0.0, numerator / denominator))
            if (large == sweep) factor = -factor
            val cxp = factor * rx * y1 / ry
            val cyp = -factor * ry * x1 / rx
            val cx = cosPhi * cxp - sinPhi * cyp + (fromX + x) / 2
            val cy = sinPhi * cxp + cosPhi * cyp + (fromY + y) / 2
            fun angle(ux: Double, uy: Double, vx: Double, vy: Double) = StrictMath.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            val theta = angle(1.0, 0.0, (x1 - cxp) / rx, (y1 - cyp) / ry)
            var delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
            if (!sweep && delta > 0) delta -= 2 * Math.PI
            if (sweep && delta < 0) delta += 2 * Math.PI
            // Numbers too large to be a drawing give no angle: refused, where Swift would stop the program.
            val quarters = Math.ceil(Math.abs(delta) / (Math.PI / 2))
            if (!quarters.isFinite()) throw failure()
            val segments = maxOf(1, quarters.toInt())
            val step = delta / segments
            val handle = 4.0 / 3.0 * tan(step / 4)
            var angleNow = theta
            for (index in 0 until segments) {
                val next = angleNow + step
                fun pointX(a: Double, ex: Double, ey: Double) = cosPhi * (rx * (cos(a) + ex)) - sinPhi * (ry * (sin(a) + ey)) + cx
                fun pointY(a: Double, ex: Double, ey: Double) = sinPhi * (rx * (cos(a) + ex)) + cosPhi * (ry * (sin(a) + ey)) + cy
                val firstX = pointX(angleNow, -handle * sin(angleNow), handle * cos(angleNow))
                val firstY = pointY(angleNow, -handle * sin(angleNow), handle * cos(angleNow))
                val secondX = pointX(next, handle * sin(next), -handle * cos(next))
                val secondY = pointY(next, handle * sin(next), -handle * cos(next))
                // The last segment ends exactly where the arc was told to end.
                val last = index == segments - 1
                cubic(firstX, firstY, secondX, secondY, if (last) x else pointX(next, 0.0, 0.0), if (last) y else pointY(next, 0.0, 0.0))
                angleNow = next
            }
            hasControl = false
        }

        fun add(data: String) {
            val scanner = NumberScanner(data)
            var command = '\u0000'
            var steps = 0
            while (!scanner.atEnd) {
                steps++
                if (steps > MAXIMUM_PATH_STEPS) throw failure()
                val next = scanner.command()
                if (next != null) {
                    command = next
                    if (command == 'Z' || command == 'z') {
                        close()
                        continue
                    }
                } else if (command == 'M') {
                    command = 'L' // further pairs after a move are lines
                } else if (command == 'm') {
                    command = 'l'
                } else if (command == '\u0000' || command == 'Z' || command == 'z') {
                    throw failure()
                }
                val relative = command >= 'a'
                val baseX = if (relative) currentX else 0.0
                val baseY = if (relative) currentY else 0.0
                fun take(count: Int): DoubleArray = DoubleArray(count) { scanner.number()?.takeIf { it.isFinite() } ?: throw failure() }
                when (command.lowercaseChar()) {
                    'm' -> { val v = take(2); move(baseX + v[0], baseY + v[1]) }
                    'l' -> { val v = take(2); line(baseX + v[0], baseY + v[1]) }
                    'h' -> { val v = take(1); line(baseX + v[0], currentY) }
                    'v' -> { val v = take(1); line(currentX, baseY + v[0]) }
                    'c' -> {
                        val v = take(6)
                        cubic(baseX + v[0], baseY + v[1], baseX + v[2], baseY + v[3], baseX + v[4], baseY + v[5])
                    }
                    's' -> {
                        val v = take(4)
                        val mirror = hasControl && controlIsCubic
                        cubic(if (mirror) 2 * currentX - controlX else currentX, if (mirror) 2 * currentY - controlY else currentY,
                            baseX + v[0], baseY + v[1], baseX + v[2], baseY + v[3])
                    }
                    'q' -> { val v = take(4); quadratic(baseX + v[0], baseY + v[1], baseX + v[2], baseY + v[3]) }
                    't' -> {
                        val v = take(2)
                        val mirror = hasControl && !controlIsCubic
                        quadratic(if (mirror) 2 * currentX - controlX else currentX, if (mirror) 2 * currentY - controlY else currentY,
                            baseX + v[0], baseY + v[1])
                    }
                    'a' -> {
                        val radii = take(3)
                        val large = scanner.flag() ?: throw failure()
                        val sweep = scanner.flag() ?: throw failure()
                        val v = take(2)
                        arc(radii[0], radii[1], radii[2], large, sweep, baseX + v[0], baseY + v[1])
                    }
                    else -> throw failure()
                }
            }
        }
    }

    // ---------------------------------------------------------------- XML

    /** Elements and attributes only: no entity declarations, no external references, no namespaces. */
    object Xml {
        class Node(val name: String) {
            val attributes = HashMap<String, String>()
            val children = ArrayList<Node>()
            val text = StringBuilder()
        }

        fun parse(bytes: ByteArray): Node {
            var position = 0
            val stack = ArrayList<Node>()
            var root: Node? = null
            fun at(index: Int) = bytes[index].toInt() and 0xFF
            fun starts(text: String) = position + text.length <= bytes.size && text.indices.all { at(position + it) == text[it].code }
            fun skipPast(text: String) {
                val end = PdfStructure.find(text, bytes, position, bytes.size) ?: throw failure()
                position = end + text.length
            }
            fun utf8(from: Int, to: Int) = String(bytes, from, to - from, UTF_8)
            fun decoded(from: Int, to: Int): String {
                var text = utf8(from, to)
                if (!text.contains('&')) return text
                for ((entity, value) in listOf("&lt;" to "<", "&gt;" to ">", "&quot;" to "\"", "&apos;" to "'", "&amp;" to "&")) text = text.replace(entity, value)
                return text
            }
            fun local(name: String) = name.split(':').lastOrNull { it.isNotEmpty() } ?: name
            fun space(byte: Int) = byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
            fun nameCharacter(byte: Int) = !(space(byte) || byte == '='.code || byte == '>'.code || byte == '/'.code || byte == '<'.code)
            fun skipSpace() {
                while (position < bytes.size && space(at(position))) position++
            }
            var count = 0
            while (position < bytes.size) {
                if (at(position) != '<'.code) {
                    val start = position
                    while (position < bytes.size && at(position) != '<'.code) position++
                    stack.lastOrNull()?.takeIf { it.name == "style" }?.text?.append(decoded(start, position))
                    continue
                }
                if (starts("<!--")) {
                    skipPast("-->")
                    continue
                }
                if (starts("<![CDATA[")) {
                    val start = position + 9
                    skipPast("]]>")
                    stack.lastOrNull()?.takeIf { it.name == "style" }?.text?.append(utf8(start, position - 3))
                    continue
                }
                if (starts("<?")) {
                    skipPast("?>")
                    continue
                }
                if (starts("<!")) {
                    // A document type, with or without an internal subset. Its entities are never expanded.
                    var depth = 0
                    while (position < bytes.size) {
                        val byte = at(position)
                        position++
                        if (byte == '['.code) depth++
                        if (byte == ']'.code) depth--
                        if (byte == '>'.code && depth <= 0) break
                    }
                    continue
                }
                if (starts("</")) {
                    skipPast(">")
                    if (stack.isEmpty()) throw failure()
                    stack.removeAt(stack.size - 1)
                    continue
                }
                position++
                var start = position
                while (position < bytes.size && nameCharacter(at(position))) position++
                if (position <= start) throw failure()
                val node = Node(local(utf8(start, position)))
                count++
                if (count > MAXIMUM_ELEMENTS || stack.size >= MAXIMUM_DEPTH) throw failure()
                var selfClosing = false
                while (true) {
                    skipSpace()
                    if (position >= bytes.size) throw failure()
                    if (at(position) == '>'.code) {
                        position++
                        break
                    }
                    if (at(position) == '/'.code) {
                        position++
                        if (position >= bytes.size || at(position) != '>'.code) throw failure()
                        position++
                        selfClosing = true
                        break
                    }
                    start = position
                    while (position < bytes.size && nameCharacter(at(position))) position++
                    if (position <= start) throw failure()
                    val name = utf8(start, position)
                    skipSpace()
                    if (position >= bytes.size || at(position) != '='.code) throw failure()
                    position++
                    skipSpace()
                    if (position >= bytes.size || (at(position) != '"'.code && at(position) != '\''.code)) throw failure()
                    val quote = at(position)
                    position++
                    start = position
                    while (position < bytes.size && at(position) != quote) position++
                    if (position >= bytes.size) throw failure()
                    // Namespaced attributes (xlink:href, xml:space) keep their prefix and are never read.
                    node.attributes[name] = decoded(start, position)
                    position++
                }
                val parent = stack.lastOrNull()
                if (parent != null) parent.children += node else if (root == null) root = node else throw failure()
                if (!selfClosing) stack += node
            }
            if (stack.isNotEmpty()) throw failure()
            return root ?: throw failure()
        }
    }
}
