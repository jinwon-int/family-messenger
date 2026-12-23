// 「선택해서 복사」 시트(#833, 「A 둘레」 #1174).
package com.seoyoon_family.hande.ui

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeTextButton
import com.seoyoon_family.hande.ui.theme.HandeType
import com.seoyoon_family.hande.ui.theme.LocalHandeColors

/**
 * 글 하나를 골라서 복사한다. 글 칸은 읽기 전용 입력칸이라 하드웨어 키보드로 커서를 옮기고 Shift+방향키로 고를 수 있다(글은 바뀌지 않는다).
 * Ctrl+C = 고른 글 복사 · 「전체 복사」 = 모두 복사하고 닫기 · Esc = 닫기. 받은 글은 링크로 만들지 않는다. 글이 길면 글 칸 안에서 밀린다.
 */
@Composable
internal fun SelectTextSheet(text: String, onClose: () -> Unit) {
    val colors = LocalHandeColors.current
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    val focus = remember { FocusRequester() }
    var field by remember(text) { mutableStateOf(TextFieldValue(text, TextRange(0))) }
    // 「전체 복사」는 시트를 닫으므로 시트 안의 한 줄 대신 시스템 토스트로 알린다.
    val copy: (String) -> Unit = {
        clipboard.setText(AnnotatedString(it))
        Toast.makeText(context, Strings.copiedToast, Toast.LENGTH_SHORT).show()
    }
    HandeSheet(
        Strings.messageSelectCopy, onClose, scrolls = false,
        action = { close ->
            HandeTextButton(Strings.messageCopyAll, insetX = 10.dp) {
                copy(text)
                close()
            }
        },
    ) {
        LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
        val interactions = remember { MutableInteractionSource() }
        val focused by interactions.collectIsFocusedAsState()
        val shape = RoundedCornerShape(Hande.radiusM)
        BasicTextField(
            field,
            onValueChange = { if (it.text == text) field = it }, // 읽기 전용 — 커서와 고른 자리만 바뀐다
            modifier = Modifier
                .weight(1f, fill = false)
                .fillMaxWidth()
                .background(colors.fieldBg, shape)
                .border(if (focused) 2.dp else colors.lineWidth, if (focused) colors.focus else colors.lineStrong, shape)
                .padding(horizontal = 16.dp, vertical = 12.dp)
                .focusRequester(focus)
                .onPreviewKeyEvent { event ->
                    // 입력칸의 기본 복사도 같은 글이지만 알림이 없다. 고른 것이 없으면 그대로 둔다.
                    val ctrlC = event.type == KeyEventType.KeyDown && event.key == Key.C && event.isCtrlPressed &&
                        !event.isAltPressed && !event.isMetaPressed && !event.isShiftPressed
                    val picked = field.selection
                    if (!ctrlC || picked.collapsed) return@onPreviewKeyEvent false
                    copy(text.substring(picked.min.coerceIn(0, text.length), picked.max.coerceIn(0, text.length)))
                    true
                },
            readOnly = true, textStyle = HandeType.bubble.copy(color = colors.text), interactionSource = interactions, cursorBrush = SolidColor(colors.accentText),
        )
    }
}
