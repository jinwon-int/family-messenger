// 서버 선택(#584 PR 2) 화면 문구 — 첫 화면(ServerSelectView)·설정 「서버」. 앱 화면 전용 — NSE 소스 목록(project.yml)에 넣지 말 것.
// AppModel 이 쓰는 탐색 실패 문구(`serverDiscoveryFailure`)는 Strings.swift(NSE·Linux 스모크 공유 파일).
import Foundation
import FamilyMLSCore

extension Strings {
    /// 첫 화면의 안내서 링크(`PolicyLinks.site`) — 서버 주소가 없는 사람도 이 앱이 무엇인지 알 수 있게(#584 PR 4, 가이드라인 4.2).
    static let serverHelp = "한데 안내서·서버 운영 방법"

    // 첫 화면(ServerSelectView)
    static let serverFind = "서버 찾기"
    static let serverSearching = "서버를 찾는 중…"
    static let serverNoName = "(이름 없음)"
    static let serverContinue = "이 서버로 계속"

    // 설정 → 서버 · 로그인/이름 화면의 「다른 서버 선택」
    static let serverSection = "서버"
    static let serverChange = "서버 바꾸기"
    static let serverChangeWarning = "로그아웃하고 서버 선택 화면으로 돌아갑니다. 이 기기의 이 서버 데이터(기기 이름·암호화 상태·대화)는 지우지 않고 서버별로 따로 보관하므로, 같은 서버를 다시 고르면 그대로 이어집니다. 새 서버에서는 새 기기로 시작합니다."
    static let serverChangeConfirm = "서버 바꾸기"
    static let serverOther = "다른 서버 선택"
}
