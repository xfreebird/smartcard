package md.moldsign.app.application

import java.net.URI
import java.util.Locale

/** A locally saved shortcut. Built-in entries retain their website image; custom entries use a native icon. */
data class BrowserBookmark(
    val id: String,
    val title: String,
    val url: String,
    val icon: BookmarkIcon = BookmarkIcon.Globe,
    val builtinImage: Int? = null,
)

enum class BookmarkIcon(val key: String) {
    Globe("globe"), Bookmark("bookmark"), Document("document"), Person("person"), Building("building"), Star("star");

    companion object {
        fun fromKey(key: String): BookmarkIcon = entries.firstOrNull { it.key == key } ?: Globe
    }
}

/** Accepts ordinary web addresses only. Credentials, scripts, files and malformed hostnames are rejected. */
object BookmarkUrl {
    /** Compare web origins canonically, retaining the exact case, query and fragment of each route. */
    fun sameAddress(first: String, second: String): Boolean {
        val left = normalize(first)?.let(::URI) ?: return false
        val right = normalize(second)?.let(::URI) ?: return false
        fun effectivePort(uri: URI): Int =
            if (uri.port != -1) uri.port else if (uri.scheme.equals("https", ignoreCase = true)) 443 else 80
        return left.scheme.equals(right.scheme, ignoreCase = true) &&
            left.host.equals(right.host, ignoreCase = true) && effectivePort(left) == effectivePort(right) &&
            left.rawPath.ifEmpty { "/" } == right.rawPath.ifEmpty { "/" } &&
            left.rawQuery == right.rawQuery && left.rawFragment == right.rawFragment
    }

    fun normalize(input: String): String? {
        val trimmed = input.trim()
        if (trimmed.isEmpty() || trimmed.any(Char::isWhitespace)) return null
        val value = if (trimmed.contains("://")) trimmed else "https://$trimmed"
        val uri = runCatching { URI(value) }.getOrNull() ?: return null
        return value.takeIf {
            uri.scheme?.lowercase(Locale.ROOT) in setOf("http", "https") &&
                !uri.host.isNullOrBlank() && uri.rawUserInfo == null &&
                (uri.port == -1 || uri.port in 1..65535)
        }
    }
}
