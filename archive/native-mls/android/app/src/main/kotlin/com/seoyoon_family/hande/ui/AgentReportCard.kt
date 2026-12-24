// 말풍선 대신 대화 칸 전체 폭의 카드로 그리는 글(#954 · 「A 둘레」 #1174): 에이전트의 긴 답(제목·표·코드 또는 12줄 초과, `core/AgentMarkdown.isReport`) ·
// 플릿 알림(오너 2026-12-07, ALERT-REFS-V1 §3) · 둘을 접은 한 줄. 웹 `ui.js reportBody`·`fleetReport` · iOS `AgentReportCard.swift` 와 같은 구성이다.
// 면과 선, 꾹 누르기는 호출 쪽이 [modifier] 로 준다(말풍선과 같은 것). 큰 글자에서 잘리지 않게 높이를 고정하지 않는다(#886).
package com.seoyoon_family.hande.ui

import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.AgentMarkdown
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.HandeMenu
import com.seoyoon_family.hande.ui.theme.HandeMenuItem
import com.seoyoon_family.hande.ui.theme.HandeTool
import com.seoyoon_family.hande.ui.theme.HandeType
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.handeClickable

private val Side = 18.dp

/** 「복사」와 「공유」. 꾹 누르기 메뉴의 것과 같은 동작이다. */
private class CardActions(val copy: () -> Unit, val share: () -> Unit)

@Composable
private fun cardActions(text: String): CardActions {
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    val copy: () -> Unit = {
        clipboard.setText(AnnotatedString(text))
        // 버전을 가리지 않고 직접 알린다(#894).
        Toast.makeText(context, Strings.copiedToast, Toast.LENGTH_SHORT).show()
    }
    return CardActions(copy, share = { shareMessage(context, text, onFailed = copy) })
}

/**
 * 보고서 한 장: 제목 · 본문 · 쓴 스킬 · 접기와 복사와 공유. [text] = 스킬 줄을 뗀 본문(복사와 공유가 담는 글).
 * [blocks] = 그 본문의 블록 — null 이면(판정 상한 [AgentMarkdown.MAX_SOURCE] 초과) [plain](링크만 입힌 글)을 그린다. 제목으로 시작하지 않는 글은 「보고서」라고 적는다.
 */
@Composable
internal fun AgentReportCard(
    text: String, blocks: List<AgentMarkdown.Block>?, plain: AnnotatedString, skills: List<String>, ink: BubbleInk, modifier: Modifier, onCollapse: () -> Unit,
) {
    val colors = LocalHandeColors.current
    val actions = cardActions(text)
    val title = blocks?.firstOrNull() as? AgentMarkdown.Block.Heading
    val rest = if (title == null) blocks else blocks.drop(1)
    val side = Modifier.padding(horizontal = Side)
    Column(modifier.padding(top = 16.dp, bottom = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (title != null) {
                AgentMarkdownBody(listOf(title.copy(level = 1)), ink, report = true, side = Side)
            } else {
                Text(Strings.reportLabel, side, color = ink.soft, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
            }
            if (rest == null) {
                Text(plain, side, color = ink.text, style = HandeType.bubble)
            } else if (rest.isNotEmpty()) {
                AgentMarkdownBody(rest, ink, report = true, side = Side)
            }
            if (skills.isNotEmpty()) AgentSkillChips(skills, side)
        }
        Column(Modifier.padding(horizontal = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            HorizontalDivider(thickness = colors.lineWidth, color = ink.rule)
            WrapRow(gap = 4.dp) {
                ReportTool(HandeLine.UP, Strings.reportCollapse, onCollapse)
                ReportTool(HandeLine.COPY, Strings.messageCopy, actions.copy)
                ReportTool(HandeLine.SHARE, Strings.messageShare, actions.share)
            }
        }
    }
}

/** 보고서 아래의 그림과 글자가 있는 단추. */
@Composable
private fun ReportTool(line: HandeLine, label: String, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    Row(
        Modifier.heightIn(min = 44.dp).handeClickable(colors, RoundedCornerShape(Hande.radiusS), onClick = onClick).padding(horizontal = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        HandeLineIcon(line, size = 18.dp, color = colors.text2)
        Text(label, color = colors.text2, fontSize = 15.sp, lineHeight = 20.sp)
    }
}

/**
 * 플릿 알림 한 장: 첫 줄이 제목이고 그 오른쪽에 「공유」와 「⋯」(접기 · 복사). 본문은 마크다운으로 풀지 않은 글 그대로다([plain] — 허용 링크와 `#번호` 이동만).
 * [text] = 복사와 공유가 담는 글(끝의 ok/hold 블록을 뗀 것, `AlertRefs.shareText`). [below] = 본문 아래의 링크 카드.
 * [inCard] = 질문 카드 안에 든 알림: 여백은 그 카드가 이미 두었고, 도구 단추만 오른쪽으로 10 내밀어 그림의 끝을 글 끝에 맞춘다.
 */
@Composable
internal fun AlertCard(
    text: String, plain: AnnotatedString, ink: BubbleInk, modifier: Modifier, inCard: Boolean, onCollapse: () -> Unit, below: @Composable () -> Unit,
) {
    val colors = LocalHandeColors.current
    val actions = cardActions(text)
    var menu by remember { mutableStateOf(false) }
    val cut = plain.text.indexOf('\n')
    val head = if (cut < 0) plain else plain.subSequence(0, cut)
    val rest = if (cut < 0) null else plain.subSequence(cut + 1, plain.length)
    val inside = if (inCard) Modifier.outset(end = 10.dp) else Modifier.padding(start = Side, top = 8.dp, end = 8.dp, bottom = 14.dp)
    Column(modifier.then(inside), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f).heightIn(min = 44.dp), contentAlignment = Alignment.CenterStart) {
                Text(head, Modifier.semantics { heading() }, color = ink.text, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.Bold)
            }
            HandeTool(HandeLine.SHARE, Strings.messageShare, color = colors.text2, onClick = actions.share)
            Box {
                HandeTool(HandeLine.MORE, Strings.alertMore, color = colors.text2) { menu = true }
                HandeMenu(menu, onDismiss = { menu = false }) {
                    HandeMenuItem(Strings.reportCollapse, HandeLine.UP) {
                        menu = false
                        onCollapse()
                    }
                    HandeMenuItem(Strings.messageCopy, HandeLine.COPY) {
                        menu = false
                        actions.copy()
                    }
                }
            }
        }
        if (!rest.isNullOrEmpty()) Text(rest, Modifier.padding(end = 10.dp), color = ink.text, style = HandeType.bubble.copy(fontSize = 15.sp, lineHeight = 24.sp))
        below()
    }
}

/**
 * 접힌 카드 한 줄: 문서 그림 · 요약(보고서는 첫 제목, 알림은 첫 줄) · 시각 · 펼치기 · 공유. 줄 전체가 「펼치기」이고, 오른쪽 끝의 「공유」만 펼치지 않고 바로
 * [text] 를 보낸다(오너 2026-12-24). [shape] = 카드의 모양(누르는 면이 넘치지 않게).
 * 요약은 두 줄까지, 큰 글자에서는 세 줄까지 쓰고 시각을 그 아래로 내린다.
 */
@Composable
internal fun FoldedCard(
    summary: String, text: String, agent: Boolean, time: String?, ink: BubbleInk, shape: Shape, modifier: Modifier, onExpand: () -> Unit,
) {
    val colors = LocalHandeColors.current
    val actions = cardActions(text)
    val big = bigText()
    Row(
        modifier
            .handeClickable(colors, shape, press = ink.tile, hint = Strings.reportExpand, onClick = onExpand)
            .semantics { contentDescription = listOfNotNull(summary, time).joinToString(", ") }
            .heightIn(min = 52.dp)
            .padding(start = 17.dp, end = 2.dp),   // 공유 그림의 오른쪽 끝이 14 에 온다(칸 44, 그림 20)
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 읽어 줄 말은 위에서 줄 전체에 붙였다. 「공유」는 제 이름을 가진 단추로 따로 남는다.
        Row(
            Modifier.weight(1f).padding(vertical = 4.dp).clearAndSetSemantics {},
            horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            HandeLineIcon(HandeLine.DOC, color = if (agent) colors.agentText else colors.text2)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    summary, color = ink.text, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.Bold, maxLines = if (big) 3 else 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (big && time != null) BubbleStamp(time)
            }
            if (!big && time != null) BubbleStamp(time)
            HandeLineIcon(HandeLine.DOWN, size = 16.dp, color = colors.text2)
        }
        HandeTool(HandeLine.SHARE, Strings.messageShare, color = colors.text2, onClick = actions.share)
    }
}
