// 대화 칸 아래(「A 둘레」, #1174): 입력줄 · 답장 띠, 그리고 쓸 수 없는 방에서 그 자리에 오는 것(멈춘 방 · 초대를 기다리는 방 · 닫힌 방).
// 치수는 웹 styles.css 「입력줄」의 폰 값이다. 낮불에서 주황은 보내기와 답 쓰기에만 있다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.AgentChoicesMulti
import com.seoyoon_family.hande.core.ReplyQuote
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.HandeMenu
import com.seoyoon_family.hande.ui.theme.HandeMenuItem
import com.seoyoon_family.hande.ui.theme.HandeTool
import com.seoyoon_family.hande.ui.theme.HandeType
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.dashedBorder
import com.seoyoon_family.hande.ui.theme.handeClickable

private val FieldShape = RoundedCornerShape(23.dp)
internal val FieldText: TextStyle = HandeType.bubble.copy(lineHeight = 24.sp)

/**
 * 입력줄: 붙이기 · 입력칸(네 줄까지 자란다) · 보내기. [enabled] 가 거짓이면(#766 B 세션 확인 전) 글은 쓸 수 있고 붙이기와 보내기만 꺼진다.
 * [onAttach] 가 null 이면 첨부를 보낼 수 없는 화면이라 단추가 없다. [onTakePhoto] 가 있으면 단추가 메뉴(「사진 찍기」 · 「사진·파일 보내기」)를 연다(#947).
 * [fieldModifier] = 방 화면이 쥐는 포커스(#833).
 */
@Composable
internal fun Composer(
    value: TextFieldValue, onValue: (TextFieldValue) -> Unit, onSend: () -> Unit, onAttach: (() -> Unit)?, onTakePhoto: (() -> Unit)?, enabled: Boolean,
    fieldModifier: Modifier,
) {
    val colors = LocalHandeColors.current
    val canSend = enabled && value.text.isNotBlank()
    Row(Modifier.padding(10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
        if (onAttach != null) {
            var menu by remember { mutableStateOf(false) }
            Box {
                HandeTool(HandeLine.ATTACH, Strings.attachButton, color = colors.text2, enabled = enabled, side = 46.dp, icon = 22.dp) {
                    if (onTakePhoto != null) menu = true else onAttach()
                }
                if (onTakePhoto != null) {
                    HandeMenu(menu, onDismiss = { menu = false }) {
                        HandeMenuItem(Strings.takePhoto) {
                            menu = false
                            onTakePhoto()
                        }
                        HandeMenuItem(Strings.attachPickFile) {
                            menu = false
                            onAttach()
                        }
                    }
                }
            }
        }
        val interactions = remember { MutableInteractionSource() }
        val focused by interactions.collectIsFocusedAsState()
        BasicTextField(
            value, onValue, Modifier.weight(1f).then(fieldModifier), textStyle = FieldText.copy(color = colors.text), maxLines = 4,
            interactionSource = interactions, cursorBrush = SolidColor(colors.accentText),
            decorationBox = { field ->
                Box(
                    Modifier
                        .heightIn(min = 46.dp)
                        .background(colors.surface, FieldShape)
                        .border(if (focused) 2.dp else colors.lineWidth, if (focused) colors.focus else colors.lineStrong, FieldShape)
                        .padding(horizontal = 18.dp, vertical = 11.dp),
                    contentAlignment = Alignment.CenterStart,
                ) {
                    if (value.text.isEmpty()) Text(Strings.composerPlaceholder, color = colors.text2, style = FieldText)
                    field()
                }
            },
        )
        val line = if (canSend) Modifier.border(colors.lineWidth, colors.primaryLine, CircleShape) else Modifier.dashedBorder(colors.lineWidth, colors.lineStrong, CircleShape)
        Box(
            line
                .size(46.dp)
                .handeClickable(colors, CircleShape, fill = if (canSend) colors.primary else Color.Transparent, press = colors.primaryPress, enabled = canSend, onClick = onSend)
                .semantics { contentDescription = Strings.sendButton },
            contentAlignment = Alignment.Center,
        ) { HandeLineIcon(HandeLine.SEND, size = 22.dp, color = if (canSend) colors.onPrimary else colors.disabledFg) }
    }
}

/** 쓸 수 없는 방의 입력칸 자리: 점선 칸에 한 줄. */
@Composable
internal fun ComposerOff(text: String) {
    val colors = LocalHandeColors.current
    Box(
        Modifier
            .fillMaxWidth()
            .padding(10.dp)
            .dashedBorder(colors.lineWidth, colors.lineStrong, FieldShape)
            .heightIn(min = 46.dp)
            .padding(horizontal = 18.dp, vertical = 11.dp),
        contentAlignment = Alignment.CenterStart,
    ) { Text(text, color = colors.disabledFg, style = FieldText) }
}

/** 운영자가 닫은 방: 입력줄 대신 무슨 일인지와 할 일. */
@Composable
internal fun RoomClosedNote() {
    val colors = LocalHandeColors.current
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(Strings.roomClosedTitle, color = colors.text, fontSize = 16.sp, lineHeight = 24.sp, fontWeight = FontWeight.Bold)
        Text(Strings.roomClosedBody, color = colors.text2, fontSize = 15.sp, lineHeight = 25.sp)
    }
}

/**
 * #880 답할 글: 보낸 이 이름 · 릴레이 seq(없으면 null) · 원문(인용 요약은 보낼 때 `ReplyQuote.compose` 가 만든다).
 * #1039(§10.3): [askQuestion] = §10 직접 답변 질문의 「답 쓰기」 — 보낼 때 요약을 `[직접 답변] <질문>` 으로 싣는다(`AgentChoicesMulti.composeQuoted`). null = 보통 답장.
 */
internal data class ReplyTarget(val name: String, val seq: Long?, val original: String, val askQuestion: String? = null) {
    /** 보낼 본문: 앞에 `> 이름 #seq: 요약` + 빈 줄. 직접 답변 「답 쓰기」면 요약이 `[직접 답변] 질문`(공유 벡터 `quoteCompose`). */
    fun body(reply: String): String {
        val ask = askQuestion
        return if (ask != null && seq != null) {
            AgentChoicesMulti.composeQuoted(name, seq, AgentChoicesMulti.QuotedQuestion.Ask(ask), reply)
        } else {
            ReplyQuote.compose(name, seq, original, reply)
        }
    }
}

/** 입력줄 위의 답장 띠: 「하람✴️에게 답장」과 원문 요약 한 줄. 닫기는 답장만 거두고 쓰던 글은 그대로 둔다. */
@Composable
internal fun ReplyBanner(target: ReplyTarget, onCancel: () -> Unit) {
    val colors = LocalHandeColors.current
    val snippet = remember(target.original) { ReplyQuote.snippet(target.original) }
    Row(
        Modifier.fillMaxWidth().padding(start = 14.dp, top = 4.dp, end = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        HandeLineIcon(HandeLine.REPLY, size = 18.dp, color = colors.text2)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                Strings.replyingTo(target.name), color = colors.text, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(snippet, color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        HandeTool(HandeLine.CLOSE, Strings.replyCancel, color = colors.text2, icon = 18.dp, onClick = onCancel)
    }
}
