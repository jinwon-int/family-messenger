// 2026-12-07 오너: 닫힌 방(room_closed)은 목록에서 안 보이게 — 웹 listedRoomIds · iOS AppModel.listedRooms 와 같은 규칙.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals

class RoomListHiddenTest {
    private data class Row(val room: String, val halted: String?)

    @Test
    fun closedRoomLeavesTheListOthersKeepTheirOrder() {
        val rows = listOf(
            Row("a", null),
            Row("closed-room", RoomListSlot.CLOSED),
            Row("b", "removed_from_room"),
            Row("c", "history_gap"),
        )
        assertEquals(listOf("a", "b", "c"), RoomListSlot.listed(rows) { it.halted }.map { it.room })
        assertEquals(emptyList(), RoomListSlot.listed(emptyList<Row>()) { it.halted })
    }

    @Test
    fun closedReasonMatchesTheRelayToken() {
        assertEquals("room_closed", RoomListSlot.CLOSED)
    }
}
