package md.moldsign.app.presentation

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import md.moldsign.app.R
import md.moldsign.app.presentation.MainViewModel.PinChangeOutcome
import md.moldsign.core.CardPinReference
import md.moldsign.core.PinChangeMessage
import md.moldsign.core.PinChangeStep
import md.moldsign.core.SavedPinAction
import md.moldsign.core.messages

/** False while another try with the typed PINs can still help: a wrong or refused PIN, a card that went away. */
val PinChangeOutcome.isFinal: Boolean
    get() = when (this) {
        is PinChangeOutcome.Changed, PinChangeOutcome.Unavailable -> true
        is PinChangeOutcome.Failed -> false
        is PinChangeOutcome.Stopped -> error.messages.none {
            it is PinChangeMessage.RunAgain || it is PinChangeMessage.WrongPin || it is PinChangeMessage.NewPinFormat ||
                it is PinChangeMessage.CurrentPinLength || it is PinChangeMessage.NewPinSameAsCurrent
        }
    }

/** What the sheet says, most important first. */
fun pinChangeLines(context: Context, outcome: PinChangeOutcome): List<String> = when (outcome) {
    is PinChangeOutcome.Changed -> listOfNotNull(
        context.appString(R.string.pin_change_done),
        outcome.status?.let { context.appString(R.string.pin_change_attempts, it.triesLeft, it.maxTries) },
    ) + savedLines(context, outcome.saved)
    is PinChangeOutcome.Stopped -> outcome.error.messages.map { pinChangeMessageText(context, it) } + savedLines(context, outcome.saved)
    is PinChangeOutcome.Failed -> listOf(errorText(context, outcome.error))
    PinChangeOutcome.Unavailable -> listOf(context.appString(R.string.pin_change_reader_only))
}

private fun savedLines(context: Context, saved: SavedPinAction): List<String> = when (saved) {
    SavedPinAction.KEEP -> emptyList()
    SavedPinAction.REPLACE -> listOf(context.appString(R.string.pin_change_saved_replaced))
    SavedPinAction.DELETE -> listOf(context.appString(R.string.pin_change_saved_deleted))
}

fun pinChangeMessageText(context: Context, message: PinChangeMessage): String = when (message) {
    PinChangeMessage.NewPinFormat -> context.appString(R.string.pin_change_new_format)
    PinChangeMessage.CurrentPinLength -> context.appString(R.string.pin_change_current_length)
    PinChangeMessage.NewPinSameAsCurrent -> context.appString(R.string.pin_change_same)
    is PinChangeMessage.WrongPin -> context.appString(R.string.pin_change_wrong, message.remaining)
    PinChangeMessage.Blocked -> context.appString(R.string.pin_change_blocked)
    PinChangeMessage.AnotherPinBlocked -> context.appString(R.string.pin_change_blocked_other)
    is PinChangeMessage.DifferentPin -> context.appString(R.string.pin_change_different, message.remaining)
    is PinChangeMessage.Refused -> context.appString(R.string.pin_change_refused, "%04X".format(message.status))
    PinChangeMessage.Interrupted -> context.appString(R.string.pin_change_interrupted)
    PinChangeMessage.RunAgain -> context.appString(R.string.pin_change_incomplete)
    PinChangeMessage.SigningUsesCurrentPin -> context.appString(R.string.pin_change_still_current)
    PinChangeMessage.SigningMayUseNewPin -> context.appString(R.string.pin_change_main_unknown)
}

@Composable
fun pinChangeStepText(step: PinChangeStep): String {
    val context = LocalContext.current
    return when (step) {
        PinChangeStep.CheckingCard -> context.appString(R.string.pin_change_step_card)
        PinChangeStep.CheckingCurrentPin -> context.appString(R.string.pin_change_step_current)
        is PinChangeStep.Changing -> context.appString(R.string.pin_change_step_changing, CardPinReference.CHANGE_ORDER.indexOf(step.reference) + 1)
        PinChangeStep.Done -> context.appString(R.string.pin_change_done)
    }
}
