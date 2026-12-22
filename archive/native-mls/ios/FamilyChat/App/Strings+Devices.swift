// 새 기기 셀프서비스(#574 PR 3) 화면 문구 — 등록 화면 모드·새 기기 승인 시트·「내 기기」. 앱 화면 전용 — NSE 소스 목록(project.yml)에 넣지 말 것.
// 웹 `web/hande/strings.js` 의 `enroll`·`candidates`·`devices`·`approve` 와 같은 뜻.
import Foundation
import FamilyMLSCore

extension Strings {
    // 등록 화면(EnrollView) — 모드별 안내(AppModel.enrollment)
    static let enrollSiblingTitle = "다른 기기에서 승인해 주세요"
    static let enrollSiblingBody = "이미 쓰고 있는 내 기기의 한데에서 알림을 열면 「새 기기 승인」 카드가 있습니다. 그 화면의 지문을 아래 여덟 줄과 한 줄씩 맞춰 보고 승인하세요. 승인되면 그 기기가 있는 대화방에 자동으로 초대됩니다."
    static func enrollSiblingExpires(_ at: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "HH:mm"
        return "요청은 \(f.string(from: at))까지 유효하며 그 전에 자동으로 다시 올립니다."
    }
    static let enrollIdTakenTitle = "이 기기 이름은 다시 쓸 수 없습니다"
    static let enrollIdTakenBody = "이 기기 이름은 이미 등록되어 있습니다. 한 번 쓴 이름은 다시 쓸 수 없으니, 「이 기기 지우기」로 지우고 새로 시작하세요."
    static let enrollOperatorBody = "아래 지문과 등록 정보를 가족 운영자에게 보내면 운영자가 이 기기를 등록합니다. 이미 쓰는 기기가 있으면 그 기기의 「새 기기 승인」에서 지문을 맞춰 보고 승인합니다."

    // 새 기기 승인(NotificationsView 칸 · CandidateApprovalView)
    static let candidatesSectionTitle = "새 기기 승인"
    static func candidateBody(_ device: String) -> String { "같은 계정의 새 기기 「\(device)」가 승인을 기다립니다. 그 기기 화면의 지문과 아래 지문이 같은지 확인하세요." }
    static let candidateApproveButton = "지문 맞춰 보기"
    static let candidateIgnoreButton = "무시"
    static let candidateFingerprintLabel = "새 기기의 지문"
    static let candidateConfirmButton = "이 지문이 맞습니다"
    static let candidateConfirmHint = "이 기기의 서명키로 승인 증거를 만들어 서버에 올립니다. 지문이 한 자리라도 다르면 승인하지 마세요. 다른 사람의 기기일 수 있습니다."
    static let candidateMismatch = "서버가 전한 지문이 서명키와 맞지 않아 승인하지 않았습니다. 그 기기에서 다시 요청하게 하세요."
    static func candidateExpires(_ at: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "HH:mm"
        return "요청 유효 시한 \(f.string(from: at))"
    }
    static let candidateApproving = "승인하는 중…"
    static func candidateDone(_ device: String) -> String { "\(device) 기기를 승인했습니다." }

    // 「내 기기」(DevicesView)
    static let devicesTitle = "내 기기"
    static let devicesHint = "새 기기는 승인 담당 기기에서만 들일 수 있습니다. 담당을 정하지 않았으면 쓰고 있는 기기 어디서나 됩니다."
    static let devicesEmpty = "기기 목록을 아직 받지 못했습니다. 로그인하기 전이거나 옛 서버일 수 있습니다."
    static let devicesUnknownRelay = "이 서버는 기기 목록을 주지 않습니다(기기 저장소 없음)."
    /// registrar 역할(새 기기를 승인하는 기기)의 화면 이름.
    static let registrarPill = "승인 담당"
    static let thisDevicePill = "이 기기"
    static let revokedPill = "폐기됨"
    static let grantRegistrar = "승인 담당으로 지정"
    static let releaseRegistrar = "승인 담당 해제"
    static let lastRegistrarHint = "하나뿐인 승인 담당이라 해제할 수 없습니다. 다른 기기를 먼저 지정하세요."
    static let rolesBusy = "바꾸는 중…"
    static func rolesDone(_ device: String, grant: Bool) -> String { "\(device) 기기를 승인 담당\(grant ? "으로 지정했습니다" : "에서 해제했습니다")." }

    // 🔔 알림의 형제 기기 초대 결과(AppModel.siblingNotes)
    static let siblingNotesTitle = "새 기기 초대"
    static let dismissNote = "확인"

    /// 승인 400 bad_candidate + limit(#1054): 정책 크기 한도. 앱에는 기기 폐기 화면이 없어 운영자에게 정리를 부탁한다.
    /// 웹 `strings.candidates.limit` · Android `Strings.candidateLimit` 과 같은 문장.
    static func candidateLimit(_ limit: String, max: Int) -> String {
        switch limit {
        case "active_devices": return "가족 전체 기기 수가 한도(최대 \(max)대)에 닿아 승인하지 못했습니다. 쓰지 않는 기기를 정리해 달라고 운영자에게 요청하세요."
        case "active_per_actor": return "한 사람이 쓸 수 있는 기기 수(최대 \(max)대)가 다 차서 승인하지 못했습니다. 쓰지 않는 기기를 폐기해 달라고 운영자에게 요청하세요."
        case "device_records": return "기기 기록 수가 한도(최대 \(max)건)에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요."
        default: return "서버의 기기 한도(\(limit), 최대 \(max))에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요."
        }
    }

    /// 승인·역할 실패를 사람이 읽을 문구로.
    static func selfServiceFailure(_ error: Error) -> String {
        switch error {
        case let refusal as DevicePolicyRefusal:
            if refusal.code == RelayErrorCode.staleRevision.rawValue { return "그사이 다른 변경이 있었습니다. 잠시 뒤 다시 시도하세요." }
            if let limit = refusal.limit, let max = refusal.max { return candidateLimit(limit, max: max) }
            return "서버가 거절했습니다: \(refusal.detail ?? refusal.code)"
        case AppModel.SelfServiceError.fingerprintMismatch: return candidateMismatch
        case AppModel.SelfServiceError.baseRevisionUnknown: return "서버의 기기 정보를 아직 받지 못했습니다. 잠시 뒤 다시 시도하세요."
        case AppModel.SelfServiceError.unknownCandidate: return "그 요청은 이미 처리됐거나 만료됐습니다."
        case AppModel.SelfServiceError.unknownDevice: return "그 기기는 이 계정의 목록에 없습니다."
        case AppModel.SelfServiceError.notReady: return notReady
        case RelayError.unauthorized: return sessionExpired
        case RelayError.refused(let code, _): return "서버가 거절했습니다(\(code))."
        case RelayError.network: return "서버에 닿지 않습니다. 연결을 확인하고 다시 시도하세요."
        case EngineError.rejected(let reason): return "서명하지 못했습니다(\(reason))."
        default: return "\(error)"
        }
    }
}
