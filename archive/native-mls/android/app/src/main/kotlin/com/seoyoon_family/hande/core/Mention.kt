// 그룹방 호출어 지목 판정(#940 · #790) — 표시 전용. android.* 없이 JVM 에서 테스트한다.
//
// 그룹방에서는 오너가 이름을 부른 에이전트만 답한다(봇 `bot/src/mention.rs`). 화면이 "누가 불렸는가"를 말할 때 봇과 다른
// 답을 내지 않도록 같은 규칙을 그대로 옮겼고, 같은 공용 벡터(`tests/fixtures/mention-vectors.json`)로 검증한다
// (웹 `hande/mention.js` · iOS `Mention.swift` 도 같다). 클라이언트는 판정만 한다 — 답하지 않는다.
//
// 규칙: 호출어 앞에 글자·숫자가 붙지 않고, 뒤가 끝·비문자(공백·구두점·이모지)이거나 조사 최대 2개 뒤 끝·비문자.
// `대교야` · `@대교,` · `대교님은` · `대교✴️` = 지목, `인대교` · `대교통` = 아님. ASCII 는 대소문자 무시.
package com.seoyoon_family.hande.core

object Mention {
    /** 호출어 뒤에 겹칠 수 있는 조사 수(`대교님은` = 님 + 은). */
    private const val PARTICLE_CHAIN_MAX = 2

    /** 긴 것부터 — `이랑` 이 `이` 보다, `께서` 가 `께` 보다 먼저 맞는다(봇과 같은 순서). */
    private val PARTICLES: List<IntArray> = listOf(
        "께서", "에게", "한테", "이랑", "하고", "부터", "까지", "야", "아", "은", "는", "이", "가", "을", "를", "도", "님", "씨", "의",
        "랑", "와", "과", "께", "만", "요",
    ).map { codePoints(it) }

    private fun codePoints(s: String): IntArray {
        val out = IntArray(s.codePointCount(0, s.length))
        var i = 0
        var n = 0
        while (i < s.length) {
            val cp = s.codePointAt(i)
            out[n] = cp
            n += 1
            i += Character.charCount(cp)
        }
        return out
    }

    /** 코드 포인트 배열, ASCII 대문자만 소문자로(봇 `to_ascii_lowercase`). */
    private fun fold(s: String): IntArray {
        val cps = codePoints(s)
        for (i in cps.indices) {
            if (cps[i] >= 'A'.code && cps[i] <= 'Z'.code) cps[i] = cps[i] + 32
        }
        return cps
    }

    /** Rust `char::is_alphanumeric` 과 같은 범위: Alphabetic 이거나 숫자(Nd · Nl · No). */
    private fun isAlnum(cp: Int): Boolean {
        if (Character.isAlphabetic(cp)) return true
        val type = Character.getType(cp)
        return type == Character.DECIMAL_DIGIT_NUMBER.toInt() ||
            type == Character.LETTER_NUMBER.toInt() ||
            type == Character.OTHER_NUMBER.toInt()
    }

    private fun startsWithAt(hay: IntArray, at: Int, needle: IntArray): Boolean {
        if (at + needle.size > hay.size) return false
        for (i in needle.indices) {
            if (hay[at + i] != needle[i]) return false
        }
        return true
    }

    private fun atBoundary(hay: IntArray, i: Int): Boolean = i >= hay.size || !isAlnum(hay[i])

    /** 호출어 바로 뒤([at])에서 이름이 끝나는가: 끝·비문자이거나, 조사 사슬(최대 2개) 뒤가 그렇다. */
    private fun boundaryAfter(hay: IntArray, at: Int): Boolean {
        if (atBoundary(hay, at)) return true
        var pos = at
        var chained = 0
        while (chained < PARTICLE_CHAIN_MAX) {
            chained += 1
            var matched: IntArray? = null
            for (particle in PARTICLES) {
                if (startsWithAt(hay, pos, particle)) {
                    matched = particle
                    break
                }
            }
            if (matched == null) return false
            pos += matched.size
            if (atBoundary(hay, pos)) return true
        }
        return false
    }

    /** [text] 가 [wakeWords] 중 하나라도 지목하는가. */
    fun isMentioned(text: String, wakeWords: Collection<String>): Boolean {
        val hay = fold(text)
        for (word in wakeWords) {
            val needle = fold(word)
            if (needle.isEmpty() || needle.size > hay.size) continue
            for (i in 0..hay.size - needle.size) {
                if (startsWithAt(hay, i, needle) && (i == 0 || !isAlnum(hay[i - 1])) && boundaryAfter(hay, i + needle.size)) return true
            }
        }
        return false
    }
}
