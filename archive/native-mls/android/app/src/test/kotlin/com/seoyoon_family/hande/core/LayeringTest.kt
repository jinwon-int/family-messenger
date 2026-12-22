// 패키지 방향(#1047 B-2): `core` · `push` 는 화면(`ui`)을 모른다. 함께 쓰는 문구(`Strings`) · 썸네일 · 첨부 임시 파일은 `core` 에 둔다.
// 한 모듈이라 컴파일러는 막지 못하므로 소스에서 `ui` 를 가리키는 줄을 찾는다.
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.test.fail

class LayeringTest {
    private fun sources(pkg: String): List<File> {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val d = File(dir, "archive/native-mls/android/app/src/main/kotlin/com/seoyoon_family/hande/$pkg")
            if (d.isDirectory) return d.walk().filter { it.extension == "kt" }.toList()
            dir = dir.parentFile
        }
        fail("hande/$pkg sources not found above ${File(".").absolutePath}")
    }

    @Test fun coreAndPushDoNotReferToTheScreens() {
        for (pkg in listOf("core", "push")) {
            val files = sources(pkg)
            assertTrue(files.isNotEmpty(), pkg)
            val lines = files.flatMap { f -> f.readLines().filter { "hande.ui." in it }.map { "${f.name}: ${it.trim()}" } }
            assertEquals(emptyList(), lines, pkg)
        }
    }
}
