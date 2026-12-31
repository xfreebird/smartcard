package md.moldsign.app.ui.screens

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import md.moldsign.app.application.TokenPinChangeEnd
import md.moldsign.core.TokenPinChangeResult
import md.moldsign.core.TokenPinChangeResultKind
import md.moldsign.core.TokenPinChangeStep
import md.moldsign.core.TokenPinCounterMeaning
import md.moldsign.core.TokenPinRetries
import md.moldsign.core.WalletState

/** The change sheet's states with fictional digits. Its buttons only close it: no service, vault or reader is behind them. */
@Composable
internal fun TokenPinSheetPreview(wallet: WalletState, state: String) {
    val card = wallet.selectedCard ?: return
    val certificate = card.certificate?.takeIf { it.isUsbToken } ?: return
    val fields = remember(state) { PinChangeFields() }
    var open by remember(state) { mutableStateOf(true) }
    LaunchedEffect(state) {
        if (state in setOf("filled", "progress", "wrong")) { fields.new = "24681357"; fields.repeated = "24681357" }
        if (state in setOf("filled", "progress")) fields.current = "13572468"
        if (state == "unmet") { fields.current = "13572468"; fields.new = "2468"; fields.repeated = "2469" }
    }
    fun ended(kind: TokenPinChangeResultKind, left: Int? = null) = TokenPinChangeEnd.Finished(TokenPinChangeResult(kind, left), savedRemoved = true)
    val end = when (state) {
        "changed" -> ended(TokenPinChangeResultKind.CHANGED)
        "wrong" -> ended(TokenPinChangeResultKind.WRONG_CURRENT, 4)
        "blocked" -> ended(TokenPinChangeResultKind.BLOCKED, 0)
        "unknown" -> ended(TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN)
        else -> null
    }
    val retries = if (certificate.isEPass2003) TokenPinRetries(maximum = 10)
        else TokenPinRetries(TokenPinCounterMeaning.REMAINING, if (state == "low") 1 else 5, 5)
    if (open) ChangeTokenPinContent(certificate, card.readerName, fields, retries,
        step = TokenPinChangeStep.CHANGING.takeIf { state == "progress" }, end = end, acceptable = state == "filled", idle = true,
        canSave = true, saving = false, saved = null, onDismiss = { open = false }, onSave = {}, onSubmit = {})
}
