// 첨부 보조(§9-4): ① 사진 준비 — 한도 안의 웹이 읽는 형식은 원본 그대로, HEIC 는 화질을 유지해 JPEG 로, 한도 초과만 줄이기(JPEG 품질 → 축소 반복)
// ② 파일을 그대로(한도 검사만) ③ 받은 첨부를 공유용 임시 파일로.
// 한도: file-v2 송신이 켜져 있으면 50 MiB(#499 4단계 결정 ②, 2026-11-12 — 원본 전송), 꺼져 있으면 v1 5 MiB. 공유 확장과 같은 규칙(ShareHandoff.maxFileBytes).
// 와이어 형식(원본 바이트·client_id 규칙)은 Core `AttachmentFormat`. 여기는 UIKit 이 필요한 앱 전용 코드 — Linux 스모크 목록에 넣지 말 것.
import Foundation
import FamilyMLSCore
#if canImport(UIKit)
import UIKit
#endif

enum AttachmentPreparer {
    static let limit = ShareHandoff.maxFileBytes()
    /// 축소 하한(긴 변). 이보다 작아져도 한도를 못 맞추면 포기한다(그런 사진은 없다고 봐도 된다 — 320px JPEG q0.3 ≈ 20 KB).
    static let minLongSide: CGFloat = 320
    /// 첫 품질 0.92 = HEIC → JPEG 변환에서 화질 유지(#499 결정 ②). 50 MiB 한도면 대개 여기서 끝난다. 한도를 못 맞추면 낮춰 간다.
    static let qualities: [CGFloat] = [0.92, 0.85, 0.7, 0.55, 0.4, 0.3]

    /// 파일: 한도 안이면 그대로, 아니면 nil(줄일 수 없다).
    static func prepareFile(_ data: Data) -> Data? { data.count <= limit ? data : nil }

    #if canImport(UIKit)
    /// 사진: 한도 안의 JPEG/PNG/GIF/WebP 는 원본 그대로(웹이 읽는 형식 — file-v2 면 50 MiB 까지 원본). HEIC(웹이 못 그림)나
    /// 한도 초과는 JPEG 로 다시 인코드하고(품질 0.92 부터), 그래도 크면 긴 변을 0.75 배씩 줄인다. 반환 nil = 디코드 실패 또는 줄여도 한도 초과.
    static func preparePhoto(_ data: Data, limit: Int = AttachmentPreparer.limit) -> Data? {
        let mime = AttachmentFormat.sniffMime(data)
        if data.count <= limit, ["image/jpeg", "image/png", "image/gif", "image/webp"].contains(mime) { return data }
        guard let image = UIImage(data: data) else { return nil }
        return shrink(image, limit: limit)
    }

    static func shrink(_ original: UIImage, limit: Int = AttachmentPreparer.limit) -> Data? {
        var image = original
        while true {
            for q in qualities {
                if let jpeg = image.jpegData(compressionQuality: q), jpeg.count <= limit { return jpeg }
            }
            let longSide = max(image.size.width, image.size.height) * image.scale
            guard longSide > minLongSide else { return nil }
            image = scaled(image, by: 0.75)
        }
    }

    private static func scaled(_ image: UIImage, by factor: CGFloat) -> UIImage {
        let size = CGSize(width: max(1, (image.size.width * image.scale * factor).rounded()),
                          height: max(1, (image.size.height * image.scale * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
    #endif
}

/// 「사진·동영상 보내기」 여러 개(오너 요청 2026-12-14, 동영상 2026-12-27): 선택 창에서 누른 순서대로 한 개씩 읽고 → 준비하고 → 보낸다.
/// 한꺼번에 읽지 않는다(원본 사진 여러 장을 동시에 메모리에 올리지 않게). 보내기는 `AppModel` 의 직렬 줄을 타므로 순서도 그대로다.
/// 한 장이 실패해도 나머지는 보낸다. 실패 안내는 다 끝난 뒤 한 번(`Report.message`) — 도중에 띄우면 다음 장의 성공 전송이
/// `lastError` 를 지워 안내가 사라진다.
@MainActor
enum PhotoBatch {
    /// 선택 창 상한 20장(오너 요청 2026-12-14, 처음 10장에서 올림). 공유 확장의 첨부 합계(`ShareHandoff.maxAttachments` 10)와는 따로다 —
    /// 그쪽은 확장 프로세스의 메모리 한도 안에서 맡김 파일을 한꺼번에 쓰지만, 여기는 앱이 한 장씩 읽고 보내므로 장 수가 메모리를 키우지 않는다.
    static let maxCount = 20

    struct Report: Equatable {
        var total = 0
        var unreadable = 0
        /// 줄여도 한도를 넘은 사진의 원래 크기(바이트).
        var tooLarge: [Int] = []
        /// 고른 것 중 동영상 수(보내지 못한 것 포함)와, 화질을 낮춰도 한도를 넘은 동영상 수.
        var videos = 0
        var tooLong = 0

        /// 끝난 뒤 띄울 안내(nil = 모두 보내기로 넘겼다). 한 장만 골랐으면 종전 단일 선택 문구 그대로.
        var message: String? {
            let failed = unreadable + tooLarge.count + tooLong
            guard failed > 0 else { return nil }
            if total == 1, videos == 1 { return tooLong > 0 ? Strings.attachVideoTooLong(limit: AttachmentPreparer.limit) : Strings.attachVideoFailed }
            if total == 1 { return unreadable > 0 ? Strings.attachPhotoUnreadable : Strings.attachmentTooLarge(tooLarge[0]) }
            return Strings.attachPhotosSkipped(total: total, unreadable: unreadable, tooLarge: tooLarge.count + tooLong, videos: videos > 0)
        }
    }

    /// `progress(n)` 은 n 번째(1부터) 것을 읽기 시작할 때 부른다. `video` = 동영상이면 바꾼 결과, 사진이면 nil(→ `load`·`prepare`).
    static func send<Item>(_ items: [Item],
                           video: (Item) async -> VideoPreparer.Outcome? = { _ in nil },
                           load: (Item) async -> Data?,
                           prepare: (Data) -> Data?,
                           send: (Data) async -> Void,
                           progress: (Int) -> Void = { _ in }) async -> Report {
        var report = Report(total: items.count)
        for (index, item) in items.enumerated() {
            progress(index + 1)
            if let outcome = await video(item) {
                report.videos += 1
                switch outcome {
                case .ready(let movie): await send(movie)
                case .tooLong: report.tooLong += 1
                case .failed: report.unreadable += 1
                }
                continue
            }
            guard let raw = await load(item) else { report.unreadable += 1; continue }
            guard let prepared = prepare(raw) else { report.tooLarge.append(raw.count); continue }
            await send(prepared)
        }
        return report
    }
}

/// 받은 첨부를 공유 시트에 넘길 임시 파일(앱 전용 tmp, 보호 등급 기본). 이름은 `AttachmentFormat.exportName`(#851): 보낸 쪽 이름 힌트
/// (file-v2 `name`)가 있으면 그 이름(내용과 확장자가 어긋나면 내용의 확장자를 덧붙인다), 없으면 웹과 같은 `attachment-<seq>.<ext>`.
/// `record.body` 는 **내용으로 정한** MIME 이어야 한다(v1 = 수신 때 sniff, file-v2 = 복호화한 바이트를 sniff 한 표시용 행).
/// 방마다 하위 폴더 — seq 는 방 안에서만 유일해 두 방의 같은 seq 가 서로 덮어쓰지 않게(#497). 보낸 이름은 방 안에서도 겹칠 수 있어
/// (`image.jpg` 두 장) seq 폴더를 하나 더 둔다. 파일 쓰기는 말풍선이 처음 준비될 때 한 번(`AttachmentPreviewCache`), body 에서 부르지 않는다.
enum AttachmentExport {
    static func temporaryURL(for record: MessageRecord, bytes override: Data? = nil, nameHint: String? = nil) -> URL? {
        guard let bytes = override ?? record.attachment else { return nil }
        let generated = AttachmentFormat.exportName(seq: record.seq, mime: record.body, nameHint: nil)
        let name = AttachmentFormat.exportName(seq: record.seq, mime: record.body, nameHint: nameHint)
        let folder = record.room.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "room"
        var directory = FileManager.default.temporaryDirectory.appendingPathComponent("hande-share", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
        if name != generated { directory = directory.appendingPathComponent(String(record.seq), isDirectory: true) }
        let url = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url, options: [.atomic])
            return url
        } catch {
            return nil
        }
    }
}
