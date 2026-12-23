// 에이전트 글 끝의 스킬 칩(#887 3단계, 웹 `ui.js skillChips` · `styles.css .skill-chips` 와 같은 구성) — 말풍선과 보고서 카드 안 맨 아래에 온다.
// 이름은 `core/AgentSkills.split` 이 거른 식별자뿐이고 Text 로만 그린다. 칩이 많으면 여러 줄로 넘어간다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.LocalHandeColors

/** 답이 쓴 스킬들: 책 그림과 이름의 알약을 왼쪽부터 놓는다. 이름 하나가 줄보다 길면 말줄임. 낮불은 면이 투명이라 에이전트색 선으로 묶는다. */
@Composable
internal fun AgentSkillChips(skills: List<String>, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    WrapRow(modifier.clearAndSetSemantics { contentDescription = Strings.skillsLabel(skills) }, gap = 6.dp) {
        for (name in skills) {
            Row(
                Modifier
                    .background(colors.chipBg, CircleShape)
                    .border(colors.lineWidth, colors.agentLine, CircleShape)
                    .padding(start = 7.dp, top = 4.dp, end = 9.dp, bottom = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically,
            ) {
                HandeLineIcon(HandeLine.BOOK, size = 15.dp, color = colors.agentText)
                Text(name, color = colors.agentText, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}
