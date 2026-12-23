// 시트 안의 조각(「A 둘레」, #1174): 묶음과 줄 · 안내 글 · 접힌 줄 · 경고 · 결과 · 입력칸 · 라디오 · 지문. 틀은 SheetFrame.kt 에 있다.
// 치수는 웹 `styles.css` 「시트」의 폰 값이고 iOS `SheetKit.swift` 와 짝이다. 큰 글자(150% 이상)에서는 옆에 있던 것을 아래로 내린다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.error
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.offset
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.HandeTextButton
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.PickMark
import com.seoyoon_family.hande.ui.theme.SeatDot
import com.seoyoon_family.hande.ui.theme.dashedBorder
import com.seoyoon_family.hande.ui.theme.handeChoosable

// ---- 묶음과 줄 ----

/** 제목이 붙은 묶음(설정의 「이름」 · 「화면」 · 「기기」 · 「정보」). */
@Composable
internal fun SheetSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            title, Modifier.semantics { heading() }, color = LocalHandeColors.current.text2, fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.Bold,
        )
        content()
    }
}

/**
 * 묶음 카드: 여러 줄을 한 칸에 담고 줄 사이에만 선을 긋는다. 줄은 저마다 제 위에 선을 긋고([sheetRule]), 첫 줄의 선은 카드가 밀어 올려 잘라 낸다.
 * 그래서 조건에 따라 줄이 빠져도 선이 남거나 모자라지 않는다.
 */
@Composable
internal fun SheetCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radius)
    Column(
        Modifier.fillMaxWidth().clip(shape).background(colors.group).border(colors.lineWidth, colors.paneEdge, shape).then(modifier)
            .padding(horizontal = 16.dp).raised(colors.lineWidth),
        content = content,
    )
}

/** [by] 만큼 밀어 올리고 그만큼 낮게 놓인다. */
private fun Modifier.raised(by: Dp): Modifier = layout { measurable, constraints ->
    val up = by.roundToPx()
    val placeable = measurable.measure(constraints.offset(vertical = up))
    layout(placeable.width, (placeable.height - up).coerceAtLeast(0)) { placeable.place(0, -up) }
}

/** 묶음 카드 속 줄의 위쪽 선. */
internal fun Modifier.sheetRule(colors: HandeColors): Modifier = drawBehind { drawRect(colors.sheetLine, size = Size(size.width, colors.lineWidth.toPx())) }

/** 카드 속 한 줄: 왼쪽에 말, 오른쪽 끝에 단추나 표지. */
@Composable
internal fun SheetRow(modifier: Modifier = Modifier, end: (@Composable () -> Unit)? = null, main: @Composable () -> Unit) {
    val frame = Modifier.fillMaxWidth().sheetRule(LocalHandeColors.current).then(modifier).heightIn(min = 48.dp)
    if (end != null && bigText()) {
        Column(frame, verticalArrangement = Arrangement.Center) {
            Box(Modifier.padding(vertical = 8.dp)) { main() }
            end()
        }
    } else {
        Row(frame, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f).padding(vertical = 8.dp)) { main() }
            end?.invoke()
        }
    }
}

/** 줄 끝의 글자 단추. 말 아래로 내려오는 큰 글자에서는 안쪽 여백만큼 당겨 위의 말과 왼쪽 끝을 맞춘다. [label] = 무엇을 하는지까지 읽어 줄 이름. */
@Composable
internal fun RowButton(text: String, label: String, danger: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    HandeTextButton(
        text, Modifier.outset(start = if (bigText()) 10.dp else 0.dp, end = 0.dp), if (danger) colors.warnText else colors.agentText, enabled, insetX = 10.dp,
        label = label, onClick = onClick,
    )
}

/** 줄의 말: 이름 아래에 설명([sub]), 이름 옆에 이어 쓰는 고정폭 글([code] — 기기 이름 · 서버 주소). */
@Composable
internal fun SheetWords(title: String, sub: String? = null, code: String? = null) {
    val colors = LocalHandeColors.current
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(
            if (code == null) AnnotatedString(title) else withCode(AnnotatedString(title), code), color = colors.text, fontSize = 16.sp, lineHeight = 23.sp,
        )
        if (sub != null) Text(sub, color = colors.text2, fontSize = 14.sp, lineHeight = 20.sp)
    }
}

/** 글 뒤에 한 칸 띄고 고정폭 13 으로 이어 쓴다. */
internal fun withCode(text: AnnotatedString, code: String): AnnotatedString = buildAnnotatedString {
    append(text)
    append(" ")
    withStyle(SpanStyle(fontSize = 13.sp, fontFamily = FontFamily.Monospace)) { append(code) }
}

/** 글 속의 [word] 하나만 굵게. */
internal fun strong(text: String, word: String): AnnotatedString = buildAnnotatedString {
    append(text)
    val at = text.indexOf(word)
    if (at >= 0) addStyle(SpanStyle(fontWeight = FontWeight.Bold), at, at + word.length)
}

/** 누구인지: 점(사람 · 에이전트)과 이름. 점은 보기만 하는 표지라, 화면 읽기에는 에이전트라고 말로 알린다. */
@Composable
internal fun SheetWho(agent: Boolean, name: String) {
    val label = if (agent) "$name, ${Strings.agentBadge}" else name
    Row(
        Modifier.clearAndSetSemantics { contentDescription = label },
        horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        SeatDot(agent, size = 9.dp)
        Text(name, color = LocalHandeColors.current.text, fontSize = 16.sp, lineHeight = 23.sp, fontWeight = FontWeight.SemiBold)
    }
}

internal enum class PillLook { LINE, DASHED, FILLED }

/** 작은 표지: 「이 기기」(선) · 「폐기됨」(점선) · 「승인 담당」(채움). */
@Composable
internal fun SheetPill(text: String, look: PillLook) {
    val colors = LocalHandeColors.current
    val filled = look == PillLook.FILLED
    val edge = when (look) {
        PillLook.LINE -> Modifier.border(colors.lineWidth, colors.lineStrong, CircleShape)
        PillLook.DASHED -> Modifier.dashedBorder(colors.lineWidth, colors.lineStrong, CircleShape)
        PillLook.FILLED -> Modifier.background(colors.text, CircleShape)
    }
    Box(edge.heightIn(min = 22.dp).padding(horizontal = 8.dp, vertical = 2.dp), contentAlignment = Alignment.Center) {
        Text(
            text, color = if (filled) colors.surfaceRaised else colors.text2, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold,
            maxLines = 1, softWrap = false,
        )
    }
}

// ---- 글 ----

/** 안내 글 15. 묶음 카드 아래에 붙는 것([small])은 14. */
@Composable
internal fun SheetHint(text: AnnotatedString, small: Boolean = false) =
    Text(text, color = LocalHandeColors.current.text2, fontSize = if (small) 14.sp else 15.sp, lineHeight = if (small) 22.sp else 24.sp)

@Composable
internal fun SheetHint(text: String, small: Boolean = false) = SheetHint(AnnotatedString(text), small)

/** 접힌 줄: 지문 · 운영자용 정보. 누르면 제자리에서 펼친다. */
@Composable
internal fun SheetFold(title: String, content: @Composable ColumnScope.() -> Unit) {
    var open by rememberSaveable { mutableStateOf(false) }
    Column {
        Disclosure(title, open) { open = !open }
        if (open) Column(Modifier.padding(start = 22.dp, bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
    }
}

/** 점을 찍은 목록. */
@Composable
internal fun SheetBullets(items: List<String>) {
    val colors = LocalHandeColors.current
    Column {
        for (item in items) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.padding(top = 10.dp).size(5.dp).background(colors.text2, CircleShape))
                Text(item, Modifier.weight(1f), color = colors.text, fontSize = 16.sp, lineHeight = 26.sp)
            }
        }
    }
}

/** 늘 보이는 경고. 닫는 단추가 없다. */
@Composable
internal fun WarnBox(text: AnnotatedString, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusM)
    Row(
        modifier.fillMaxWidth().clip(shape).background(colors.warnSoft).border(colors.warnLineWidth, colors.warn, shape).padding(horizontal = 14.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        HandeLineIcon(HandeLine.ALERT, Modifier.padding(top = 1.dp), color = colors.warnText)
        Text(text, Modifier.weight(1f), color = colors.text, fontSize = 15.sp, lineHeight = 23.sp)
    }
}

/** 시트에서 하려던 일이 안 된 까닭: 위험 면과 선. */
@Composable
internal fun SheetFailure(text: String) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radius)
    Text(
        text,
        Modifier.fillMaxWidth().clip(shape).background(colors.warnSoft).border(colors.warnLineWidth, colors.warn, shape).padding(horizontal = 16.dp, vertical = 12.dp),
        color = colors.text, fontSize = 15.sp, lineHeight = 22.sp,
    )
}

/** 본문 대신 가운데에 서는 글: 새 기기를 승인하거나 거절한 뒤. */
@Composable
internal fun SheetState(title: String, text: String) {
    val colors = LocalHandeColors.current
    Column(
        Modifier.fillMaxWidth().padding(top = 20.dp, bottom = 28.dp).semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(6.dp), horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(title, color = colors.text, fontSize = 16.sp, lineHeight = 23.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(text, color = colors.text2, fontSize = 15.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
    }
}

// ---- 입력과 단추 ----

/**
 * 이름표 · 입력칸 · 안내 한 벌. 고칠 것이 있으면([failed]) 테두리가 위험 선이 된다. 까닭은 시트에서는 단추 줄에 쓰고, [explain] 이면 칸 바로 밑에 느낌표와 함께 쓴다.
 * [mono] = 주소 · 기기 이름처럼 글자를 하나씩 봐야 하는 값, [secure] = 점으로 가리는 값.
 */
@Composable
internal fun SheetField(
    label: String, value: String, placeholder: String, hint: String?, enabled: Boolean, failed: String?, explain: Boolean = false, mono: Boolean = false,
    secure: Boolean = false, keyboard: KeyboardType = KeyboardType.Text, onDone: () -> Unit, onValue: (String) -> Unit,
) {
    val colors = LocalHandeColors.current
    val interactions = remember { MutableInteractionSource() }
    val focused by interactions.collectIsFocusedAsState()
    val shape = RoundedCornerShape(Hande.radiusM)
    val face = if (mono) FieldText.copy(fontFamily = FontFamily.Monospace) else FieldText
    val style = face.copy(color = if (enabled) colors.text else colors.disabledFg)
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Text(
            label, Modifier.clearAndSetSemantics {}, color = colors.text, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold,
        )
        BasicTextField(
            value, onValue, Modifier.fillMaxWidth().semantics { contentDescription = label; if (failed != null) error(failed) }, enabled = enabled, textStyle = style,
            singleLine = true, interactionSource = interactions, cursorBrush = SolidColor(colors.accentText),
            visualTransformation = if (secure) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, keyboardType = if (secure) KeyboardType.Password else keyboard, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { onDone() }),
            decorationBox = { field ->
                val line = when {
                    failed != null -> Modifier.border(2.dp, colors.warn, shape)
                    focused -> Modifier.border(2.dp, colors.focus, shape)
                    !enabled -> Modifier.dashedBorder(colors.lineWidth, colors.lineStrong, shape)
                    else -> Modifier.border(colors.lineWidth, colors.lineStrong, shape)
                }
                Box(
                    Modifier.background(colors.fieldBg, shape).then(line).heightIn(min = 50.dp).padding(horizontal = 16.dp, vertical = 10.dp),
                    contentAlignment = Alignment.CenterStart,
                ) {
                    if (value.isEmpty()) Text(placeholder, color = colors.text2, style = face, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    field()
                }
            },
        )
        if (failed != null && explain) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                HandeLineIcon(HandeLine.ALERT, Modifier.padding(top = 1.dp), size = 18.dp, color = colors.warnText)
                Text(failed, Modifier.weight(1f), color = colors.warnText, fontSize = 15.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        if (hint != null) SheetHint(hint, small = true)
    }
}

/** 단추 둘을 [left] : [right] 의 폭으로 나란히. 큰 글자에서는 위아래로 놓는다. */
@Composable
internal fun ButtonPair(left: Float = 1f, right: Float = 1f, first: @Composable (Modifier) -> Unit, second: @Composable (Modifier) -> Unit) {
    if (bigText()) {
        first(Modifier.fillMaxWidth())
        second(Modifier.fillMaxWidth())
    } else {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            first(Modifier.weight(left))
            second(Modifier.weight(right))
        }
    }
}

// ---- 하나만 고르기 ----

/** 고를 것 [count] 개를 한 줄에 놓는다(테마 · ↑/↓ 키 이동). 큰 글자에서는 두 줄로 — 한 줄에 두면 이름이 잘린다. */
@Composable
internal fun RadioGrid(count: Int, label: String, rowGap: Dp = 0.dp, cell: @Composable (index: Int, place: Modifier) -> Unit) {
    val wide = if (bigText()) 2 else count
    Column(Modifier.selectableGroup().semantics { contentDescription = label }, verticalArrangement = Arrangement.spacedBy(rowGap)) {
        for (row in (0 until count).chunked(wide)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { for (i in row) cell(i, Modifier.weight(1f)) }
        }
    }
}

/** 라디오와 이름. 옆에 다 안 들어가면 이름이 아래로 내려간다. */
@Composable
internal fun RadioLabel(text: String, picked: Boolean) {
    val colors = LocalHandeColors.current
    Layout(
        content = {
            PickMark(round = true, picked, side = 18.sp, paper = colors.surfaceRaised)
            Text(
                text, color = colors.text, fontSize = 16.sp, lineHeight = 23.sp, fontWeight = if (picked) FontWeight.Bold else FontWeight.Normal, maxLines = 1,
                softWrap = false,
            )
        },
    ) { (mark, name), constraints ->
        val dot = mark.measure(Constraints())
        val word = name.measure(Constraints(maxWidth = constraints.maxWidth))
        val across = dot.width + 5.dp.roundToPx() + word.width
        if (across <= constraints.maxWidth) {
            val high = maxOf(dot.height, word.height)
            layout(across, high) {
                dot.place(0, (high - dot.height) / 2)
                word.place(across - word.width, (high - word.height) / 2)
            }
        } else {
            val broad = maxOf(dot.width, word.width)
            val below = dot.height + 2.dp.roundToPx()
            layout(broad, below + word.height) {
                dot.place((broad - dot.width) / 2, 0)
                word.place((broad - word.width) / 2, below)
            }
        }
    }
}

// ---- 지문 ----

/**
 * 지문 여덟 줄: 번호와 고정폭 값. 등록 화면은 읽기만 하고, 승인 시트는 [ticked] 를 주어 줄 전체를 눌러 표시한다(두 화면의 번호가 같다).
 * 누르는 면은 내용보다 8 바깥에 서서 번호와 체크 칸에 닿지 않는다.
 */
@Composable
internal fun FingerprintList(
    rows: List<String>, label: String, modifier: Modifier = Modifier, ticked: Set<Int>? = null, enabled: Boolean = true, onToggle: (Int) -> Unit = {},
) {
    val colors = LocalHandeColors.current
    SheetCard(Modifier.semantics { contentDescription = label }.then(modifier)) {
        rows.forEachIndexed { index, value ->
            val on = ticked?.contains(index)
            val words = Strings.fingerprintRowLabel(index + 1, value, on)
            val act = if (on == null) {
                Modifier.clearAndSetSemantics { contentDescription = words }
            } else {
                Modifier
                    .outset(8.dp)
                    .handeChoosable(colors, RoundedCornerShape(6.dp), on, one = false, enabled) { onToggle(index) }
                    .clearAndSetSemantics { contentDescription = words }
                    .padding(horizontal = 8.dp)
            }
            Row(
                Modifier.fillMaxWidth().sheetRule(colors).then(act).heightIn(min = if (on == null) 36.dp else 44.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("${index + 1}", Modifier.widthIn(min = 14.dp), color = colors.text2, style = Numbers)
                Text(value, Modifier.weight(1f), color = colors.text, style = Fingerprint, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (on != null) PickMark(round = false, on, off = !enabled && !on, side = 24.sp)
            }
        }
    }
}

private val Numbers = TextStyle(fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum")
private val Fingerprint = TextStyle(fontSize = 17.sp, lineHeight = 23.sp, fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Monospace)
