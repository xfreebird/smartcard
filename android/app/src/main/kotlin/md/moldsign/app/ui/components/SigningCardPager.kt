package md.moldsign.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PageSize
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import kotlinx.coroutines.flow.drop
import md.moldsign.app.R
import kotlin.math.abs

/** A narrow preview on phones, with room for direct previous/next controls on tablets. */
@Composable
internal fun SigningCardPager(
    keys: List<String>,
    labels: List<String>,
    selectedIndex: Int,
    enabled: Boolean,
    onChoose: (Int) -> Unit,
    /** Stands at the end of the dots row, which keeps its height without dots or an action. */
    action: @Composable () -> Unit = {},
    page: @Composable (index: Int, selected: Boolean) -> Unit,
) = key(keys) {
    val pager = rememberPagerState(initialPage = selectedIndex, pageCount = { keys.size })
    val selectedNow by rememberUpdatedState(selectedIndex)
    val choose by rememberUpdatedState(onChoose)
    val canChoose by rememberUpdatedState(enabled)
    // Commit once the swipe settles. An interrupted drag must never select a card.
    LaunchedEffect(pager) {
        snapshotFlow { pager.settledPage }.drop(1).collect { index ->
            if (canChoose && index != selectedNow) choose(index)
        }
    }
    LaunchedEffect(selectedIndex) {
        if (pager.currentPage != selectedIndex) pager.animateScrollToPage(selectedIndex)
    }

    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        BoxWithConstraints(Modifier.fillMaxWidth().onPreviewKeyEvent { event ->
            val step = when (event.key) {
                Key.DirectionLeft -> -1
                Key.DirectionRight -> 1
                else -> 0
            }
            if (enabled && event.type == KeyEventType.KeyDown && step != 0 && selectedIndex + step in keys.indices) {
                onChoose(selectedIndex + step)
                true
            } else false
        }, contentAlignment = Alignment.Center) {
            val multi = keys.size > 1
            // A second card must not resize the first one.
            val arrows = maxWidth >= 480.dp
            val padding = if (arrows) 68.dp else 26.dp
            val width = min(410.dp, (maxWidth - padding * 2).coerceAtLeast(1.dp))
            HorizontalPager(
                state = pager, pageSize = PageSize.Fixed(width),
                contentPadding = PaddingValues(horizontal = (maxWidth - width) / 2, vertical = 6.dp),
                pageSpacing = if (arrows) 10.dp else 4.dp, key = { keys[it] },
                userScrollEnabled = enabled && multi,
                modifier = Modifier.fillMaxWidth().testTag("sign.cardPager"),
            ) { index ->
                Box(Modifier.fillMaxWidth().graphicsLayer {
                    val distance = abs(pager.currentPage - index + pager.currentPageOffsetFraction).coerceIn(0f, 1f)
                    alpha = 1f - distance * .55f
                    scaleY = 1f - distance * .14f
                }.padding(horizontal = 5.dp), contentAlignment = Alignment.Center) {
                    page(index, index == selectedIndex)
                }
            }
            if (arrows && multi) {
                for (next in listOf(false, true)) {
                    val target = selectedIndex + if (next) 1 else -1
                    if (target !in keys.indices) continue
                    IconButton(onClick = { onChoose(target) }, enabled = enabled,
                        modifier = Modifier.align(if (next) Alignment.CenterEnd else Alignment.CenterStart)
                            .testTag(if (next) "sign.nextCard" else "sign.previousCard")) {
                        Surface(shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerLowest,
                            shadowElevation = 3.dp) {
                            Icon(if (next) Icons.AutoMirrored.Outlined.KeyboardArrowRight else Icons.AutoMirrored.Outlined.KeyboardArrowLeft,
                                stringResource(if (next) R.string.action_next_card else R.string.action_previous_card),
                                Modifier.size(36.dp).padding(7.dp))
                        }
                    }
                }
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().height(48.dp).testTag("sign.cardDots")) {
            Box(Modifier.align(Alignment.CenterEnd)) { action() }
            // Centred under the card, unless the dots need that room beside the action.
            if (keys.size > 1) Row(Modifier.fillMaxSize().padding(end = 48.dp,
                start = (maxWidth - 48.dp - 44.dp * minOf(keys.size, 5)).coerceIn(0.dp, 48.dp)),
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                // Keep the pagination usable on narrow displays even with a long saved-card list.
                val start = (selectedIndex - 2).coerceIn(0, (keys.size - 5).coerceAtLeast(0))
                for (index in start until minOf(keys.size, start + 5)) {
                    Box(Modifier.size(44.dp).testTag("sign.card.$index")
                        .clickable(enabled = enabled, role = Role.Button) { onChoose(index) }
                        .semantics {
                            contentDescription = labels[index]
                            selected = index == selectedIndex
                        }, contentAlignment = Alignment.Center) {
                        val current = index == selectedIndex
                        Box(Modifier.size(if (current) 9.dp else 7.dp).background(
                            if (current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = .3f),
                            CircleShape))
                    }
                }
            }
        }
    }
}
