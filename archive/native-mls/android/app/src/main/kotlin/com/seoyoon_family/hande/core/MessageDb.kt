// 메시지 보관 `messages.db`(#338 B2 — 정식 저장소). 프레임워크 `SQLiteOpenHelper`, **의존 0**(Room·rusqlite 채택 안 함 — android/README 「B2 결정」).
// 스키마는 iOS 와 같은 동결 DDL v1(`MessageSchema.ddl`). MLS 는 같은 메시지를 다시 복호화할 수 없으므로 복호화한 쪽(앱 프로세스 1개)이 여기에 쓰고,
// 화면은 여기서만 읽는다. 보호: 앱 전용 디렉터리(Android 파일 기반 암호화) + `allowBackup=false` — iOS `messages.db` 의 Data Protection 과 같은 수준
// (B1 임시 JSONL 은 Keystore 로 봉인했지만, 살아 있는 SQLite 파일은 통째로 봉인할 수 없다 → #338 §2 "SQLCipher 불요 — 파일 레벨 암호화").
// 단일 연결·단일 작성자: 모든 접근을 `lock` 으로 직렬화한다(HOST-CONTRACT §1).
package com.seoyoon_family.hande.core

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import org.json.JSONObject
import java.io.File

/**
 * [undecryptable] = 복호화·검증 실패 행(본문은 자리 표시 글) — 복사·공유·답장 대상이 아니다(`MessageCopy`).
 * [receivedAtMs] = 이 기기가 그 글을 받아 저장한 시각(epoch 밀리초 — `messages.received_at` 초 값을 밀리초로), 모르면 null.
 * 화면에 시각을 그리지는 않는다 — agent-choices §9.5 시작 시점 비교(`AgentChoices.STICKY_SINCE_MS`)에만 쓴다(#1009).
 */
data class MessageUi(
    val seq: Long, val sender: String, val text: String, val mine: Boolean, val attachment: Boolean = false, val undecryptable: Boolean = false,
    val receivedAtMs: Long? = null,
)

class MessageDb(context: Context, private val myDevice: () -> String?) : SQLiteOpenHelper(context, DB_NAME, null, MessageSchema.VERSION) {
    private val lock = Any()
    private val appContext: Context = context.applicationContext
    /** 방별 글 목록(#1025) — 바뀌지 않은 방은 다시 읽지 않는다. `lock` 안에서만 만진다. */
    private val cache = MessageCache()
    /** 보낸이 기기 ID 는 방마다 몇 개뿐 — 행마다 새 문자열을 만들지 않고 하나를 나눠 쓴다(#1025). `lock` 안에서만 만진다. */
    private val senders = HashMap<String, String>()

    /** 이 기기 지우기(#584): 연결을 닫고 `messages.db`(저널 포함)를 지운다. 다음 접근 때 `SQLiteOpenHelper` 가 빈 파일을 새로 만든다. */
    fun wipe(): Boolean = synchronized(lock) {
        cache.clear()
        senders.clear()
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

    // ---- messages ----

    /** 같은 (room, seq) 는 한 번만 — 재시작·재동기화로 같은 글이 다시 와도 중복되지 않는다(iOS `insert` 의 PRIMARY KEY 규칙). */
    fun insert(room: String, seq: Long, senderDevice: String, clientId: String, kind: String, body: String, attachment: ByteArray?, receivedAt: Double = now()) =
        synchronized(lock) {
            val v = ContentValues().apply {
                put("room", room); put("seq", seq); put("sender_device", senderDevice); put("client_id", clientId); put("kind", kind)
                put("body", body); put("attachment", attachment); put("received_at", receivedAt); put("decrypted_by", "app")
            }
            // 이미 있는 (room, seq) 는 무시된다(-1) — 그때는 목록이 그대로다.
            if (writableDatabase.insertWithOnConflict("messages", null, v, SQLiteDatabase.CONFLICT_IGNORE) != -1L) cache.inserted(room, seq)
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
     * 방의 글 전부(seq 순). 바뀌지 않은 방은 지난번과 **같은 목록 객체**를 돌려주고, 새 글이 뒤에 온 방은 그 글만 읽어 붙인다(`MessageCache`, #1025).
     * 돌려준 목록은 고치지 않는다(화면 · 다음 호출이 함께 본다). 페이지 단위 읽기는 아직 아니다 — 기기의 글 전체가 힙에 한 벌 올라간다.
     */
    fun messages(room: String): List<MessageUi> = synchronized(lock) {
        val me = myDevice()
        cache.get(room, me, loadAll = { query(room, me, null) }, loadAfter = { last -> query(room, me, last) })
    }

    /** [after] 가 null 이면 방의 글 전부, 아니면 그 seq 보다 뒤의 글만(seq 순). `lock` 안에서만 부른다. */
    private fun query(room: String, me: String?, after: Long?): List<MessageUi> {
        val sql = "SELECT seq, sender_device, kind, body, received_at FROM messages WHERE room = ?" + (if (after == null) "" else " AND seq > ?") + " ORDER BY seq"
        val args = if (after == null) arrayOf(room) else arrayOf(room, after.toString())
        return readableDatabase.rawQuery(sql, args).use { c ->
            val out = ArrayList<MessageUi>(c.count)
            while (c.moveToNext()) {
                val raw = c.getString(1)
                val sender = senders.getOrPut(raw) { raw }
                val kind = c.getString(2)
                val attachment = kind == KIND_ATTACHMENT || kind == MessageSchema.KIND_FILE_V2
                out += MessageUi(
                    c.getLong(0), sender, c.getString(3), mine = MessageSchema.isMine(sender, me), attachment = attachment,
                    undecryptable = kind == MessageSchema.KIND_UNDECRYPTABLE,
                    receivedAtMs = MessageSchema.receivedAtMs(if (c.isNull(4)) null else c.getDouble(4)),
                )
            }
            out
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
                cache.clear() // 옛 seq 자리에 행이 들어왔다 — 이미 읽어 둔 목록이 있었다면 다시 읽는다(#1025)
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
