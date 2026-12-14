// 사진 묶음(앨범) 표시 규칙(오너 요청 2026-12-14) — 순수 로직(Linux `swift test`).
// 사진 여러 장을 한 번에 보내면(「사진 보내기」 여러 장 선택) 말풍선이 장마다 하나라 대화가 너무 길어진다. 그래서 화면이 **연달아 온 사진**을
// 한 말풍선으로 묶는다(앞 몇 장만 미리보기, 누르면 전체).
//
// 전송 형식은 바꾸지 않는다: file-v2 설명자는 모르는 키를 거부하므로(FileV2Format.parseDescriptor — 웹·안드로이드도 같은 규칙) 묶음 표지를
// 실으면 아직 모르는 기기에서 그 사진이 「열 수 없음」이 된다. 묶음은 받은 기록만 보고 정한다:
//   · 저장된 사진 첨부(seq > 0, kind attachment·file-v2, MIME 힌트 image/*) — 보내는 중인 글은 장마다 「다시 보내기」·「삭제」가 있어 따로 그린다.
//   · 같은 기기가 보냈고, 사이에 다른 글이 없고, 앞 사진과의 간격이 `maxGap` 이하이고, 같은 날(날짜 구분선을 넘지 않는다).
//   · 2장 이상일 때만 묶음. 기준 시각은 `receivedAt`(동기화된 글 = 릴레이 기록 시각, 내 글 = 보낸 순간 — 늦게 동기화한 기기에서도 같다).
// 화면은 묶음의 첫 사진(`lead`) 행이 묶음 전체를 그리고, 나머지 사진 행(`hidden`)은 그리지 않는다. 다른 로직(읽음·스크롤·카드)은 그대로 seq 를 쓴다.
import Foundation

public enum PhotoAlbums {
    /// 이어진 두 사진의 최대 간격(초). 여러 장 보내기는 한 장씩 차례로 올리므로(큰 사진은 올리는 데 시간이 든다) 넉넉히 둔다.
    public static let maxGap: TimeInterval = 180
    /// 말풍선에 미리보기로 보이는 칸 수 — 넘치면 마지막 칸에 「+N」.
    public static let previewCount = 4

    /// 사진 묶음 하나 — 2장 이상, seq 오름차순(타임라인 순서).
    public struct Album: Equatable, Sendable {
        public let seqs: [Int64]
        public init(seqs: [Int64]) { self.seqs = seqs }
        public var lead: Int64 { seqs[0] }
        public var last: Int64 { seqs[seqs.count - 1] }
        /// 말풍선에 보이는 칸(앞에서 `previewCount` 장)과, 마지막 칸에 덧붙일 남은 장 수(0 = 없음).
        public var preview: [Int64] { Array(seqs.prefix(PhotoAlbums.previewCount)) }
        public var more: Int { max(0, seqs.count - PhotoAlbums.previewCount) }
    }

    public struct Layout: Equatable, Sendable {
        /// lead seq → 묶음.
        public let albums: [Int64: Album]
        /// 묶음에 들어간 사진 seq → 그 묶음의 lead(lead 자신 포함).
        public let leadOf: [Int64: Int64]
        public init(albums: [Int64: Album]) {
            self.albums = albums
            var leads: [Int64: Int64] = [:]
            for album in albums.values { for seq in album.seqs { leads[seq] = album.lead } }
            leadOf = leads
        }
        public static let empty = Layout(albums: [:])

        /// 그리지 않는 행 — 묶음의 lead 가 아닌 사진.
        public func isHidden(_ seq: Int64) -> Bool { leadOf[seq].map { $0 != seq } ?? false }
        /// 이 글이 그려진 행의 id — 묶음 안 사진이면 lead, 아니면 자기 자신(스크롤 이동 대상).
        public func rowID(_ seq: Int64) -> Int64 { leadOf[seq] ?? seq }
    }

    /// 묶음에 들 수 있는 글: 저장된 사진 첨부(MIME 힌트 기준 — v1 = 받을 때 sniff, file-v2 = 보낸 쪽 힌트).
    public static func isPhoto(_ record: MessageRecord) -> Bool {
        record.seq > 0 && record.kind.isFile && AttachmentFormat.isImage(mime: record.body)
    }

    /// 타임라인(seq 오름차순) → 묶음 배치.
    public static func compute(_ records: [MessageRecord], calendar: Calendar, maxGap: TimeInterval = PhotoAlbums.maxGap) -> Layout {
        var albums: [Int64: Album] = [:]
        var run: [MessageRecord] = []
        func close() {
            if run.count >= 2 { albums[run[0].seq] = Album(seqs: run.map(\.seq)) }
            run = []
        }
        for record in records {
            if let previous = run.last, continues(previous, record, calendar: calendar, maxGap: maxGap) {
                run.append(record)
                continue
            }
            close()
            if isPhoto(record) { run = [record] }
        }
        close()
        return Layout(albums: albums)
    }

    static func continues(_ previous: MessageRecord, _ record: MessageRecord, calendar: Calendar, maxGap: TimeInterval) -> Bool {
        isPhoto(record)
            && record.senderDevice == previous.senderDevice
            && abs(record.receivedAt.timeIntervalSince(previous.receivedAt)) <= maxGap
            && calendar.isDate(previous.receivedAt, inSameDayAs: record.receivedAt)
    }
}
