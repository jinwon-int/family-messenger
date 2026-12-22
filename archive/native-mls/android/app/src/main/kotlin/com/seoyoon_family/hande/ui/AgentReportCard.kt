// 보고서 카드(리디자인 4차-3 결정 1 · 방향안 1c, #954) — 에이전트의 긴 답(제목·표·코드 또는 12줄 초과, `core/AgentMarkdown.isReport`)을
// 말풍선 대신 대화 칸 전체 폭 카드로. 웹 `ui.js reportHead`·`reportSummary`·`reportBody` · `styles.css` 「보고서 카드」와 같은 구성.
// 머리 = 「보고서」 + 접기/펼치기 + 복사 + 공유(스킬 줄을 뗀 본문 그대로 — 공유는 꾹 누르기 메뉴의 「공유」와 같은 시스템 공유 시트). 접으면 한 줄 요약만(본문·스킬 칩 숨김). 코드는 「코드 N줄」 뒤로 접힘.
// 시각(#1128): 머리 「보고서 · 오후 3:05」(웹 `reportHead` 「보고서 · 시각」과 같은 자리) — 전체 폭 카드라 말풍선처럼 옆에 둘 자리가 없다. 묶음의 마지막 글이 아니면 「보고서」만.
// 플릿 알림(오너 2026-12-07, ALERT-REFS-V1 §3 · 웹 `ui.js fleetReport`)도 이 카드로 그린다 — 본문은 서비스 봇 평문 그대로(`blocks = null` 의 평문 길:
// 허용 링크 · `#번호` 이동), 복사·공유 글은 끝의 ok/hold 블록을 뗀 글(`AlertRefs.shareText`), 접힌 한 줄은 글의 첫 줄.
// 높이를 고정하지 않는다(#886) — 글자 크기는 sp, 간격만 dp. 낮불은 투명도 없이 면·선(카드 모양은 호출 쪽이 말풍선과 같은 것을 넘긴다).
package com.seoyoon_family.hande.ui

import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.seoyoon_family.hande.core.AgentMarkdown
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.LocalHandeColors

/**
 * 보고서 카드 한 장. [text] = 스킬 줄을 뗀 본문(요약·복사의 기준). [blocks] = 그 본문의 블록 — null 이면(판정 상한 [AgentMarkdown.MAX_SOURCE] 초과)
 * [plain](링크만 입힌 평문)을 그린다(웹 `reportBody` 의 평문 길과 같다). [collapsed]·[onToggle] 은 호출 쪽이 글마다 기억한다(스킬 칩도 함께 숨기려고).
 * [summarySource] = 접힌 한 줄을 뽑을 글 — 기본은 [text](에이전트 보고서: 첫 제목, 없으면 첫 글줄). 플릿 알림은 글의 첫 줄만 넘긴다.
 * [modifier] 는 카드 모양(면·선·안쪽 여백·꾹 누르기) — 에이전트 말풍선과 같은 짝(밤 = 파랑 10% 면 + 35% 선 · 낮불 = 흰 면 + 파랑 점선).
 * [time] = 머리에 붙일 글 시각(「오후 3:05」, #1128) — null 이면 「보고서」만.
 */
@Composable
internal fun AgentReportCard(
    text: String,
    blocks: List<AgentMarkdown.Block>?,
    plain: AnnotatedString,
    collapsed: Boolean,
    onToggle: () -> Unit,
    modifier: Modifier,
    textColor: Color,
    summarySource: String = text,
    time: String? = null,
) {
    val colors = LocalHandeColors.current
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        // 머리: 「보고서」(시각을 알면 「보고서 · 오후 3:05」, 보조 글자) · 오른쪽에 접기/펼치기 · 복사 · 공유. 단추는 글자만(TextButton) — 낮불에서도 면 없이 에이전트 글자색.
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(Strings.reportHead(time), Modifier.weight(1f), color = colors.inkDim, style = MaterialTheme.typography.bodySmall)
            TextButton(onClick = onToggle, contentPadding = ReportHeadPadding) {
                Text(if (collapsed) Strings.reportExpand else Strings.reportCollapse, color = colors.agentText)
            }
            TextButton(
                onClick = {
                    clipboard.setText(AnnotatedString(text))
                    // 버전을 가리지 않고 직접 알린다(#894) — 꾹 누르기 메뉴의 「복사」와 같은 동작.
                    Toast.makeText(context, Strings.copiedToast, Toast.LENGTH_SHORT).show()
                },
                contentPadding = ReportHeadPadding,
            ) {
                Text(Strings.messageCopy, color = colors.agentText)
            }
            TextButton(
                onClick = {
                    // 꾹 누르기 메뉴의 「공유」와 같다: 받을 앱이 없으면 복사로 대신하고 알린다.
                    shareMessage(context, text) {
                        clipboard.setText(AnnotatedString(text))
                        Toast.makeText(context, Strings.copiedToast, Toast.LENGTH_SHORT).show()
                    }
                },
                contentPadding = ReportHeadPadding,
            ) {
                Text(Strings.messageShare, color = colors.agentText)
            }
        }
        if (collapsed) {
            // 접힌 카드: 첫 제목(없으면 첫 글줄)을 한 줄로(웹 `.report-summary` — 굵게 · 말줄임).
            val summary = remember(summarySource) { AgentMarkdown.reportSummary(summarySource) }
            Text(
                summary, color = textColor, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        } else if (blocks != null) {
            AgentMarkdownBody(blocks, textColor = textColor, report = true)
        } else {
            Text(plain, color = textColor, style = reportTextStyle(MaterialTheme.typography.bodyLarge))
        }
    }
}

private val ReportHeadPadding = PaddingValues(horizontal = 10.dp, vertical = 0.dp)
