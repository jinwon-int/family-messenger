// 되돌릴 수 없는 일을 한 번 더 묻는 시트(「A 둘레」, #1174): 「이 기기 지우기」 · 「이름 다시 입력」. 등록 화면과 설정이 같이 쓴다.
package com.seoyoon_family.hande.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.dp
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.ButtonKind
import com.seoyoon_family.hande.ui.theme.HandeButton

/** 「이 기기 지우기」 확인. */
@Composable
internal fun WipeSheet(onConfirm: () -> Unit, onClose: () -> Unit) =
    ConfirmSheet(Strings.wipeDialogTitle, Strings.wipeDialogBody, Strings.wipeDialogConfirm, onConfirm, onClose)

/** #1031 B: 등록 전의 「이름 다시 입력」 확인. */
@Composable
internal fun RechooseSheet(actor: String, onConfirm: () -> Unit, onClose: () -> Unit) =
    ConfirmSheet(Strings.rechooseDialogTitle, Strings.rechooseDialogBody(actor), Strings.rechooseDialogConfirm, onConfirm, onClose)

/** [body] 의 첫 문단은 경고 상자, `• ` 로 시작하는 나머지는 목록이 된다. */
@Composable
private fun ConfirmSheet(title: String, body: String, confirm: String, onConfirm: () -> Unit, onClose: () -> Unit) {
    val parts = body.split("\n• ")
    HandeSheet(
        title, onClose,
        foot = { close ->
            ButtonPair(
                right = 1.6f, first = { place -> HandeButton(Strings.cancel, place, ButtonKind.SECONDARY, minHeight = 48.dp, onClick = close) },
                second = { place -> HandeButton(confirm, place, ButtonKind.DANGER, minHeight = 48.dp, insetX = 10.dp, onClick = onConfirm) },
            )
        },
    ) {
        WarnBox(strong(parts.first(), Strings.wipeForever))
        SheetBullets(parts.drop(1))
    }
}
