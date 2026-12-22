// 첨부(§9-4): 모델의 내 첨부 기록·한도 거절(가짜 엔진 + 메모리 릴레이, AppModelTests.swift) + 사진 축소(UIKit) + 공유용 임시 파일.
// 와이어 규칙·수신 분기는 Core `SyncAttachmentTests` 가 덮는다.
import XCTest
import UIKit
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class AttachmentTests: XCTestCase {
    private func readyModel() async -> (AppModel, InMemoryRelay) {
        let relay = InMemoryRelay()
        var deps = AppModel.Dependencies(
            engineFactory: MemberFakeFactory(), stateStore: InMemoryStateStore(), messageStore: InMemoryMessageStore(),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "mom-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        deps.sendFileV2 = false   // 이 파일은 v1 첨부(file-v1-) 규칙을 고정한다 — v2 송신은 FileV2SendTests(#499 3단계 기본 켜짐)
        let model = AppModel(dependencies: deps)
        await model.bootstrap(); model.login(.bearer("t")); await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        return (model, relay)
    }

    func testTextSendStillRecordsATextRow() async throws {
        let (model, _) = await readyModel()
        guard case .sent(let clientId, _, _)? = await model.send(room: "family", text: "hi") else { return XCTFail("\(String(describing: model.lastError))") }
        XCTAssertFalse(AttachmentFormat.isAttachment(clientId: clientId))
        XCTAssertEqual(model.messages(room: "family").first?.record.kind, .text)
        XCTAssertEqual(model.messages(room: "family").first?.record.body, "hi")
    }

    static let jpegHead = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00])

    func testSendAttachmentRecordsOwnRowWithSniffedMime() async throws {
        let (model, relay) = await readyModel()
        let bytes = Self.jpegHead + Data(repeating: 7, count: 500)
        let outcome = await model.sendAttachment(room: "family", data: bytes)
        guard case .sent(let clientId, let seq, _)? = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertTrue(AttachmentFormat.isAttachment(clientId: clientId))
        XCTAssertNil(model.lastError)
        let mine = model.messages(room: "family")
        XCTAssertEqual(mine.map(\.id), [seq])
        XCTAssertEqual(mine.first?.record.kind, .attachment)
        XCTAssertEqual(mine.first?.record.body, "image/jpeg")
        XCTAssertNil(mine.first?.record.attachment, "the timeline carries heads only (#364 lazy loading)")
        XCTAssertEqual(mine.first?.attachmentBytes, bytes.count)
        XCTAssertEqual(model.attachment(room: "family", seq: seq), bytes, "the body is read on demand")
        XCTAssertNil(model.attachment(room: "family", seq: seq + 99))
        XCTAssertEqual(mine.first?.record.senderDevice, "mom-iphone-a1b2c3")
        let page = try await relay.getEvents(room: "family", device: "mom-iphone-a1b2c3", after: 0, limit: 10, ack: nil)
        XCTAssertEqual(page.events.map(\.clientId), [clientId], "the relay row carries the file-v1 id")
    }

    func testOversizeAttachmentIsRefusedBeforeSending() async {
        let (model, relay) = await readyModel()
        let outcome = await model.sendAttachment(room: "family", data: Data(count: AttachmentFormat.maxBytes + 1))
        XCTAssertNil(outcome)
        XCTAssertEqual(model.lastError, Strings.attachmentTooLarge(AttachmentFormat.maxBytes + 1, limit: AttachmentFormat.maxBytes))
        XCTAssertTrue(model.lastError?.contains("5 MiB") == true, "v1 경로 문구는 v1 한도(5 MiB)를 말한다")
        let page = try? await relay.getEvents(room: "family", device: "mom-iphone-a1b2c3", after: 0, limit: 10, ack: nil)
        XCTAssertEqual(page?.events.count ?? 0, 0)
    }

    // MARK: 사진 축소

    private func bigImage(side: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            // 압축이 잘 안 되는 잡음 패턴 — 한도 초과를 확실히 만든다.
            for y in stride(from: 0, to: Int(side), by: 4) {
                for x in stride(from: 0, to: Int(side), by: 4) {
                    UIColor(red: CGFloat((x * 7) % 255) / 255, green: CGFloat((y * 13) % 255) / 255, blue: CGFloat((x ^ y) % 255) / 255, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
    }

    func testPreparePhotoShrinksALargeImageUnderTheLimitAsJPEG() throws {
        // 한도를 작게 주입해(5 MiB 를 넘는 픽스처는 CI 에서 너무 무겁다) 축소 루프 자체를 검증한다.
        let limit = 200 * 1024
        let raw = try XCTUnwrap(bigImage(side: 2400).pngData())
        XCTAssertGreaterThan(raw.count, limit, "fixture must exceed the limit")
        let prepared = try XCTUnwrap(AttachmentPreparer.preparePhoto(raw, limit: limit))
        XCTAssertLessThanOrEqual(prepared.count, limit)
        XCTAssertEqual(AttachmentFormat.sniffMime(prepared), "image/jpeg")
        XCTAssertNotNil(UIImage(data: prepared))
    }

    func testPreparePhotoKeepsASmallJPEGUntouched() {
        let small = Self.jpegHead + Data(repeating: 0, count: 100)
        XCTAssertEqual(AttachmentPreparer.preparePhoto(small), small, "no re-encode when already small and web-readable")
    }

    func testPreparePhotoRejectsGarbage() {
        XCTAssertNil(AttachmentPreparer.preparePhoto(Data(repeating: 0x42, count: 1024), limit: 100), "not an image and over the limit")
    }

    func testPrepareFileOnlyChecksTheLimit() {
        let limit = AttachmentPreparer.limit
        XCTAssertEqual(AttachmentPreparer.prepareFile(Data(count: limit))?.count, limit)
        XCTAssertNil(AttachmentPreparer.prepareFile(Data(count: limit + 1)))
    }

    // MARK: #499 4단계 결정 ② — file-v2 송신이면 50 MiB 원본

    func testPreparerLimitFollowsTheSendSwitchLikeTheShareExtension() {
        XCTAssertEqual(AttachmentPreparer.limit, ShareHandoff.maxFileBytes())
        XCTAssertEqual(ShareHandoff.maxFileBytes(fileV2: true), FileV2Format.maxFileBytes)
        XCTAssertEqual(ShareHandoff.maxFileBytes(fileV2: false), AttachmentFormat.maxBytes)
        if FileV2Format.sendDefault { XCTAssertEqual(AttachmentPreparer.limit, 50 * 1024 * 1024) }
    }

    func testPreparePhotoSendsAJPEGOverTheV1LimitAsTheOriginal() throws {
        try XCTSkipUnless(FileV2Format.sendDefault, "v1 송신 모드에서는 5 MiB 로 줄인다")
        let original = Self.jpegHead + Data(repeating: 0x5a, count: AttachmentFormat.maxBytes + 1024)
        XCTAssertEqual(AttachmentPreparer.preparePhoto(original), original, "웹이 읽는 형식은 한도(50 MiB) 안이면 다시 인코드하지 않는다")
    }

    func testFileV2TooLargeMessageNamesTheFileV2Limit() {
        let text = Strings.attachmentTooLarge(FileV2Format.maxFileBytes + 1, limit: FileV2Format.maxFileBytes)
        XCTAssertTrue(text.contains("50 MiB"))
        XCTAssertFalse(text.contains("줄이지만"), "file-v2 는 사진을 줄이지 않는다")
    }

    // MARK: 공유용 임시 파일

    func testTemporaryExportUsesWebNamingAndExtension() throws {
        let record = MessageRecord(room: "family", seq: 42, senderDevice: "dad-pc", clientId: AttachmentFormat.newClientId(), kind: .attachment,
                                   body: "application/pdf", attachment: Data("%PDF-1.7".utf8), receivedAt: Date(), decryptedBy: .app)
        let url = try XCTUnwrap(AttachmentExport.temporaryURL(for: record))
        XCTAssertEqual(url.lastPathComponent, "attachment-42.pdf")
        XCTAssertEqual(try Data(contentsOf: url), Data("%PDF-1.7".utf8))
        XCTAssertNil(AttachmentExport.temporaryURL(for: MessageRecord(room: "family", seq: 1, senderDevice: "dad-pc", clientId: "c", kind: .text,
                                                                        body: "hi", attachment: nil, receivedAt: Date(), decryptedBy: .app)))
    }

    /// #497: 방마다 하위 폴더 — 두 방의 같은 seq 가 서로의 공유 파일을 덮어쓰지 않는다(이름 규칙은 웹과 같다).
    func testTemporaryExportSeparatesRooms() throws {
        func record(_ room: String, _ body: String) -> MessageRecord {
            MessageRecord(room: room, seq: 7, senderDevice: "dad-pc", clientId: AttachmentFormat.newClientId(), kind: .attachment,
                          body: "application/pdf", attachment: Data(body.utf8), receivedAt: Date(), decryptedBy: .app)
        }
        let a = try XCTUnwrap(AttachmentExport.temporaryURL(for: record("family", "A")))
        let b = try XCTUnwrap(AttachmentExport.temporaryURL(for: record("family-acc", "B")))
        XCTAssertEqual(a.lastPathComponent, "attachment-7.pdf")
        XCTAssertEqual(b.lastPathComponent, "attachment-7.pdf")
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(try Data(contentsOf: a), Data("A".utf8))
        XCTAssertEqual(try Data(contentsOf: b), Data("B".utf8))
    }

    /// #851: 보낸 쪽 이름 힌트(file-v2 `name`)가 있으면 그 이름으로 내보낸다. 같은 방의 같은 이름 두 개는 seq 폴더로 갈린다.
    func testTemporaryExportUsesTheSenderNameAndKeepsSameNamesApart() throws {
        func record(_ seq: Int64, _ mime: String, _ body: String) -> MessageRecord {
            MessageRecord(room: "family", seq: seq, senderDevice: "dad-pc", clientId: FileV2Format.newClientId(), kind: .attachment,
                          body: mime, attachment: Data(body.utf8), receivedAt: Date(), decryptedBy: .app)
        }
        let name = "교육자료 (1).pptx"
        let a = try XCTUnwrap(AttachmentExport.temporaryURL(for: record(8, AttachmentFormat.pptxMime, "A"), nameHint: name))
        let b = try XCTUnwrap(AttachmentExport.temporaryURL(for: record(9, AttachmentFormat.pptxMime, "B"), nameHint: name))
        XCTAssertEqual(a.lastPathComponent, name)
        XCTAssertEqual(b.lastPathComponent, name)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(try Data(contentsOf: a), Data("A".utf8))
        XCTAssertEqual(try Data(contentsOf: b), Data("B".utf8))
        // 내용은 PDF 인데 이름이 .html — QuickLook 이 PDF 로 열도록 내용의 확장자가 붙는다.
        let c = try XCTUnwrap(AttachmentExport.temporaryURL(for: record(10, "application/pdf", "%PDF-1.7"), nameHint: "계약서.html"))
        XCTAssertEqual(c.lastPathComponent, "계약서.html.pdf")
        XCTAssertEqual(c.pathExtension, "pdf")
        // 경로 조각은 마지막 것만 — 공유 폴더 밖으로 나가지 않는다. 쓸 수 없는 이름은 종전 이름.
        let d = try XCTUnwrap(AttachmentExport.temporaryURL(for: record(11, "application/pdf", "%PDF-1.7"), nameHint: "../../../evil.pdf"))
        XCTAssertEqual(d.lastPathComponent, "evil.pdf")
        XCTAssertTrue(d.deletingLastPathComponent().path.hasSuffix("/hande-share/family/11"), d.path)
        let e = try XCTUnwrap(AttachmentExport.temporaryURL(for: record(12, "application/pdf", "%PDF-1.7"), nameHint: ".hidden"))
        XCTAssertEqual(e.lastPathComponent, "attachment-12.pdf")
        XCTAssertTrue(e.deletingLastPathComponent().path.hasSuffix("/hande-share/family"), e.path)
    }

    /// #1140: PDF 카드 — 보낸 쪽 이름이 있으면 그 이름, 없거나 빈 이름이면 「PDF 파일」. 아래 줄은 「PDF · 크기」.
    func testPDFCardShowsTheSenderName() {
        let pdf = "application/pdf"
        XCTAssertEqual(Strings.attachmentName("시험-12쪽.pdf", mime: pdf), "시험-12쪽.pdf")
        XCTAssertEqual(Strings.attachmentName(nil, mime: pdf), "PDF 파일")
        XCTAssertEqual(Strings.attachmentName("", mime: pdf), Strings.attachmentName(nil, mime: pdf))
        XCTAssertTrue(Strings.attachmentDetail(3_345_347, mime: pdf, name: "시험-12쪽.pdf").hasPrefix("PDF · "))
        XCTAssertTrue(Strings.attachmentDetail(3_345_347, mime: pdf, name: nil).hasPrefix("PDF · "))
    }

    /// #851: 파일 줄 — 이름이 있으면 이름과 크기, 없으면 내용으로 정한 종류까지(OOXML 은 긴 MIME 대신 짧은 이름).
    func testFileLineShowsTheSenderNameOrTheSniffedKind() {
        XCTAssertEqual(Strings.attachmentName("교육자료.pptx", mime: AttachmentFormat.pptxMime), "교육자료.pptx")
        XCTAssertEqual(Strings.attachmentDetail(97_000, mime: AttachmentFormat.pptxMime, name: "교육자료.pptx"), Strings.fileSize(97_000))
        XCTAssertEqual(Strings.attachmentName(nil, mime: AttachmentFormat.pptxMime), "파일")
        let unnamed = Strings.attachmentDetail(97_000, mime: AttachmentFormat.pptxMime, name: nil)
        XCTAssertTrue(unnamed.hasSuffix(" · PowerPoint"), unnamed)
        XCTAssertTrue(Strings.attachmentDetail(10, mime: "application/x-thing", name: "").hasSuffix(" · application/x-thing"))
    }

    /// 방 목록의 미리보기와 「내 마지막 말」의 한 줄 — PDF 와 문서를 「사진」이라고 하지 않는다.
    func testOneLineKindNamesWhatWasSent() {
        XCTAssertEqual(Strings.attachmentKind(mime: "image/jpeg"), "사진")
        XCTAssertEqual(Strings.attachmentKind(mime: "application/pdf"), "PDF 파일")
        XCTAssertEqual(Strings.attachmentKind(mime: AttachmentFormat.pptxMime), "파일")
    }

    /// #497: 말풍선 미리보기는 축소 디코드 — 긴 변이 말풍선 최대 × 배율을 넘지 않고, 가로세로 비는 지킨다.
    func testThumbnailIsDownsampledForTheBubble() throws {
        let size = CGSize(width: 3000, height: 2000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.orange.setFill(); context.fill(CGRect(origin: .zero, size: size))
        }
        let jpeg = try XCTUnwrap(big.jpegData(compressionQuality: 0.8))
        let thumb = try XCTUnwrap(AttachmentThumbnail.make(jpeg, scale: 3))
        let pixels = CGSize(width: thumb.size.width * thumb.scale, height: thumb.size.height * thumb.scale)
        XCTAssertLessThanOrEqual(max(pixels.width, pixels.height), AttachmentThumbnail.maxPoints * 3 + 1)
        XCTAssertEqual(pixels.width / pixels.height, 1.5, accuracy: 0.02)
        XCTAssertNil(AttachmentThumbnail.make(Data("not an image".utf8), scale: 3))
    }

    /// #497: 준비물은 방·seq 마다 한 번 — 다시 만들어진 말풍선은 캐시로 첫 프레임부터 실제 높이다.
    func testPreviewCacheKeepsPreparedPreviewPerRoomAndSeq() async throws {
        let cache = AttachmentPreviewCache(countLimit: 10)
        let record = MessageRecord(room: "family", seq: 9, senderDevice: "dad-pc", clientId: AttachmentFormat.newClientId(), kind: .attachment,
                                   body: "application/pdf", attachment: nil, receivedAt: Date(), decryptedBy: .app)
        XCTAssertNil(cache.preview(room: "family", seq: 9))
        let made = await cache.prepare(record: record, bytes: Data("%PDF-1.7".utf8), scale: 2)
        XCTAssertNil(made.thumbnail, "not an image: file bubble")
        XCTAssertNotNil(made.shareURL)
        XCTAssertEqual(cache.preview(room: "family", seq: 9)?.shareURL, made.shareURL)
        XCTAssertNil(cache.preview(room: "family-acc", seq: 9), "keyed by room too")
        XCTAssertEqual(made.size, 8, "carries the real byte count")
        XCTAssertEqual(made.mime, "application/pdf")
        XCTAssertEqual(AttachmentPreviewCache.cost(of: made), 1, "no bitmap — minimal cost")
    }

    /// 오너 요청(2026-10-27): 사진을 크게(가로 280 · 세로 360pt), 테두리는 최소로 — 말풍선 모서리까지 사진이 채운다.
    /// 축소 비트맵 비용은 픽셀 바이트로 센다.
    func testLargerPhotoBubbleAndBitmapCost() throws {
        XCTAssertEqual(AttachmentThumbnail.maxWidth, 280)
        XCTAssertEqual(AttachmentThumbnail.maxHeight, 360)
        XCTAssertEqual(AttachmentThumbnail.maxPoints, max(AttachmentThumbnail.maxWidth, AttachmentThumbnail.maxHeight))
        XCTAssertEqual(AttachmentThumbnail.cornerRadius, Hande.bubbleRadius)
        let size = CGSize(width: 1200, height: 1600)   // 세로 사진
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let tall = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill(); context.fill(CGRect(origin: .zero, size: size))
        }
        let thumb = try XCTUnwrap(AttachmentThumbnail.make(try XCTUnwrap(tall.jpegData(compressionQuality: 0.8)), scale: 3))
        let pixels = CGSize(width: thumb.size.width * thumb.scale, height: thumb.size.height * thumb.scale)
        XCTAssertEqual(max(pixels.width, pixels.height), AttachmentThumbnail.maxPoints * 3, accuracy: 2, "long side = 360pt × 3")
        let cost = AttachmentPreviewCache.cost(of: AttachmentPreview(thumbnail: thumb, shareURL: nil))
        XCTAssertGreaterThanOrEqual(cost, Int(pixels.width * pixels.height) * 4 - 64, "RGBA bytes")
    }

    /// PDF 카드(오너 요청 2026-11-06): 첫 장 미리보기 비트맵도 캐시 비용에 든다 — 사진과 같은 바이트 상한으로 묶이게.
    func testPreviewCostCountsThePDFFirstPage() throws {
        // 크기·형식이 확정되는 RGBA 비트맵(렌더러 이미지는 내부 표현이 OS 마다 달라 바이트 수를 가정하지 않는다).
        let width = Int(PDFFirstPage.cardWidth) * 3, height = Int(PDFFirstPage.pageHeight) * 3
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(context.makeImage())
        let page = UIImage(cgImage: cg)
        let none = AttachmentPreviewCache.cost(of: AttachmentPreview(thumbnail: nil, shareURL: nil, mime: "application/pdf"))
        let withPage = AttachmentPreviewCache.cost(of: AttachmentPreview(thumbnail: nil, shareURL: nil, mime: "application/pdf",
                                                                         pdfFirstPage: page))
        XCTAssertEqual(none, 1)
        XCTAssertEqual(withPage, cg.bytesPerRow * cg.height, "first page bitmap bytes")
        XCTAssertGreaterThanOrEqual(withPage, width * height * 4, "RGBA")
    }

    // MARK: - 「사진 보내기」 여러 장(PhotoBatch, 오너 요청 2026-12-14)

    /// 앱 안 「사진 보내기」는 20장(오너 요청 2026-12-14). 공유 확장의 첨부 합계(10)는 따로 그대로다.
    func testPhotoBatchLimitIsTwentyAndSeparateFromTheShareExtension() {
        XCTAssertEqual(PhotoBatch.maxCount, 20)
        XCTAssertEqual(ShareHandoff.maxAttachments, 10, "the share extension keeps its own limit")
    }

    /// 20장 묶음: 말풍선은 앞 4장 + 「+16」, 고른 순서대로 20장을 모두 보낸다.
    func testPhotoBatchSendsTwentyInOrder() async {
        let photos = (1...PhotoBatch.maxCount).map { Data(repeating: UInt8($0), count: $0) }
        var sent: [Data] = []
        let report = await PhotoBatch.send(photos, load: { $0 }, prepare: { $0 }, send: { sent.append($0) })
        XCTAssertEqual(sent, photos)
        XCTAssertNil(report.message)
        XCTAssertEqual(Strings.photoAlbumMore(PhotoBatch.maxCount - PhotoAlbums.previewCount), "+16")
    }

    /// 누른 순서대로 한 장씩: 못 읽은 장·한도를 넘은 장은 건너뛰고 나머지는 보낸다. 안내는 끝난 뒤 한 번(요약 문구).
    func testPhotoBatchSendsInPickedOrderAndSkipsFailures() async {
        let bytes = (1...4).map { Data(repeating: UInt8($0), count: $0 * 10) }
        var sent: [Data] = []
        var steps: [Int] = []
        let report = await PhotoBatch.send(
            Array(0..<4),
            load: { $0 == 1 ? nil : bytes[$0] },              // 둘째 장: 읽지 못함
            prepare: { $0 == bytes[2] ? nil : $0 },            // 셋째 장: 줄여도 한도 초과
            send: { sent.append($0) },
            progress: { steps.append($0) })
        XCTAssertEqual(sent, [bytes[0], bytes[3]], "the rest are sent, in the picked order")
        XCTAssertEqual(steps, [1, 2, 3, 4])
        XCTAssertEqual(report, PhotoBatch.Report(total: 4, unreadable: 1, tooLarge: [bytes[2].count]))
        XCTAssertEqual(report.message, Strings.attachPhotosSkipped(total: 4, unreadable: 1, tooLarge: 1))
        XCTAssertEqual(report.message, "고른 사진 4장 중 2장은 보내지 못했습니다(읽지 못함 1장 · 한도 초과 1장). 나머지는 보냈습니다.")
    }

    /// 한 장만 골랐으면 종전 단일 선택 문구 그대로. 모두 넘기면 안내 없음.
    func testPhotoBatchMessages() {
        XCTAssertNil(PhotoBatch.Report(total: 3).message)
        XCTAssertEqual(PhotoBatch.Report(total: 1, unreadable: 1).message, Strings.attachPhotoUnreadable)
        XCTAssertEqual(PhotoBatch.Report(total: 1, tooLarge: [123_456_789]).message, Strings.attachmentTooLarge(123_456_789))
        XCTAssertEqual(PhotoBatch.Report(total: 2, unreadable: 2).message, "고른 사진 2장을 모두 보내지 못했습니다(읽지 못함 2장).")
        XCTAssertEqual(PhotoBatch.Report(total: 3, tooLarge: [1]).message,
                       "고른 사진 3장 중 1장은 보내지 못했습니다(한도 초과 1장). 나머지는 보냈습니다.")
        XCTAssertEqual(Strings.attachPhotosProgress(2, 5), "사진 보내는 중 2/5…")
    }

    /// 실제 전송 경로(가짜 엔진 + 메모리 릴레이): 여러 장이 고른 순서대로 내 기록·릴레이에 하나씩 남는다.
    func testPhotoBatchThroughTheModelKeepsThePickedOrder() async throws {
        let (model, relay) = await readyModel()
        let photos = (1...3).map { Self.jpegHead + Data(repeating: UInt8($0), count: 200 + $0) }
        let report = await PhotoBatch.send(photos, load: { $0 }, prepare: { $0 },
                                           send: { _ = await model.sendAttachment(room: "family", data: $0) })
        XCTAssertNil(report.message)
        XCTAssertNil(model.lastError)
        let mine = model.messages(room: "family")
        XCTAssertEqual(mine.count, 3)
        XCTAssertEqual(mine.compactMap { model.attachment(room: "family", seq: $0.id) }, photos, "timeline order = picked order")
        let page = try await relay.getEvents(room: "family", device: "mom-iphone-a1b2c3", after: 0, limit: 10, ack: nil)
        XCTAssertEqual(page.events.count, 3)
        XCTAssertTrue(page.events.allSatisfy { AttachmentFormat.isAttachment(clientId: $0.clientId) })
    }

    // MARK: - 사진 묶음 말풍선(PhotoAlbumBubble, 오너 요청 2026-12-14)

    /// 2장 나란히 · 3장 위 1 + 아래 2 · 4장 이상 2×2(앞 4장만 — 나머지는 넷째 칸 「+N」).
    func testPhotoAlbumBubbleLayout() {
        XCTAssertEqual(PhotoAlbumBubble.rows(count: 2), [[0, 1]])
        XCTAssertEqual(PhotoAlbumBubble.rows(count: 3), [[0], [1, 2]])
        XCTAssertEqual(PhotoAlbumBubble.rows(count: 4), [[0, 1], [2, 3]])
        XCTAssertEqual(PhotoAlbumBubble.rows(count: 10), [[0, 1], [2, 3]])
        let w = PhotoAlbumBubble.width, s = PhotoAlbumBubble.spacing
        XCTAssertEqual(w, AttachmentThumbnail.maxWidth, "same width as a single photo bubble")
        XCTAssertEqual(PhotoAlbumBubble.height(count: 2, width: w), (w - s) / 2, accuracy: 0.001)
        XCTAssertEqual(PhotoAlbumBubble.height(count: 3, width: w), w / 2 + s + (w - s) / 2, accuracy: 0.001)
        XCTAssertEqual(PhotoAlbumBubble.height(count: 10, width: w), w, accuracy: 0.001, "2×2 squares → a square bubble")
        XCTAssertLessThanOrEqual(PhotoAlbumBubble.height(count: 10, width: w), AttachmentThumbnail.maxHeight,
                                 "never taller than one portrait photo bubble — 10 photos take one bubble's height")
    }

    func testPhotoAlbumStrings() {
        XCTAssertEqual(Strings.photoAlbumLabel(7), "사진 7장")
        XCTAssertEqual(Strings.photoAlbumMore(6), "+6")
        XCTAssertEqual(Strings.photoAlbumHint, "눌러서 모두 보기")
    }
}
