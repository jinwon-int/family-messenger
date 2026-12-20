// 첨부(§9-4 "≤256 KiB 첨부") 화면 문구. 앱 전용 — NSE 소스 목록(project.yml)에 넣지 말 것. 한도 초과 문구는 Strings.attachmentTooLarge(AppModel 공용).
import Foundation
import FamilyMLSCore

extension Strings {
    static let attachMenu = "첨부"
    static let attachPhoto = "사진 보내기"
    static let attachFile = "파일 보내기"
    /// #947: 「+」 메뉴의 카메라 — 시스템 카메라로 한 장 찍어 바로 보낸다(카메라가 있는 기기에서만 보인다).
    static let attachCamera = "사진 찍기"
    static let attachCameraUnreadable = "찍은 사진을 읽지 못했습니다. 다시 찍어 주세요."
    static let attachPreparing = "첨부 준비 중…"
    static let attachPhotoUnreadable = "사진을 읽지 못했습니다. 다른 사진을 골라 주세요."
    /// 「사진 보내기」 여러 장(`PhotoBatch`): 보내는 동안 작성창 위 한 줄.
    static func attachPhotosProgress(_ current: Int, _ total: Int) -> String { "사진 보내는 중 \(current)/\(total)…" }
    /// 여러 장 중 일부(또는 전부)를 보내지 못했다 — 다 끝난 뒤 한 번. 한 장만 골랐으면 종전 문구(attachPhotoUnreadable · attachmentTooLarge).
    static func attachPhotosSkipped(total: Int, unreadable: Int, tooLarge: Int) -> String {
        var reasons: [String] = []
        if unreadable > 0 { reasons.append("읽지 못함 \(unreadable)장") }
        if tooLarge > 0 { reasons.append("한도 초과 \(tooLarge)장") }
        let why = reasons.joined(separator: " · ")
        let failed = unreadable + tooLarge
        return failed >= total
            ? "고른 사진 \(total)장을 모두 보내지 못했습니다(\(why))."
            : "고른 사진 \(total)장 중 \(failed)장은 보내지 못했습니다(\(why)). 나머지는 보냈습니다."
    }
    static let attachFileUnreadable = "파일을 읽지 못했습니다."
    static let attachmentImage = "사진"
    /// 사진 묶음 말풍선(오너 요청 2026-12-14, `PhotoAlbumBubble`): 접근성 이름 · 전체 보기 창 제목 · 넷째 칸의 남은 장 수 · 누르면.
    static func photoAlbumLabel(_ count: Int) -> String { "사진 \(count)장" }
    static func photoAlbumMore(_ count: Int) -> String { "+\(count)" }
    static let photoAlbumHint = "눌러서 모두 보기"
    /// 사진 보관함 선택 창(오너 요청 2026-12-14, `PhotoLibraryPicker` — 끌어서 여러 장 고르기).
    static let libraryPickerTitle = "사진 선택"
    static func libraryPickerCount(_ count: Int, _ limit: Int) -> String { "\(count)/\(limit)" }
    static func libraryPickerSend(_ count: Int) -> String { count > 0 ? "보내기 \(count)" : "보내기" }
    static let libraryPickerCancel = "취소"
    static let libraryPickerLimited = "「선택한 사진만」 허용해서 고른 사진만 보입니다."
    static let libraryPickerMore = "사진 더 고르기"
    static let libraryPickerEmpty = "보낼 수 있는 사진이 없습니다."
    static func libraryPickerFull(_ limit: Int) -> String { "한 번에 \(limit)장까지 고를 수 있습니다." }
    static func libraryPickerSelected(_ number: Int) -> String { "선택됨, \(number)번째" }
    static let libraryPickerItemHint = "눌러서 고르기. 옆으로 끌면 여러 장을 한꺼번에 고릅니다."
    /// 분리 첨부 file-v2(#499)를 받거나 열지 못했다(만료·권한·변조·네트워크) — 웹 `fileV2Failed` 와 같은 뜻.
    static func fileV2Failed(_ bytes: Int) -> String {
        "📎 첨부를 열 수 없음 · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) — 눌러서 다시 받기"
    }
    /// 파일 말풍선(#851). 보낸 쪽 이름이 있으면 웹과 같은 「📎 이름 · 크기」, 없으면 「📎 파일 · 크기 · 종류」(종류는 내용으로 정한 것).
    static func attachmentFile(_ bytes: Int, _ mime: String, name: String? = nil) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        if let name, !name.isEmpty { return "📎 \(name) · \(size)" }
        return "📎 파일 · \(size) · \(AttachmentFormat.typeLabel(mime: mime))"
    }
    static let attachmentSave = "저장·공유"
    /// PDF 카드(받은 바이트로 판별) — 첫 장 미리보기 + 아래 줄, 누르면 QuickLook 으로 바로 본다.
    /// #1140: 보낸 쪽 이름 힌트(file-v2 `name`)가 있으면 웹과 같게 「이름 · PDF · 크기」, 없으면 「PDF · 크기」.
    static func attachmentPDFSize(_ bytes: Int, name: String? = nil) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        if let name, !name.isEmpty { return "\(name) · PDF · \(size)" }
        return "PDF · \(size)"
    }
    static let attachmentPDFTap = "눌러서 보기"
    static let attachmentPDFLoading = "불러오는 중"
    static let attachmentPDFOpen = "PDF 보기"
    /// alert-refs-v1: 플릿 알림의 `#번호` 를 눌렀는데 원래 알림이 지금 불러온 화면에 없다.
    static let alertRefMissing = "원래 알림이 이 화면에 없어요"
    /// 전체 화면 사진 보기(사진 탭). 닫기는 한 번 탭(VoiceOver 접근성 동작 이름으로도 쓴다).
    static let attachmentViewerClose = "닫기"
    static let attachmentViewerHint = "한 번 탭하거나 위나 아래로 밀면 닫기 · 왼쪽·오른쪽으로 밀면 다음·이전 사진 · 두 손가락으로 확대 · 두 번 탭"
    /// #960: 좌우 넘기기의 VoiceOver 접근성 동작 이름(세 손가락 밀기 대신).
    static let attachmentViewerNext = "다음 사진"
    static let attachmentViewerPrevious = "이전 사진"
    static func attachmentLoading(_ bytes: Int) -> String { "📎 불러오는 중 · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))" }
    static let attachHint = FileV2Format.sendDefault
        ? "첨부는 50 MiB 까지입니다. 사진은 원본 그대로 보냅니다(HEIC 사진은 JPEG 로 바꿔 보냅니다). 파일 이름은 보내지 않습니다(받는 쪽에는 종류와 크기만 보입니다)."
        : "첨부는 5 MiB 까지입니다. 사진은 자동으로 줄여서 보냅니다. 파일 이름은 보내지 않습니다(받는 쪽에는 종류와 크기만 보입니다)."
}
