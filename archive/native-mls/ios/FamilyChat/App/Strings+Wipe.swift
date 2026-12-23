// "이 기기 지우기"(§9-5) 문구. 앱 화면 전용 — NSE 소스 목록(project.yml)에 넣지 말 것.
import Foundation

extension Strings {
    static let wipeTitle = "이 기기 지우기"
    /// 확인 창 제목(웹 strings.wipe.title).
    static let wipeConfirmTitle = "이 기기를 지울까요"
    static let wipeWarning = """
    되돌릴 수 없습니다. 이 기기의 대화 기록은 복구할 수 없습니다.
    • 지금 기기 이름은 다시 쓸 수 없습니다. 운영자가 옛 이름을 폐기하고 새 이름을 등록해야 합니다.
    • 모든 대화방에 다시 초대받아야 합니다.
    • 다른 기기의 기록은 그대로 남습니다.
    """
    static let wipeConfirmButton = "지우고 새로 시작"
    static func wipeFailed(_ reason: String) -> String { "지우지 못했습니다: \(reason). 앱을 완전히 종료한 뒤 다시 시도하세요." }
}
