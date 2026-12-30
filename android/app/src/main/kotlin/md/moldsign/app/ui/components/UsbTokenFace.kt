package md.moldsign.app.ui.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import md.moldsign.app.R
import md.moldsign.app.ui.theme.Tokens

private val TokenSecondary = Color(0xFFC5DAFF)
private val TokenMint = Color(0xFF65EDBE)

/** One reader page for the physical token. The numbers below are relative to a 400 dp face. */
@Composable
fun UsbTokenFace(card: IdentityCardContent, modifier: Modifier = Modifier, reserveOptions: Boolean = false) {
    val brand = requireNotNull(card.tokenBrand)
    BoxWithConstraints(
        Modifier.testTag("signing.token.face").then(modifier)
            .fillMaxWidth().aspectRatio(Tokens.IdCardRatio)
            .shadow(5.dp, IdCardShape, clip = false)
            .clip(IdCardShape)
            .border(1.dp, Color.White.copy(alpha = 0.18f), IdCardShape)
            .drawWithCache {
                val blue = Brush.linearGradient(
                    listOf(Color(0xFF142751), Color(0xFF1A4198), Color(0xFF245CD3)),
                    Offset(0f, size.height), Offset(size.width, 0f),
                )
                val center = Offset(size.width * 0.89f, size.height * 0.13f)
                val rings = Brush.linearGradient(
                    listOf(Color.Transparent, Color.White.copy(alpha = 0.14f)),
                    Offset(size.width / 2, size.height / 2), Offset(size.width, 0f),
                )
                val scale = size.width / 400f
                val stroke = Stroke(0.7f * scale)
                onDrawBehind {
                    drawRect(blue)
                    repeat(17) { drawCircle(rings, (42 + 9 * it) * scale, center, style = stroke) }
                }
            }
            .semantics { contentDescription = card.description },
    ) {
        val unit = maxWidth / 400
        val density = LocalDensity.current
        fun font(value: Int) = with(density) { (unit * value).toSp() }
        val secondary = TextStyle(color = TokenSecondary, fontSize = font(14))
        Column(Modifier.fillMaxSize().padding(horizontal = unit * 22, vertical = unit * 21)) {
            Row(Modifier.fillMaxWidth().padding(end = if (reserveOptions) 44.dp else 0.dp).height(unit * 60), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(unit * 2)) {
                    Text(brand.maker, style = secondary.copy(fontSize = font(12), letterSpacing = font(2),
                        fontWeight = FontWeight.Bold), maxLines = 1)
                    Text(brand.product, modifier = Modifier.testTag("token.product"), style = TextStyle(color = Color.White, fontWeight = FontWeight.Bold),
                        autoSize = TextAutoSize.StepBased(font(15), font(24)), maxLines = 1)
                }
                // The picture is tilted past its own frame.
                Spacer(Modifier.width(unit * 18))
                val art = painterResource(brand.artwork)
                Image(art, contentDescription = null,
                    modifier = Modifier.padding(end = unit * 4).width(unit * (if (reserveOptions) 108 else 140)).testTag("token.artwork")
                        .aspectRatio(art.intrinsicSize.width / art.intrinsicSize.height).rotate(-10f))
            }
            Column(Modifier.fillMaxWidth().weight(1f), verticalArrangement = Arrangement.Center) {
                if (card.hasIdentity) {
                    Text(card.holder, modifier = Modifier.testTag("token.holder"), maxLines = 2, overflow = TextOverflow.Ellipsis,
                        style = TextStyle(color = Color.White, fontWeight = FontWeight.Bold),
                        autoSize = TextAutoSize.StepBased(font(17), font(if (card.tokenOrganization != null) 20 else 24)))
                    card.tokenOrganization?.let { organization ->
                        Spacer(Modifier.height(unit * 2))
                        Text(organization, modifier = Modifier.testTag("token.organization"),
                            style = secondary.copy(color = Color.White, fontWeight = FontWeight.Medium),
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Spacer(Modifier.height(unit * 5))
                    Row(horizontalArrangement = Arrangement.spacedBy(unit * 6), verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.card_issuer), style = secondary, maxLines = 1)
                        Text(card.issuer, modifier = Modifier.testTag("token.issuer"),
                            style = secondary.copy(color = Color.White, fontWeight = FontWeight.Medium),
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                } else {
                    Text(stringResource(R.string.token_certificate_summary, card.tokenCertificateCount),
                        modifier = Modifier.testTag("token.certificateSummary"),
                        style = TextStyle(color = Color.White, fontWeight = FontWeight.Bold),
                        autoSize = TextAutoSize.StepBased(font(16), font(21)), maxLines = 2)
                }
            }
            Spacer(Modifier.fillMaxWidth().height(1.dp).background(Color.White.copy(alpha = 0.22f)))
            Spacer(Modifier.height(unit * 16))
            Row(Modifier.fillMaxWidth().testTag("token.statusPanel"), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(unit * 12)) {
                if (card.hasIdentity) {
                    val status = stringResource(if (card.tokenBusy) R.string.step_signing else R.string.card_ready_to_sign)
                    val readyStyle = secondary.copy(color = Color.White, fontWeight = FontWeight.SemiBold)
                    Row(Modifier.weight(1f).testTag("token.status").semantics(mergeDescendants = true) {},
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(unit * 8)) {
                        Box(Modifier.size(unit * 9).testTag("token.status.dot").clearAndSetSemantics {}
                            .background(if (card.tokenBusy) Color(0xFFFFD16B) else TokenMint, CircleShape))
                        Text(status, modifier = Modifier.weight(1f).testTag("token.status.label"), style = readyStyle,
                            maxLines = 2, autoSize = TextAutoSize.StepBased(font(10), font(14)))
                    }
                    Column(Modifier.testTag("token.expiry"), horizontalAlignment = Alignment.End) {
                        Text(stringResource(R.string.cert_label_valid_until), style = secondary.copy(fontSize = font(10)), maxLines = 1)
                        Text(card.validUntil, modifier = Modifier.testTag("token.expiry.value"),
                            style = secondary.copy(color = Color.White, fontWeight = FontWeight.Medium), maxLines = 1, softWrap = false)
                    }
                } else {
                    Icon(Icons.Outlined.Usb, null, modifier = Modifier.size(unit * 17), tint = Color.White)
                    Text(card.readerName, modifier = Modifier.weight(1f).testTag("token.deviceName"),
                        style = secondary.copy(color = Color.White, fontWeight = FontWeight.Medium),
                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

/** A full-sized touch target stays outside the face's combined identity semantics. */
@Composable
internal fun TokenOptionsButton(enabled: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    IconButton(onClick = onClick, enabled = enabled,
        modifier = modifier.size(48.dp).testTag("sign.cardOptions"),
        colors = IconButtonDefaults.iconButtonColors(contentColor = Color.White,
            disabledContentColor = Color.White.copy(alpha = .45f))) {
        Box(Modifier.size(32.dp).background(Color(0xFF142751).copy(alpha = if (enabled) .65f else .35f), CircleShape)
            .border(1.dp, Color.White.copy(alpha = .28f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(Icons.Outlined.MoreHoriz, stringResource(R.string.token_options), Modifier.size(20.dp))
        }
    }
}
