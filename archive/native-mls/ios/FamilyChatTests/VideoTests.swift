// 동영상 보내기(#1263, 오너 요청 2026-12-27): 실제 변환(AVFoundation, 시뮬레이터)과 여러 개 보내기·카드·문구.
// `Fixtures/sample-video.mov` = 이 시험용으로 만든 3초짜리 1920×1080 H.264 + AAC. 위치 표식(+37.5000+127.0000/)을 일부러 넣었다.
import XCTest
import AVFoundation
import UniformTypeIdentifiers
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class VideoTests: XCTestCase {
    private func sample() throws -> URL {
        try XCTUnwrap(Bundle(for: VideoTests.self).url(forResource: "sample-video", withExtension: "mov"))
    }

    private func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("hande-video-") }
    }

    /// 1080p `.mov` → 720p H.264 `.mp4`: 길이와 소리가 그대로고, 위치가 빠지고, 임시 파일이 남지 않는다.
    func testConvertsToAShareableMP4WithoutLocation() async throws {
        let url = try sample()
        XCTAssertNotNil(try Data(contentsOf: url).range(of: Data("+37.5000".utf8)), "the fixture carries a location")
        let before = try leftovers()
        guard case .ready(let data) = await VideoPreparer.prepare(AVURLAsset(url: url)) else { return XCTFail("not converted") }
        XCTAssertEqual(AttachmentFormat.sniffMime(data), AttachmentFormat.videoMime)
        XCTAssertEqual(AttachmentFormat.sendName(data), "동영상.mp4")
        XCTAssertNil(data.range(of: Data("+37.5000".utf8)), "the location is not sent")
        XCTAssertEqual(try leftovers(), before)

        let copy = VideoPreparer.temporaryURL(pathExtension: "mp4")
        defer { try? FileManager.default.removeItem(at: copy) }
        try data.write(to: copy)
        let result = AVURLAsset(url: copy)
        let video = try await result.loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(video.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 1280, height: 720))
        let formats = try await XCTUnwrap(video.first).load(.formatDescriptions)
        XCTAssertEqual(formats.map(CMFormatDescriptionGetMediaSubType), [kCMVideoCodecType_H264])
        let audio = try await result.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)
        let duration = try await result.load(.duration)
        XCTAssertEqual(duration.seconds, 3, accuracy: 0.15, "never cut short")
    }

    /// 한도가 빠듯하면 화질을 낮춰 맞추고(길이는 그대로), 어떤 단계로도 못 맞추면 보내지 않는다.
    func testLowersTheQualityToFitAndRefusesWhatCannotFit() async throws {
        let asset = AVURLAsset(url: try sample())
        guard case .ready(let best) = await VideoPreparer.prepare(asset) else { return XCTFail("not converted") }
        let limit = best.count - 1
        guard case .ready(let smaller) = await VideoPreparer.prepare(asset, limit: limit) else { return XCTFail("a lower step fits") }
        XCTAssertLessThanOrEqual(smaller.count, limit)
        let copy = VideoPreparer.temporaryURL(pathExtension: "mp4")
        defer { try? FileManager.default.removeItem(at: copy) }
        try smaller.write(to: copy)
        let duration = try await AVURLAsset(url: copy).load(.duration)
        XCTAssertEqual(duration.seconds, 3, accuracy: 0.15, "smaller, not shorter")
        let refused = await VideoPreparer.prepare(asset, limit: 100)
        XCTAssertEqual(refused, .tooLong)
    }

    func testBrokenVideoFails() async throws {
        let url = VideoPreparer.temporaryURL(pathExtension: "mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 0x42, count: 4096).write(to: url)
        let outcome = await VideoPreparer.prepare(AVURLAsset(url: url))
        XCTAssertEqual(outcome, .failed)
    }

    func testStepsWorthTryingAndWhatCountsAsAVideo() {
        XCTAssertTrue(VideoPreparer.worthTrying(estimate: 0, limit: 100), "unknown → try")
        XCTAssertTrue(VideoPreparer.worthTrying(estimate: 200, limit: 100))
        XCTAssertFalse(VideoPreparer.worthTrying(estimate: 201, limit: 100))
        XCTAssertTrue(VideoPreparer.isVideo([.quickTimeMovie]))
        XCTAssertTrue(VideoPreparer.isVideo([.mpeg4Movie, .quickTimeMovie]))
        XCTAssertFalse(VideoPreparer.isVideo([.heic, .quickTimeMovie]), "a Live Photo is a photo")
        XCTAssertFalse(VideoPreparer.isVideo([.jpeg]))
        XCTAssertFalse(VideoPreparer.isVideo([]))
    }

    /// 사진과 동영상을 섞어 골라도 고른 순서대로 간다. 동영상은 사진 준비(`load`·`prepare`)를 거치지 않는다.
    func testMixedBatchKeepsThePickedOrder() async {
        let outcomes: [Int: VideoPreparer.Outcome] = [1: .ready(Data("video".utf8)), 2: .tooLong, 3: .failed]
        var sent: [String] = [], loaded: [Int] = []
        let report = await PhotoBatch.send(
            Array(0..<5),
            video: { outcomes[$0] },
            load: { loaded.append($0); return Data("photo\($0)".utf8) },
            prepare: { $0 },
            send: { sent.append(String(decoding: $0, as: UTF8.self)) })
        XCTAssertEqual(sent, ["photo0", "video", "photo4"])
        XCTAssertEqual(loaded, [0, 4])
        XCTAssertEqual(report, PhotoBatch.Report(total: 5, unreadable: 1, videos: 3, tooLong: 1))
        XCTAssertEqual(report.message, "고른 사진·동영상 5개 중 2개는 보내지 못했습니다(읽지 못함 1개 · 한도 초과 1개). 나머지는 보냈습니다.")
    }

    func testWords() {
        XCTAssertEqual(PhotoBatch.Report(total: 1, videos: 1, tooLong: 1).message, Strings.attachVideoTooLong(limit: AttachmentPreparer.limit))
        XCTAssertEqual(PhotoBatch.Report(total: 1, unreadable: 1, videos: 1).message, Strings.attachVideoFailed)
        XCTAssertNil(PhotoBatch.Report(total: 2, videos: 2).message)
        XCTAssertEqual(PhotoBatch.Report(total: 2, unreadable: 2, videos: 1).message, "고른 사진·동영상 2개를 모두 보내지 못했습니다(읽지 못함 2개).")
        XCTAssertEqual(Strings.attachPhotosProgress(2, 5, videos: true), "사진·동영상 보내는 중 2/5…")
        XCTAssertEqual([0.4, 7, 59.6, 750, 3723].map(Strings.videoLength), ["0:00", "0:07", "1:00", "12:30", "1:02:03"])
        XCTAssertEqual(Strings.attachmentKind(mime: "video/mp4"), "동영상")
        XCTAssertEqual(Strings.attachmentName(nil, mime: "video/mp4"), "동영상")
        XCTAssertFalse(Strings.attachmentDetail(2_000_000, mime: "video/mp4", name: nil).contains("video/mp4"))
    }

    /// 받은 동영상의 준비물: 사진으로 다루지 않고, 재생할 파일과 첫 화면을 만든다.
    func testReceivedVideoIsPreparedForPlaying() async throws {
        let bytes = try Data(contentsOf: try sample())
        let record = MessageRecord(room: "video-room", seq: 5, senderDevice: "dad-pc", clientId: AttachmentFormat.newClientId(), kind: .attachment,
                                   body: AttachmentFormat.sniffMime(bytes), attachment: nil, receivedAt: Date(), decryptedBy: .app)
        let made = await AttachmentPreviewCache(countLimit: 4).prepare(record: record, bytes: bytes, scale: 2, nameHint: AttachmentFormat.sendName(bytes))
        XCTAssertNil(made.thumbnail)
        XCTAssertEqual(made.name, "동영상.mov")
        XCTAssertEqual(made.shareURL?.lastPathComponent, "동영상.mov")
        let poster = try XCTUnwrap(made.videoPoster, "first frame from the system thumbnail service")
        XCTAssertEqual(poster.size.width / poster.size.height, 16.0 / 9.0, accuracy: 0.05)
    }
}
