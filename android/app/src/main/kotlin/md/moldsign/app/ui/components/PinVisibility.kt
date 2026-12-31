package md.moldsign.app.ui.components

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.view.View
import android.view.WindowManager
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.editableText
import androidx.compose.ui.semantics.password
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogWindowProvider
import md.moldsign.app.R

internal fun pinTransformation(visible: Boolean): VisualTransformation =
    if (visible) VisualTransformation.None else PasswordVisualTransformation()

/** Show/Hide changes what the eye sees. Accessibility services get dots either way, never the PIN. */
internal fun Modifier.pinFieldSemantics(length: Int): Modifier = semantics {
    password()
    editableText = AnnotatedString("•".repeat(length))
}

@Composable
internal fun PinVisibilityButton(visible: Boolean, enabled: Boolean, onToggle: () -> Unit) {
    IconButton(onClick = onToggle, enabled = enabled, modifier = Modifier.size(48.dp).testTag("pin.show")) {
        Icon(if (visible) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
            stringResource(if (visible) R.string.pin_hide else R.string.pin_show))
    }
}

/** While digits can be read on the screen, keep them out of screenshots, recordings and the recent-apps picture. */
@Composable
internal fun ProtectShownPin(visible: Boolean) {
    val view = LocalView.current
    DisposableEffect(view, visible) {
        val window = generateSequence(view as Any?) { (it as? View)?.parent }.filterIsInstance<DialogWindowProvider>().firstOrNull()?.window
            ?: generateSequence(view.context as Context?) { here -> (here as? ContextWrapper)?.baseContext?.takeIf { it !== here } }.filterIsInstance<Activity>().firstOrNull()?.window
        val already = window?.let { it.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0 } ?: true
        if (visible && !already) window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        onDispose { if (visible && !already) window?.clearFlags(WindowManager.LayoutParams.FLAG_SECURE) }
    }
}
