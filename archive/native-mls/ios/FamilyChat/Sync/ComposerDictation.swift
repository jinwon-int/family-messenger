// #934 Siri·단축어 「말로 입력」: Siri가 받아쓴 글을 한데 **현재 방 작성창**에 넣는 규칙(순수 함수). 보내지 않는다 — 넣기만 하고
// 보내기는 사람이 누른다. 넣을 방은 화면에 떠 있는 방, 없으면 마지막으로 연 방(`LocalPrefs.lastRoom`)이다.
// AppModel(`dictateIntoComposer`)과 방 화면(`RoomView`, 커서 자리 넣기)이 같은 규칙을 쓴다. Sync/ 에 두어 Linux 스모크도 컴파일한다.
import Foundation
import FamilyMLSCore

enum ComposerDictation {
    /// 넣을 방: 화면에 떠 있는 방 → 마지막으로 연 방. 이 기기가 아는 방일 때만(나간 방·다른 서버의 방이면 다음 후보). 없으면 nil.
    static func target(visible: RoomID?, last: RoomID?, known: [RoomID]) -> RoomID? {
        for room in [visible, last].compactMap({ $0 }) where known.contains(room) { return room }
        return nil
    }

    /// 앞 글(`before` = 커서 앞, 없으면 작성창 전체) 뒤에 넣을 조각. 받아쓴 글의 앞뒤 공백을 걷고, 앞 글이 비어 있지 않은데
    /// 공백·줄바꿈으로 끝나지 않으면 띄어쓰기 하나를 앞에 둔다(「안녕」 + 「반가워」 → 「안녕 반가워」). 받아쓴 글이 비면 빈 조각.
    static func insertion(after before: String, text: String) -> String {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "" }
        guard let last = before.last, !last.isWhitespace else { return body }
        return " " + body
    }

    /// 작성창 끝에 붙인 결과(커서 자리에 넣을 수 없을 때 · 방이 닫혀 있어 초안에 넣을 때).
    static func merged(draft: String, text: String) -> String { draft + insertion(after: draft, text: text) }
}
