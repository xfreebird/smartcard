package md.moldsign.app.ui.screens

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import md.moldsign.app.R

/** The camera looking for the six digits on the front of the card. Nothing is stored; the person checks the result. */
@Composable
internal fun AccessNumberScanner(onScan: (String) -> Unit, onClose: () -> Unit) {
    FocusedTaskSheet(stringResource(R.string.ro_can_scan), onDismiss = onClose) {
        CardCamera(
            recognize = { text -> recognizeCAN(text.textBlocks.flatMap { block -> block.lines.map { it.text } }) },
            hint = R.string.ro_can_hint, onScan = onScan, onFailure = onClose,
        )
    }
}
