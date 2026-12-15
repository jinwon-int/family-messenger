// App ↔ NSE 공유 저장 (§12-D, 파이널라이저 결정 D8 — NOTES-FINALIZER.md).
//
// NSE 는 앱과 다른 프로세스·다른 앱 ID 라 앱 전용 저장소(UserDefaults.standard, 기본 Keychain 그룹, Application Support)를 못 본다.
// App Group 이 설정되고 컨테이너가 열리면(서명 빌드) 여기 있는 것만 공유한다:
//   - MLS 상태·messages.db  → App Group 컨테이너(LiveDependencies.storageDirectory)
//   - 기기 ID               → App Group UserDefaults(앱 전용 standard 에 있던 값은 1회 옮긴다)
//   - 봉인 키·릴레이 자격증명 → Keychain 접근 그룹 = App Group ID(iOS 는 App Group 을 keychain 접근 그룹으로 쓸 수 있다)
//   - #584: 기기 ID·사용자 이름·자격증명은 **서버별 스코프**(`ServerScope` — defaults 키 접미·Keychain account). 봉인 키는 스코프 없음.
//   - #1077: 사람 닉네임 표(릴레이 `GET /v2/nicknames` 의 마지막 값) → App Group 서버 스코프 defaults `hande.nicknames`. **앱만 쓰고**
//     (`AppModel` 이 표를 채택할 때, 메인 액터 하나) NSE 는 알림 제목에 읽기만 한다 — `hande.shareTargets`(#643)와 같은 단일 작성자 규칙.
//     v1.1: 봇 주인 표(`owners`)도 같은 규칙으로 `hande.nicknameOwners` 에 둔다(주인 있는 봇만 알림 제목에 주인이 정한 이름).
// App Group 이 없으면(무서명 시뮬레이터·CI) 모두 앱 전용으로 폴백한다 — 이때 NSE 는 대체 알림만 보인다.
// 비밀값(쿠키·봉인 키)은 Keychain 에만, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`(NSE 가 잠금 화면에서 읽는다), iCloud 동기화 금지.
import Foundation
import FamilyMLSCore
#if canImport(Security)
import Security
#endif

enum SharedStorage {
    /// 열린 App Group 컨테이너. 그룹이 없거나 이 빌드에 권한이 없으면 nil.
    static func appGroupContainer(_ group: String?) -> URL? {
        guard let group, !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    /// 공유 가능한 경우의 Keychain 접근 그룹(= App Group ID). 컨테이너가 안 열리는 빌드에서 그룹을 주면 -34018 이 나므로 nil.
    static func keychainGroup(_ group: String?) -> String? {
        appGroupContainer(group) == nil ? nil : group
    }

    /// 기기 ID 를 담는 defaults. App Group 이 열리면 그 suite(앱 전용 값을 처음 한 번 옮긴다), 아니면 standard.
    static func defaults(appGroup: String?) -> UserDefaults {
        guard appGroupContainer(appGroup) != nil, let group = appGroup, let shared = UserDefaults(suiteName: group) else {
            return .standard
        }
        let key = DeviceIdentity.defaultsKey
        if shared.string(forKey: key) == nil, let legacy = UserDefaults.standard.string(forKey: key) {
            shared.set(legacy, forKey: key)
        }
        return shared
    }

    /// #584: 서버 스코프가 붙은 App Group defaults(기기 ID·사용자 이름).
    static func scopedDefaults(appGroup: String?, scope: ServerScope) -> ScopedDefaults {
        scope.defaults(defaults(appGroup: appGroup))
    }

    /// NSE 용: 기기 ID 를 읽기만 한다(없으면 nil — NSE 가 새 기기를 만들면 안 된다).
    static func existingDeviceId(appGroup: String?, scope: ServerScope) -> DeviceID? {
        scopedDefaults(appGroup: appGroup, scope: scope).string(forKey: DeviceIdentity.defaultsKey)
    }

    /// #1077 사람 닉네임 표 키(서버 스코프 — 닉네임은 릴레이마다 다르다).
    static let nicknamesKey = "hande.nicknames"

    /// #1077: 캐시된 닉네임 표(앱 시작·NSE 알림 제목). 없거나 깨졌거나 규칙에 맞지 않는 항목은 버린다(`Nickname.sanitized`). nil = 캐시 없음.
    static func readNicknames(_ defaults: ScopedDefaults?) -> [String: String] {
        guard let raw = defaults?.dictionary(forKey: nicknamesKey) else { return [:] }
        return Nickname.sanitized(raw.compactMapValues { $0 as? String })
    }

    /// #1077: 닉네임 표를 캐시에 쓴다 — **앱만** 부른다(NSE·공유 확장은 읽기만). 빈 표는 키를 지운다.
    static func writeNicknames(_ table: [String: String], to defaults: ScopedDefaults?) {
        guard let defaults else { return }
        if table.isEmpty { defaults.removeObject(forKey: nicknamesKey) } else { defaults.set(table, forKey: nicknamesKey) }
    }

    /// #1077 v1.1 봇 주인 표 키(봇 actor → 주인 actor, 릴레이 GET 의 `owners`) — 닉네임 표와 같은 서버 스코프 defaults·같은 단일 작성자 규칙.
    /// NSE 는 이 표에 있는 봇만 알림 제목에 주인이 정한 이름을 쓴다.
    static let nicknameOwnersKey = "hande.nicknameOwners"

    /// #1077 v1.1: 캐시된 봇 주인 표(앱 시작·NSE 알림 제목). 없거나 깨졌으면 빈 표, actor 형식이 아니거나 자기 소유인 항목은 버린다
    /// (`Nickname.sanitizedOwners`).
    static func readNicknameOwners(_ defaults: ScopedDefaults?) -> [String: String] {
        guard let raw = defaults?.dictionary(forKey: nicknameOwnersKey) else { return [:] }
        return Nickname.sanitizedOwners(raw.compactMapValues { $0 as? String })
    }

    /// #1077 v1.1: 봇 주인 표를 캐시에 쓴다 — **앱만** 부른다. 빈 표(v1 릴레이·주인 없음)는 키를 지운다.
    static func writeNicknameOwners(_ owners: [String: String], to defaults: ScopedDefaults?) {
        guard let defaults else { return }
        if owners.isEmpty { defaults.removeObject(forKey: nicknameOwnersKey) } else { defaults.set(owners, forKey: nicknameOwnersKey) }
    }

    /// "이 기기 지우기": 기기 ID 를 suite·standard 양쪽에서 지운다. actor 는 지우지 않는다(같은 사용자의 새 기기).
    static func wipeIdentity(appGroup: String?, scope: ServerScope) {
        DeviceIdentity.reset(defaults: scopedDefaults(appGroup: appGroup, scope: scope))
    }
}

// MARK: - 릴레이 자격증명 (CF Access 세션)

protocol CredentialStoring: AnyObject {
    func load() -> RelayCredential?
    func save(_ credential: RelayCredential) throws
    func delete()
}

final class InMemoryCredentialStore: CredentialStoring {
    private var value: RelayCredential?
    init(_ value: RelayCredential? = nil) { self.value = value }
    func load() -> RelayCredential? { value }
    func save(_ credential: RelayCredential) throws { value = credential }
    func delete() { value = nil }
}

/// Keychain 바이트 형식: `cookie\n<jwt>` / `bearer\n<jwt>`(UTF-8). 값은 화면·로그에 내지 않는다.
enum CredentialCoding {
    static func encode(_ credential: RelayCredential) -> Data {
        switch credential {
        case .accessCookie(let jwt): return Data("cookie\n\(jwt)".utf8)
        case .bearer(let jwt): return Data("bearer\n\(jwt)".utf8)
        }
    }

    static func decode(_ data: Data) -> RelayCredential? {
        let text = String(decoding: data, as: UTF8.self)
        guard let split = text.firstIndex(of: "\n") else { return nil }
        let value = String(text[text.index(after: split)...])
        guard !value.isEmpty else { return nil }
        switch text[..<split] {
        case "cookie": return .accessCookie(value)
        case "bearer": return .bearer(value)
        default: return nil
        }
    }
}

#if canImport(Security)
final class KeychainCredentialStore: CredentialStoring {
    private let service: String
    private let account: String
    private let accessGroup: String?

    init(service: String = "familychat.relay-credential", account: String = "v1", accessGroup: String?) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
    }

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    func load() -> RelayCredential? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return CredentialCoding.decode(data)
    }

    func save(_ credential: RelayCredential) throws {
        let data = CredentialCoding.encode(credential)
        let update = SecItemUpdate(baseQuery() as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw StateStoreError.sealing("credential update failed (status \(update))") }
        var add = baseQuery()
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw StateStoreError.sealing("credential add failed (status \(status))") }
    }

    func delete() {
        SecItemDelete(baseQuery() as CFDictionary)
    }
}
#endif

extension SharedStorage {
    /// 운영 자격증명 저장소: Keychain(공유 그룹, account = 서버 스코프 `v1.<id>`), Keychain 이 없는 플랫폼은 메모리.
    static func credentialStore(appGroup: String?, scope: ServerScope) -> CredentialStoring {
        #if canImport(Security)
        return KeychainCredentialStore(account: scope.keychainAccount, accessGroup: keychainGroup(appGroup))
        #else
        return InMemoryCredentialStore()
        #endif
    }

    /// 옛 설치의 스코프 없는 자격증명(account `v1`) — 이관(`LegacyScopeMigration`)이 읽고 지운다. Keychain 이 없으면 nil.
    static func legacyCredentialStore(appGroup: String?) -> CredentialStoring? {
        #if canImport(Security)
        return KeychainCredentialStore(account: ServerScope.legacyKeychainAccount, accessGroup: keychainGroup(appGroup))
        #else
        return nil
        #endif
    }

    /// 운영 봉인: ChaChaPoly + Keychain 키(공유 그룹). Keychain 이 없는 플랫폼은 nil(= Core 기본, Linux Passthrough).
    static func sealer(appGroup: String?) throws -> FileStateSealing? {
        #if canImport(Security)
        return try ChaChaPolySealer(keySource: KeychainSealKeySource(accessGroup: keychainGroup(appGroup)))
        #else
        return nil
        #endif
    }
}
