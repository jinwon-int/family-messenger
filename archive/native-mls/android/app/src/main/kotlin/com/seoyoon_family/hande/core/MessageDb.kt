// 메시지 보관 `messages.db`(#338 B2 — 정식 저장소). 프레임워크 `SQLiteOpenHelper`, **의존 0**(Room·rusqlite 채택 안 함 — android/README 「B2 결정」).
// 스키마는 iOS 와 같은 동결 DDL v1(`MessageSchema.ddl`). MLS 는 같은 메시지를 다시 복호화할 수 없으므로 복호화한 쪽(앱 프로세스 1개)이 여기에 쓰고,
// 화면은 여기서만 읽는다. 보호: 앱 전용 디렉터리(Android 파일 기반 암호화) + `allowBackup=false` — iOS `messages.db` 의 Data Protection 과 같은 수준
// (B1 임시 JSONL 은 Keystore 로 봉인했지만, 살아 있는 SQLite 파일은 통째로 봉인할 수 없다 → #338 §2 "SQLCipher 불요 — 파일 레벨 암호화").
// 단일 연결·단일 작성자: 모든 접근을 `lock` 으로 직렬화한다(HOST-CONTRACT §1).
package com.seoyoon_family.hande.core

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import org.json.JSONObject
import java.io.File

/**
 * [undecryptable] = 복호화·검증 실패 행(본문은 자리 표시 글) — 복사·공유·답장 대상이 아니다(`MessageCopy`).
 * [receivedAtMs] = 글 시각(epoch 밀리초 — `messages.received_at` 초 값을 밀리초로), 모르면 null. 동기화한 글은 릴레이 기록 시각
 * (`MessageSchema.messageTimeMs`, #1110 — 그 전에 저장된 행은 이 기기가 받은 시각), 내 글은 보낸 순간. 이름은 처음 뜻을 남겨 둔다.
 * agent-choices §9.5 · §10 시작 시점과 오래된 질문 판정(`AgentChoices.STICKY_SINCE_MS` 등, #1009), 말풍선 시각 · 날짜 구분선(`TimelineStamps`, #1128)에 쓴다.
 */
data class MessageUi(
    val seq: Long, val sender: String, val text: String, val mine: Boolean, val attachment: Boolean = false, val undecryptable: Boolean = false,
    val receivedAtMs: Long? = null,
)

class MessageDb(context: Context, private val myDevice: () -> String?) : SQLiteOpenHelper(context, DB_NAME, null, MessageSchema.VERSION) {
    private val lock = Any()
    private val appContext: Context = context.applicationContext

    /**
     * #1024: 방별로 마지막에 읽은 창과 보낸 이 목록 — 방 목록은 틱마다 다시 만들어지므로 바뀌지 않은 방은 다시 읽지 않는다.
     * 그 방에 글이 들어오면([insert]) 창을 버리고, 옮기기([migrateLegacy])·지우기([wipe]) 때는 모두 버린다. `lock` 안에서만 만진다.
     */
    private class CachedTail(val limit: Int, val me: String?, val slice: MessageWindow.Slice<MessageUi>)
    private val tailCache = HashMap<String, CachedTail>()
    private val senderCache = HashMap<String, List<String>>()

    /** 이 기기 지우기(#584): 연결을 닫고 `messages.db`(저널 포함)를 지운다. 다음 접근 때 `SQLiteOpenHelper` 가 빈 파일을 새로 만든다. */
    fun wipe(): Boolean = synchronized(lock) {
        tailCache.clear()
        senderCache.clear()
        close()
        appContext.deleteDatabase(DB_NAME)
    }

    override fun onCreate(db: SQLiteDatabase) {
        createSchema(db)
        db.execSQL("INSERT INTO schema_version (version) VALUES (?)", arrayOf(MessageSchema.VERSION))
    }

    /** 동결 v1 — 올릴 일이 생기면 iOS 와 함께 마이그레이션을 쓴다. 지금은 알 수 없는 버전이면 실패시킨다(조용한 손상 금지). */
    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        error("messages.db schema $oldVersion → $newVersion: no migration (frozen v1)")
    }

    override fun onDowngrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        error("messages.db schema downgrade $oldVersion → $newVersion refused")
    }

    override fun onOpen(db: SQLiteDatabase) {
        createSchema(db) // IF NOT EXISTS — iOS 와 같은 규칙: 열 때마다 DDL 을 실행하고 version 을 검증한다.
        val v = db.rawQuery("SELECT version FROM schema_version LIMIT 1", null).use { if (it.moveToFirst()) it.getInt(0) else null }
        when (v) {
            null -> db.execSQL("INSERT INTO schema_version (version) VALUES (?)", arrayOf(MessageSchema.VERSION))
            MessageSchema.VERSION -> {}
            else -> error("messages.db schema_version $v != ${MessageSchema.VERSION}")
        }
    }

    private fun createSchema(db: SQLiteDatabase) {
        for (stmt in MessageSchema.ddl.split(';')) {
            val sql = stmt.trim()
            if (sql.isNotEmpty()) db.execSQL(sql)
        }
    }

    // ---- rooms ----

    fun upsertRoom(room: String) = synchronized(lock) {
        writableDatabase.execSQL("INSERT OR IGNORE INTO rooms (room) VALUES (?)", arrayOf(room))
    }

    fun setHalted(room: String, reason: String?) = synchronized(lock) {
        writableDatabase.execSQL("UPDATE rooms SET halted_reason = ? WHERE room = ?", arrayOf(reason, room))
    }

    /** [setHalted] 로 적어 둔 사유. 없거나 모르는 방이면 null. */
    fun haltedReason(room: String): String? = synchronized(lock) {
        readableDatabase.rawQuery("SELECT halted_reason FROM rooms WHERE room = ?", arrayOf(room)).use { c -> if (c.moveToFirst()) c.getString(0) else null }
    }

    // ---- messages ----

    /** 같은 (room, seq) 는 한 번만 — 재시작·재동기화로 같은 글이 다시 와도 중복되지 않는다(iOS `insert` 의 PRIMARY KEY 규칙). */
    fun insert(room: String, seq: Long, senderDevice: String, clientId: String, kind: String, body: String, attachment: ByteArray?, receivedAt: Double = now()) =
        synchronized(lock) {
            val v = ContentValues().apply {
                put("room", room); put("seq", seq); put("sender_device", senderDevice); put("client_id", clientId); put("kind", kind)
                put("body", body); put("attachment", attachment); put("received_at", receivedAt); put("decrypted_by", "app")
            }
            writableDatabase.insertWithOnConflict("messages", null, v, SQLiteDatabase.CONFLICT_IGNORE)
            // #1024: 이 방의 창은 다시 읽고, 보낸 이 목록은 이미 읽어 둔 방이면 덧붙인다(같은 글이 다시 와 무시됐어도 해롭지 않다).
            tailCache.remove(room)
            val known = senderCache[room]
            if (known != null && senderDevice !in known) senderCache[room] = known + senderDevice
            Unit
        }

    /** 첨부 행의 kind 와 attachment 칸(v1 = 파일 바이트, file-v2 = 설명자) — 열기(#366 C)용. 첨부 행이 아니면 null. */
    fun attachment(room: String, seq: Long): Pair<String, ByteArray>? = synchronized(lock) {
        readableDatabase.rawQuery(
            "SELECT kind, attachment FROM messages WHERE room = ? AND seq = ? AND kind IN (?, ?)",
            arrayOf(room, seq.toString(), KIND_ATTACHMENT, MessageSchema.KIND_FILE_V2),
        ).use { c -> if (c.moveToFirst() && !c.isNull(1)) c.getString(0) to c.getBlob(1) else null }
    }

    /**
     * 방의 최근 글 [limit] 개(seq 순)와 그 앞에 글이 더 있는지(#1024 — 방의 글 전부를 읽지 않는다, `MessageWindow`).
     * 같은 방 · 같은 크기 · 같은 기기 ID 로 다시 물으면 글이 들어오기 전까지 읽어 둔 것을 그대로 돌려준다.
     */
    fun tail(room: String, limit: Int): MessageWindow.Slice<MessageUi> = synchronized(lock) {
        val me = myDevice()
        val cached = tailCache[room]
        if (cached != null && cached.limit == limit && cached.me == me) {
            cached.slice
        } else {
            // 한 줄 더 읽어 「앞에 더 있음」을 안다. limit 은 Int 라 SQL 에 그대로 넣는다(바인딩은 문자열로만 된다).
            val newestFirst = readableDatabase.rawQuery(
                // #1140: file-v2 행만 설명자(작은 JSON)를 함께 읽어 옛 자리 표시 글에 이름을 붙인다 — v1 첨부(파일 바이트 전체)는 읽지 않는다.
                "SELECT seq, sender_device, kind, body, received_at, CASE WHEN kind = '${MessageSchema.KIND_FILE_V2}' THEN attachment END " +
                    "FROM messages WHERE room = ? ORDER BY seq DESC LIMIT ${maxOf(limit, 0).toLong() + 1}",
                arrayOf(room),
            ).use { c ->
                val out = ArrayList<MessageUi>(c.count)
                while (c.moveToNext()) out += row(c, me)
                out
            }
            MessageWindow.slice(newestFirst, limit).also { tailCache[room] = CachedTail(limit, me, it) }
        }
    }

    private fun row(c: Cursor, me: String?): MessageUi {
        val sender = c.getString(1)
        val kind = c.getString(2)
        val attachment = kind == KIND_ATTACHMENT || kind == MessageSchema.KIND_FILE_V2
        val body = c.getString(3)
        val shown = if (kind == MessageSchema.KIND_FILE_V2 && !c.isNull(5)) FileV2.relabel(body, c.getBlob(5)) else body
        return MessageUi(
            c.getLong(0), sender, shown, mine = MessageSchema.isMine(sender, me), attachment = attachment,
            undecryptable = kind == MessageSchema.KIND_UNDECRYPTABLE,
            receivedAtMs = MessageSchema.receivedAtMs(if (c.isNull(4)) null else c.getDouble(4)),
        )
    }

    /** 방의 마지막(가장 큰) seq, 글이 없으면 0 — 읽음 위치용(`Unread.latestSeq` 와 같은 답을 글을 읽지 않고 얻는다). */
    fun latestSeq(room: String): Long = synchronized(lock) {
        readableDatabase.rawQuery("SELECT MAX(seq) FROM messages WHERE room = ?", arrayOf(room)).use { c ->
            if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else 0L
        }
    }

    /**
     * 방에 보관된 글의 보낸 기기 ID 모두(중복 없음, 순서 없음) — 방 표지 종류 · 자리 점(`RoomBoard.roomKind`)이 창 밖의 옛 글까지 세도록.
     * 방마다 프로세스에서 한 번만 훑고, 그 뒤로는 [insert] 가 덧붙인다.
     */
    fun senders(room: String): List<String> = synchronized(lock) {
        senderCache.getOrPut(room) {
            readableDatabase.rawQuery("SELECT DISTINCT sender_device FROM messages WHERE room = ?", arrayOf(room)).use { c ->
                val out = ArrayList<String>(c.count)
                while (c.moveToNext()) out += c.getString(0)
                out
            }
        }
    }

    /**
     * B1 임시 저장(`<room>.messages`, Keystore 봉인 JSONL: seq · sender · text · mine · attachment)을 한 번 옮기고 파일을 지운다.
     * 시각은 알 수 없으므로 옮긴 순간을 둔다(iOS 의 "그 전에 저장된 행" 과 같은 뜻). 봉인 해제 실패는 건너뛰고 로그만 남긴다(키 소실 = 설계대로 복구 불가).
     */
    fun migrateLegacy(dir: File, open: (ByteArray) -> ByteArray) {
        val files = dir.listFiles { _, n -> n.endsWith(LEGACY_SUFFIX) }.orEmpty()
        for (f in files) {
            val room = f.name.removeSuffix(LEGACY_SUFFIX)
            val opened = runCatching { String(open(f.readBytes()), Charsets.UTF_8) }
            val text = opened.getOrNull()
            if (text == null) {
                Log.w(TAG, "legacy $room: cannot open (${opened.exceptionOrNull()?.javaClass?.simpleName}) — skipped")
                continue
            }
            var n = 0
            synchronized(lock) {
                val db = writableDatabase
                db.beginTransaction()
                try {
                    db.execSQL("INSERT OR IGNORE INTO rooms (room) VALUES (?)", arrayOf(room))
                    for (line in text.lineSequence()) {
                        if (line.isBlank()) continue
                        val o = runCatching { JSONObject(line) }.getOrNull() ?: continue
                        val attachment = o.optBoolean("attachment", false)
                        val v = ContentValues().apply {
                            put("room", room); put("seq", o.getLong("seq")); put("sender_device", o.getString("sender"))
                            put("client_id", ""); put("kind", if (attachment) KIND_ATTACHMENT else KIND_TEXT); put("body", o.getString("text"))
                            put("received_at", now()); put("decrypted_by", "app")
                        }
                        if (db.insertWithOnConflict("messages", null, v, SQLiteDatabase.CONFLICT_IGNORE) != -1L) n += 1
                    }
                    db.setTransactionSuccessful()
                } finally {
                    db.endTransaction()
                }
            }
            synchronized(lock) {
                tailCache.remove(room)
                senderCache.remove(room)
            }
            f.delete()
            File(dir, f.name + ".tmp").delete()
            Log.i(TAG, "legacy $room: $n rows → messages.db, file removed")
        }
    }

    companion object {
        const val DB_NAME = "messages.db"
        private const val TAG = "hande.db"
        const val KIND_TEXT = MessageSchema.KIND_TEXT
        const val KIND_ATTACHMENT = MessageSchema.KIND_ATTACHMENT
        private const val LEGACY_SUFFIX = ".messages"
        private fun now() = System.currentTimeMillis() / 1000.0
    }
}
