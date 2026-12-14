import XCTest
@testable import FamilyMLSCore

/// 사진 묶음(앨범) 표시 규칙(오너 요청 2026-12-14) — `PhotoAlbums`.
final class PhotoAlbumsTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }()

    /// 2026-10-18 15:58:00 KST = 1792306680
    let base: TimeInterval = 1_792_306_680

    func photo(_ seq: Int64, _ device: DeviceID = "mom-iphone", at offset: TimeInterval, kind: MessageRecord.Kind = .fileV2,
               mime: String = "image/jpeg") -> MessageRecord {
        MessageRecord(room: "r", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: mime,
                      attachment: nil, receivedAt: Date(timeIntervalSince1970: base + offset), decryptedBy: .app)
    }

    func text(_ seq: Int64, _ device: DeviceID = "mom-iphone", at offset: TimeInterval) -> MessageRecord {
        MessageRecord(room: "r", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: .text, body: "hi",
                      attachment: nil, receivedAt: Date(timeIntervalSince1970: base + offset), decryptedBy: .app)
    }

    func testConsecutivePhotosFromOneDeviceBecomeOneAlbum() {
        let layout = PhotoAlbums.compute([
            text(1, at: 0), photo(2, at: 10), photo(3, at: 25), photo(4, at: 40, kind: .attachment, mime: "image/png"), text(5, at: 50),
        ], calendar: calendar)
        XCTAssertEqual(layout.albums, [2: PhotoAlbums.Album(seqs: [2, 3, 4])], "v1 and file-v2 photos mix in one album")
        XCTAssertEqual(layout.albums[2]?.lead, 2)
        XCTAssertEqual(layout.albums[2]?.last, 4)
        XCTAssertFalse(layout.isHidden(2), "the lead row draws the album")
        XCTAssertTrue(layout.isHidden(3))
        XCTAssertTrue(layout.isHidden(4))
        XCTAssertFalse(layout.isHidden(1))
        XCTAssertFalse(layout.isHidden(5))
        XCTAssertEqual([1, 2, 3, 4, 5].map(layout.rowID), [1, 2, 2, 2, 5], "a photo inside the album scrolls to the lead row")
    }

    func testASinglePhotoIsNotAnAlbum() {
        let layout = PhotoAlbums.compute([text(1, at: 0), photo(2, at: 10), text(3, at: 20)], calendar: calendar)
        XCTAssertEqual(layout, .empty)
        XCTAssertFalse(layout.isHidden(2))
        XCTAssertEqual(layout.rowID(2), 2)
    }

    /// 다른 글·다른 기기·간격 초과·날짜 바뀜·사진 아닌 파일·보내는 중인 글(음수 seq)은 묶음을 끊는다.
    func testRunsBreakOnOtherRowsDevicesGapsDaysAndNonPhotos() {
        let gap = PhotoAlbums.maxGap
        let layout = PhotoAlbums.compute([
            photo(1, at: 0), photo(2, at: 5),                                   // 묶음 A
            text(3, at: 6),
            photo(4, at: 7), photo(5, "dad-iphone", at: 8),                     // 기기가 다르다 → 묶음 아님
            photo(6, at: 100), photo(7, at: 100 + gap + 1),                     // 간격 초과 → 묶음 아님
            photo(8, at: 1000), photo(9, at: 1001, mime: "application/pdf"),    // PDF 는 사진이 아니다
            photo(10, at: 1002), photo(11, at: 1002 + gap),                     // 간격 = maxGap 은 묶음 B
            photo(12, at: 8 * 3600 + 60), photo(13, at: 8 * 3600 + 150),        // 23:59:00 → 다음날 00:00:30 → 끊김
            photo(-1, at: 8 * 3600 + 160), photo(-2, at: 8 * 3600 + 161),       // 보내는 중(음수 seq)은 묶지 않는다
        ], calendar: calendar)
        XCTAssertEqual(layout.albums, [1: PhotoAlbums.Album(seqs: [1, 2]), 10: PhotoAlbums.Album(seqs: [10, 11])])
        for seq: Int64 in [3, 4, 5, 6, 7, 8, 9, 12, 13, -1, -2] { XCTAssertFalse(layout.isHidden(seq), "\(seq)") }
    }

    func testPreviewShowsTheFirstFourAndCountsTheRest() {
        let ten = PhotoAlbums.compute((1...10).map { photo(Int64($0), at: TimeInterval($0)) }, calendar: calendar)
        XCTAssertEqual(ten.albums[1]?.preview, [1, 2, 3, 4])
        XCTAssertEqual(ten.albums[1]?.more, 6)
        let three = PhotoAlbums.compute((1...3).map { photo(Int64($0), at: TimeInterval($0)) }, calendar: calendar)
        XCTAssertEqual(three.albums[1]?.preview, [1, 2, 3])
        XCTAssertEqual(three.albums[1]?.more, 0)
        XCTAssertEqual(PhotoAlbums.previewCount, 4)
    }

    func testIsPhotoUsesStoredImageAttachmentsOnly() {
        XCTAssertTrue(PhotoAlbums.isPhoto(photo(1, at: 0)))
        XCTAssertTrue(PhotoAlbums.isPhoto(photo(1, at: 0, kind: .attachment, mime: "image/heic")))
        XCTAssertFalse(PhotoAlbums.isPhoto(photo(1, at: 0, mime: AttachmentFormat.fallbackMime)), "no image hint")
        XCTAssertFalse(PhotoAlbums.isPhoto(photo(-3, at: 0)), "outgoing")
        XCTAssertFalse(PhotoAlbums.isPhoto(text(1, at: 0)))
    }
}
