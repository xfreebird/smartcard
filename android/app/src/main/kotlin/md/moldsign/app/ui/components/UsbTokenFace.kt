package md.moldsign.app.ui.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CalendarToday
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material3.Icon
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
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import md.moldsign.app.R
import md.moldsign.app.ui.theme.Tokens

private val TokenSecondary = Color(0xFFC5DAFF)
private val TokenMint = Color(0xFF65EDBE)

/** One reader page for the physical token. The numbers below are relative to a 400 dp face. */
@Composable
fun UsbTokenFace(card: IdentityCardContent, modifier: Modifier = Modifier) {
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
            Row(Modifier.fillMaxWidth().height(unit * 60), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(unit * 2)) {
                    Text(brand.maker, style = secondary.copy(fontSize = font(12), letterSpacing = font(2),
                        fontWeight = FontWeight.Bold), maxLines = 1)
                    Text(brand.product, style = TextStyle(color = Color.White, fontWeight = FontWeight.Bold),
                        autoSize = TextAutoSize.StepBased(font(19), font(26)), maxLines = 1)
                }
                val art = painterResource(brand.artwork)
                Image(art, contentDescription = null,
                    modifier = Modifier.padding(end = unit * 4).width(unit * 148)
                        .aspectRatio(art.intrinsicSize.width / art.intrinsicSize.height).rotate(-10f))
            }
            Column(Modifier.fillMaxWidth().weight(1f), verticalArrangement = Arrangement.Center) {
                if (card.hasIdentity) {
                    Text(card.holder, maxLines = 2, overflow = TextOverflow.Ellipsis,
                        style = TextStyle(color = Color.White, fontWeight = FontWeight.Bold),
                        autoSize = TextAutoSize.StepBased(font(17), font(24)))
                    Spacer(Modifier.height(unit * 5))
                    Row(horizontalArrangement = Arrangement.spacedBy(unit * 6), verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.card_issuer), style = secondary, maxLines = 1)
                        Text(card.issuer, style = secondary.copy(color = Color.White, fontWeight = FontWeight.Medium),
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                } else {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(unit * 10)) {
                        Text(stringResource(R.string.token_signing_certificates), modifier = Modifier.weight(1f, fill = false),
                            style = TextStyle(color = Color.White, fontWeight = FontWeight.Bold),
                            autoSize = TextAutoSize.StepBased(font(16), font(21)), maxLines = 2)
                        Box(Modifier.size(unit * 26).background(Color.White.copy(alpha = 0.17f), CircleShape),
                            contentAlignment = Alignment.Center) {
                            Text(card.tokenCertificateCount.toString(), style = TextStyle(color = Color.White,
                                fontWeight = FontWeight.Bold, fontSize = font(15)), maxLines = 1)
                        }
                    }
                }
            }
            Spacer(Modifier.fillMaxWidth().height(1.dp).background(Color.White.copy(alpha = 0.22f)))
            Spacer(Modifier.height(unit * 16))
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                if (card.hasIdentity) {
                    val status = stringResource(if (card.tokenBusy) R.string.step_signing else R.string.card_ready_to_sign)
                    val readyStyle = secondary.copy(color = Color.White, fontWeight = FontWeight.SemiBold)
                    val expiry = "${stringResource(R.string.cert_label_valid_until)} ${card.validUntil}"
                    val measure = rememberTextMeasurer()
                    val fullWidth = measure.measure(status, readyStyle).size.width + measure.measure(expiry, secondary).size.width
                    // Prefer the full localized label. On a narrow face use a calendar and the entire date.
                    val fullLabel = fullWidth <= with(density) { (unit * 330).roundToPx() }
                    Box(Modifier.size(unit * 9).background(if (card.tokenBusy) Color(0xFFFFD16B) else TokenMint, CircleShape))
                    Spacer(Modifier.width(unit * 8))
                    Text(status, modifier = Modifier.weight(1f), style = readyStyle,
                        maxLines = 1, autoSize = TextAutoSize.StepBased(font(10), font(14)))
                    Spacer(Modifier.width(unit * 6))
                    if (!fullLabel) {
                        Icon(Icons.Outlined.CalendarToday, null, modifier = Modifier.size(unit * 14), tint = TokenSecondary)
                        Spacer(Modifier.width(unit * 5))
                    }
                    Text(if (fullLabel) expiry else card.validUntil, style = secondary, maxLines = 1, softWrap = false)
                } else {
                    Icon(Icons.Outlined.Usb, null, modifier = Modifier.size(unit * 17), tint = Color.White)
                    Spacer(Modifier.width(unit * 6))
                    Text(card.readerName, style = secondary.copy(color = Color.White, fontWeight = FontWeight.Medium),
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}
