package md.moldsign.app.presentation

import android.content.Context
import md.moldsign.app.R
import md.moldsign.app.application.TokenPinChangeAvailability
import md.moldsign.app.application.TokenPinChangeEnd
import md.moldsign.core.TokenPinChangeResultKind
import md.moldsign.core.TokenPinChangeStep
import md.moldsign.core.TokenPinChangeStop
import md.moldsign.core.TokenPinInputIssue
import md.moldsign.core.TokenPinRetries

/** Why "Change PIN" is off, or null when it can be used. */
fun tokenPinReason(availability: TokenPinChangeAvailability): Int? = when (availability) {
    TokenPinChangeAvailability.Available -> null
    TokenPinChangeAvailability.SignaturePin -> R.string.token_change_signature_reason
    TokenPinChangeAvailability.NotConnected -> R.string.token_change_connect
    TokenPinChangeAvailability.Unsupported -> R.string.token_change_unavailable
}

/** The public counter in words; null when the token gave none. */
fun tokenAttemptsText(context: Context, retries: TokenPinRetries): String? {
    val left = retries.value
    val limit = retries.maximum
    return when {
        retries.hasExactRemaining && left != null -> context.appString(R.string.token_attempts_left, left)
        limit != null -> context.appString(R.string.token_attempts_limit, limit)
        else -> null
    }
}

/** Another wrong PIN could block the token: the core refuses this too. */
val TokenPinRetries.tooFewToChange: Boolean get() = hasExactRemaining && ((value ?: 0) < 2 || low)

fun tokenPinStep(step: TokenPinChangeStep?): Int = when (step) {
    null, TokenPinChangeStep.CHECKING_CARD -> R.string.token_step_card
    TokenPinChangeStep.READING_STATUS -> R.string.token_step_status
    TokenPinChangeStep.CHANGING, TokenPinChangeStep.DONE -> R.string.token_step_changing
}

/** What the sheet says at the end, most important first. */
fun tokenPinEndLines(context: Context, end: TokenPinChangeEnd): List<String> {
    fun text(id: Int, vararg args: Any) = context.appString(id, *args)
    return when (end) {
        is TokenPinChangeEnd.Finished -> buildList {
            val left = end.result.remaining
            when (end.result.kind) {
                TokenPinChangeResultKind.CHANGED -> add(text(R.string.pin_change_done))
                TokenPinChangeResultKind.CHANGED_POSTCHECK_UNAVAILABLE -> {
                    add(text(R.string.pin_change_done)); add(text(R.string.token_changed_postcheck))
                }
                TokenPinChangeResultKind.WRONG_CURRENT -> {
                    add(text(R.string.token_change_wrong)); if (left != null) add(text(R.string.token_attempts_left, left))
                }
                TokenPinChangeResultKind.BLOCKED -> add(text(R.string.token_change_blocked))
                TokenPinChangeResultKind.POLICY_REFUSED_UNCHANGED -> add(text(R.string.token_change_refused))
                TokenPinChangeResultKind.STOPPED_BEFORE_CHANGE -> add(text(R.string.token_change_stopped))
                TokenPinChangeResultKind.AUTHENTICATION_UNKNOWN, TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN ->
                    add(text(R.string.token_change_unknown))
                TokenPinChangeResultKind.NOT_STARTED, TokenPinChangeResultKind.CANCELLED_BEFORE_SECRET ->
                    add(text(R.string.token_change_nothing_sent))
            }
            if (end.savedRemoved) add(text(R.string.token_changed_saved_removed))
        }
        is TokenPinChangeEnd.Stopped -> when (val reason = end.reason) {
            is TokenPinChangeStop.Input -> listOf(text(tokenPinIssue(reason.issue)))
            is TokenPinChangeStop.RetryBudgetUnsafe -> listOf(text(R.string.token_attempts_too_few), text(R.string.token_change_nothing_sent))
            TokenPinChangeStop.StatusUnknown -> listOf(text(R.string.token_change_status_unknown), text(R.string.token_change_nothing_sent))
            TokenPinChangeStop.CardChanged -> listOf(text(R.string.token_change_other_token), text(R.string.token_change_nothing_sent))
            else -> listOf(text(R.string.token_change_unavailable), text(R.string.token_change_nothing_sent))
        }
        TokenPinChangeEnd.SavedPinNotRemoved -> listOf(text(R.string.token_change_saved_not_removed), text(R.string.token_change_nothing_sent))
        TokenPinChangeEnd.Cancelled -> listOf(text(R.string.token_change_nothing_sent))
        is TokenPinChangeEnd.Failed -> listOf(errorText(context, end.error), text(R.string.token_change_nothing_sent)).filter { it.isNotEmpty() }
        TokenPinChangeEnd.Unavailable -> listOf(text(R.string.token_change_other_token), text(R.string.token_change_nothing_sent))
    }
}

private fun tokenPinIssue(issue: TokenPinInputIssue): Int = when (issue) {
    TokenPinInputIssue.CURRENT_FORMAT -> R.string.token_change_current_format
    TokenPinInputIssue.NEW_FORMAT -> R.string.pin_rule_length
    TokenPinInputIssue.CONFIRMATION_MISMATCH -> R.string.pin_change_mismatch
    TokenPinInputIssue.SAME_AS_CURRENT -> R.string.pin_change_same
    TokenPinInputIssue.INVALID_POLICY -> R.string.token_change_unavailable
}
