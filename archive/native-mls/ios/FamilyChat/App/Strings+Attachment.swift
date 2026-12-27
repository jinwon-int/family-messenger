// 첨부(§9-4 "≤256 KiB 첨부") 화면 문구. 앱 전용 — NSE 소스 목록(project.yml)에 넣지 말 것. 한도 초과 문구는 Strings.attachmentTooLarge(AppModel 공용).
import Foundation
import FamilyMLSCore

extension Strings {
    static let attachMenu = "첨부"
    static let attachPhoto = "사진·동영상 보내기"
    static let attachFile = "파일 보내기"
    /// #947: 「+」 메뉴의 카메라 — 시스템 카메라로 한 장 찍어 바로 보낸다(카메라가 있는 기기에서만 보인다).
    static let attachCamera = "사진 찍기"
    static let attachCameraUnreadable = "찍은 사진을 읽지 못했습니다. 다시 찍어 주세요."
    static let attachPreparing = "첨부 준비 중…"
    static let attachPhotoUnreadable = "사진을 읽지 못했습니다. 다른 사진을 골라 주세요."
    /// 동영상(오너 요청 2026-12-27, `VideoPreparer`): 보내기 전에 줄이는 동안. 다른 앱으로 가면 iOS 가 변환을 끊는다.
    static let attachVideoPreparing = "동영상 준비 중… 끝날 때까지 이 화면을 열어 두세요."
    static let attachVideoFailed = "동영상을 준비하지 못했습니다. 이 화면을 열어 둔 채로 다시 보내 주세요."
    static func attachVideoTooLong(limit: Int) -> String {
        "동영상이 너무 깁니다. 화질을 낮춰도 \(limit / (1024 * 1024)) MiB를 넘습니다. 사진 앱에서 잘라서 다시 보내 주세요."
    }
    /// 「사진·동영상 보내기」 여러 개(`PhotoBatch`): 보내는 동안 작성창 위 한 줄.
    static func attachPhotosProgress(_ current: Int, _ total: Int, videos: Bool = false) -> String {
        "\(videos ? "사진·동영상" : "사진") 보내는 중 \(current)/\(total)…"
    }
    /// 여러 장 중 일부(또는 전부)를 보내지 못했다 — 다 끝난 뒤 한 번. 한 장만 골랐으면 종전 문구(attachPhotoUnreadable · attachmentTooLarge).
    static func attachPhotosSkipped(total: Int, unreadable: Int, tooLarge: Int, videos: Bool = false) -> String {
        let noun = videos ? "사진·동영상" : "사진", unit = videos ? "개" : "장"
        var reasons: [String] = []
        if unreadable > 0 { reasons.append("읽지 못함 \(unreadable)\(unit)") }
        if tooLarge > 0 { reasons.append("한도 초과 \(tooLarge)\(unit)") }
        let why = reasons.joined(separator: " · ")
        let failed = unreadable + tooLarge
        return failed >= total
            ? "고른 \(noun) \(total)\(unit)\(videos ? "를" : "을") 모두 보내지 못했습니다(\(why))."
            : "고른 \(noun) \(total)\(unit) 중 \(failed)\(unit)\(videos ? "는" : "은") 보내지 못했습니다(\(why)). 나머지는 보냈습니다."
    }
    static let attachFileUnreadable = "파일을 읽지 못했습니다."
    static let attachmentImage = "사진"
    static let attachmentVideo = "동영상"
    static let attachmentVideoOpen = "동영상 재생"
    /// 사진 묶음 말풍선(오너 요청 2026-12-14, `PhotoAlbumBubble`): 접근성 이름 · 전체 보기 창 제목 · 넷째 칸의 남은 장 수 · 누르면.
    static func photoAlbumLabel(_ count: Int) -> String { "사진 \(count)장" }
    static func photoAlbumMore(_ count: Int) -> String { "+\(count)" }
    static let photoAlbumHint = "눌러서 모두 보기"
    /// 사진 보관함 선택 창(오너 요청 2026-12-14, `PhotoLibraryPicker` — 끌어서 여러 장 고르기. 동영상은 2026-12-27 부터).
    static let libraryPickerTitle = "사진·동영상 선택"
    static func libraryPickerCount(_ count: Int, _ limit: Int) -> String { "\(count)/\(limit)" }
    static func libraryPickerSend(_ count: Int) -> String { count > 0 ? "보내기 \(count)" : "보내기" }
    static let libraryPickerCancel = "취소"
    static let libraryPickerLimited = "「선택한 사진만」 허용해서 고른 것만 보입니다."
    static let libraryPickerMore = "더 고르기"
    static let libraryPickerEmpty = "보낼 수 있는 사진·동영상이 없습니다."
    static func libraryPickerFull(_ limit: Int) -> String { "한 번에 \(limit)개까지 고를 수 있습니다." }
    static func libraryPickerSelected(_ number: Int) -> String { "선택됨, \(number)번째" }
    static let libraryPickerItemHint = "눌러서 고르기. 옆으로 끌면 여러 개를 한꺼번에 고릅니다."
    /// 동영상 칸의 길이(왼쪽 아래) — `0:07` · `12:30` · `1:02:03`.
    static func videoLength(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
    /// 받거나 열지 못했다(만료·권한·변조·네트워크) — 웹과 같은 말. 아래에 「다시 불러오기」.
    static let photoFailed = "사진을 불러오지 못했습니다"
    static let attachmentFailed = "첨부를 불러오지 못했습니다"
    static let attachmentReload = "다시 불러오기"
    /// 파일 줄과 PDF 카드의 이름(#851 · #1140): 보낸 쪽 이름 힌트(file-v2 `name`), 없으면 「파일」 · 「PDF 파일」 · 「동영상」.
    static func attachmentName(_ name: String?, mime: String) -> String {
        if let name, !name.isEmpty { return name }
        if AttachmentFormat.isVideo(mime: mime) { return attachmentVideo }
        return AttachmentFormat.isPDF(mime: mime) ? "PDF 파일" : "파일"
    }
    /// 이름을 쓰지 않는 한 줄(방 목록의 미리보기 · 「내 마지막 말」): 「사진」 · 「동영상」 · 「PDF 파일」 · 「파일」.
    static func attachmentKind(mime: String) -> String {
        AttachmentFormat.isImage(mime: mime) ? attachmentImage : attachmentName(nil, mime: mime)
    }
    /// 이름 아래 작은 줄: 크기. PDF 는 종류를 앞에 붙이고, 이름을 모르는 파일은 종류(내용으로 정한 것)를 뒤에 붙인다.
    static func attachmentDetail(_ bytes: Int, mime: String, name: String?) -> String {
        if AttachmentFormat.isPDF(mime: mime) { return "PDF · \(fileSize(bytes))" }
        if AttachmentFormat.isVideo(mime: mime) { return fileSize(bytes) }   // 이름이 이미 「동영상」이라고 말한다
        if let name, !name.isEmpty { return fileSize(bytes) }
        return "\(fileSize(bytes)) · \(AttachmentFormat.typeLabel(mime: mime))"
    }
    static func fileSize(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
    static let attachmentSave = "저장·공유"
    static let attachmentPDFOpen = "PDF 보기"
    /// alert-refs-v1: 플릿 알림의 `#번호` 를 눌렀는데 원래 알림이 지금 불러온 화면에 없다.
    static let alertRefMissing = "원래 알림이 이 화면에 없습니다"
    /// 전체 화면 사진 보기(사진 탭). 닫기는 한 번 탭(VoiceOver 접근성 동작 이름으로도 쓴다).
    static let attachmentViewerClose = "닫기"
    static let attachmentViewerHint = "한 번 탭하거나 위나 아래로 밀면 닫기 · 왼쪽·오른쪽으로 밀면 다음·이전 사진 · 두 손가락으로 확대 · 두 번 탭"
    /// #960: 좌우 넘기기의 VoiceOver 접근성 동작 이름(세 손가락 밀기 대신).
    static let attachmentViewerNext = "다음 사진"
    static let attachmentViewerPrevious = "이전 사진"
    /// 아직 크기를 모르면(설명자를 읽기 전) 0 이다.
    static func attachmentLoading(_ bytes: Int) -> String { bytes > 0 ? "불러오는 중 · \(fileSize(bytes))" : "불러오는 중" }
}
