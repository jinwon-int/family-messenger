//! #366 3a — 모바일 호스트(Android 먼저)용 방 객체 `MlsRoom`: 동기화(`room::poll`)·송신(`room::send_application`)·
//! 릴레이 와이어(`api::Client`)는 봇과 같은 host-core 코드가 돌고, 호스트는 두 콜백만 구현한다.
//!
//! - [`HttpTransport`]: HTTP 바이트 전송(Kotlin OkHttp — TLS 는 거기). 경로·쿼리·JSON·오류 봉투는 Rust 가 만든다.
//!   연결 실패만 `Err` 로 돌려준다(→ `RelayError::Http(Io)`, `is_transient` 참); 오류 상태 코드는 보통의 응답이다.
//! - [`RoomObserver`]: 영속(`persist` — bytes 가 나가기 전, review 2 B-H2)·로그(`event`)·복호화된 메시지(`application`)·
//!   정지(`halted` — 정지 마커 영속은 호스트 몫, #263/#268).
//!
//! 프레이밍은 봇 `session.rs` 와 바이트 단위로 같다(encrypt `u32le len‖room‖u32le len‖client_id‖plaintext`,
//! decrypt 입력 `u32le len‖room‖ciphertext`, AAD client_id = 기기 identity — review H1). 릴레이 dedup client_id 는
//! iOS 와 같은 모양 `<identity>-<8 hex>`(봇의 `-echo-` 형식은 쓰지 않는다 — 봇이 echo 로 오인).
use std::collections::VecDeque;
use std::sync::{Arc, Mutex, MutexGuard};

use family_mls_browser_experiment::Device;
use native_mls_host::api::{self, Access, Client, EventPost, RelayError, StoredRow};
use native_mls_host::http::{HttpError, Response};
use native_mls_host::room::{self, Halt, RoomAccess, RoomSync, SendOutcome, SyncEvent};
use zeroize::Zeroizing;

use crate::{dispatch_guarded, rejected, MlsError};

/// `MlsRoom` 의 오류. 기존 `MlsError`(iOS 가 두 case 를 exhaustive 로 잡는다)는 손대지 않는다.
#[derive(Debug, uniffi::Error)]
pub enum RoomError {
    /// 릴레이 왕복 실패. `transient` 가 참이면(연결 실패·502~504) 호스트가 백오프 뒤 다시 부른다(#392).
    Relay { reason: String, transient: bool },
    /// 파사드가 거부했다 / 롤백 실패(재등록 필요) / 암호화 실패.
    Mls { reason: String },
    /// 호스트 콜백 오류·전제 위반(잘못된 identity, 다른 방의 상태 import, 잠금 오염).
    Host { reason: String },
}

impl std::fmt::Display for RoomError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            RoomError::Relay { reason, transient } => write!(f, "relay: {reason} (transient: {transient})"),
            RoomError::Mls { reason } => write!(f, "mls: {reason}"),
            RoomError::Host { reason } => write!(f, "host: {reason}"),
        }
    }
}

/// 외부 구현 trait 이 `Result` 를 돌려주려면 필요(uniffi 콜백 계약).
impl From<uniffi::UnexpectedUniFFICallbackError> for RoomError {
    fn from(e: uniffi::UnexpectedUniFFICallbackError) -> Self {
        RoomError::Host { reason: e.reason }
    }
}

pub(crate) fn relay_err(e: RelayError) -> RoomError {
    match e {
        // host-core `room` 의 로컬 오류는 전부 MLS 쪽(스냅샷·롤백·암호화).
        RelayError::Local(what) => RoomError::Mls { reason: what.to_string() },
        RelayError::Detail(what) => RoomError::Host { reason: what },
        other => RoomError::Relay { transient: room::is_transient(&other), reason: other.to_string() },
    }
}

/// host-core `file_v2` 의 고정 사유 코드 → `Host{"file-v2 <사유>"}`(보낸 쪽 값·키 없음 — 로그 가능).
fn file_v2_err(reason: &'static str) -> RoomError {
    RoomError::Host { reason: format!("file-v2 {reason}") }
}

fn host_err(e: RoomError) -> RelayError {
    RelayError::Detail(e.to_string())
}

pub(crate) fn mls_err(e: MlsError) -> RoomError {
    RoomError::Mls { reason: e.to_string() }
}

#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct HttpHeader {
    pub name: String,
    pub value: String,
}

#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct HttpResponse {
    pub status: u16,
    pub body: Vec<u8>,
}

/// 방 동기화 위치(호스트가 `export_state` 바이트와 함께 영속한다; `import` 로 되돌린다).
#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct RoomSyncState {
    pub room: String,
    /// 본 가장 큰 seq(처리했든 건너뛰었든).
    pub cursor: i64,
    /// 마지막 페이지의 릴레이 방 epoch.
    pub epoch: i64,
    pub joined: bool,
    /// Welcome 을 받아들이는가(감시 전용 방은 거짓).
    pub joinable: bool,
    /// 릴레이가 여기까지 정리해도 되는 커서(영속된 처리 위치, B-H4).
    pub acked: i64,
    pub ack_sent: i64,
    pub ack_disabled: bool,
    /// 거부된 commit 또는 잘린 이력(#263/#268): 더는 읽지도 ack 하지도 않는다.
    pub halted: bool,
    /// 지금까지 예약한 송신 dedup 키 수 — 재시작 뒤 같은 키를 다시 내지 않게 영속한다.
    pub sends: u64,
    /// `invite` 가 올린 commit 의 Welcome — echo 가 merge 될 때까지(#574 후속). 재시작 뒤 `poll` 이 이어 올리거나 버린다.
    pub pending_invite: Option<PendingInvite>,
}

/// `invite`(#574) 가 commit 과 함께 만든 Welcome 과 그 대상 — 자기 commit echo 가 merge 된 뒤에야 올릴 수 있어 그때까지 들고 있는다.
/// `RoomSyncState` 에 실려 **영속**되므로(commit 이 나가기 전에 디스크에), Welcome 게시가 실패하거나 그 사이 프로세스가 죽어도
/// 재시작 뒤 `poll` 이 이어 간다: echo 가 merge 되면 올리고, commit 이 merge 없이 사라졌으면(외부 commit 이 먼저 와 대기 commit 을
/// 지웠다 · merge 거부) 버린다(`WelcomeDropped`). Welcome 바이트는 대상의 key package 로 봉인된 와이어 그대로(릴레이에 평문으로
/// 올라가는 것)라 그룹 비밀이 아니다 — 호스트는 `sync` 와 같은 곳에 둬도 된다.
#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct PendingInvite {
    /// 릴레이가 commit 에 준 seq. 0 = 게시 응답을 영속하기 전에 멈췄다(echo 는 어차피 `has_pending` 으로 알아본다).
    pub commit_seq: i64,
    pub targets: Vec<String>,
    pub welcome: Vec<u8>,
}

/// `RoomObserver::event` 어휘 — 봇의 JSON 로그 이벤트와 같은 이름·필드.
#[derive(uniffi::Enum, Clone, Debug, PartialEq, Eq)]
pub enum RoomEvent {
    AckRefused { ack: i64, status: u16, code: String },
    Joined { epoch: i64, seq: i64 },
    WelcomeIgnored { seq: i64, joined: bool },
    /// 파사드가 거부한 poison Welcome/commit — 롤백됐고 커서는 지나간다.
    Rejected { seq: i64, kind: String, bytes: u64 },
    CommitApplied { seq: i64, committer: String, epoch: i64, adds: Vec<String>, removes: Vec<String>, members: Vec<String>, outer_checked: bool },
    Undecryptable { seq: i64, bytes: u64 },
    /// 이 기기가 올린 이벤트의 echo(MLS 는 자기 메시지를 처리하지 않는다).
    OwnEvent { seq: i64, kind: String },
    /// 이 기기가 올린(pending) commit 의 echo 를 merge 했다 — 초대라면 이제 Welcome 을 보낸다(`post_welcome`).
    OwnCommitMerged { seq: i64, epoch: i64 },
    OwnCommitMergeRejected { seq: i64 },
    /// 409 cas_mismatch: 다음 `poll` 뒤 새 epoch 로 다시 보낸다(최대 8회).
    Conflict { client_id: String, attempt: u32 },
    /// 409 client_id_reuse: 이전 실행이 이미 보냈다 — 릴레이에 있다, 넘어간다.
    AlreadyDelivered { client_id: String },
    /// 재시도 큐의 메시지가 새 epoch 로 나갔다.
    Replayed { client_id: String, seq: i64, epoch: i64 },
    /// 재시도 한도 초과 또는 전송 오류로 버렸다(호스트가 outbox 에서 다시 시도할 수 있게 바이트 수만).
    Dropped { bytes: u64, error: String },
    /// `invite` 의 대기 Welcome 을 버렸다(#574 후속): 그 commit 이 merge 없이 사라졌다(외부 commit 이 먼저 와 대기 commit 을 지웠다 —
    /// 릴레이에 닿지 않은 commit · merge 거부). `commit_seq` 0 = 게시 응답을 받기 전에 멈춘 commit. 호스트 대기열이 다시 초대한다.
    WelcomeDropped { commit_seq: i64, targets: Vec<String> },
}

#[derive(uniffi::Enum, Clone, Debug, PartialEq, Eq)]
pub enum SendResult {
    Sent { client_id: String, seq: i64, epoch: i64, duplicate: bool },
    /// 409 cas_mismatch — 방이 움직였다. 다음 `poll` 이 새 epoch 로 다시 보낸다.
    Queued { client_id: String },
    AlreadyDelivered { client_id: String },
}

/// `send_file_v2` 의 결과(#366 C — FILE-V2 §3): 송신 결과 + 이 기기가 자기 이력에 둘 것.
/// `descriptor` 는 게시한 설명자 바이트(**파일 키 포함** — 이력 attachment 칸에만, 로그·글 금지). `Debug` 는 길이만 보인다.
#[derive(uniffi::Record, Clone, PartialEq, Eq)]
pub struct MlsFileV2Outgoing {
    pub result: SendResult,
    pub descriptor: Vec<u8>,
    pub blob: String,
    pub size: u64,
    /// 내용으로 정한 MIME(호스트 힌트가 없을 때) 과 종류(`image`/`file`).
    pub mime: String,
    pub kind: String,
}

impl std::fmt::Debug for MlsFileV2Outgoing {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("MlsFileV2Outgoing").field("result", &self.result).field("size", &self.size).field("mime", &self.mime).finish_non_exhaustive()
    }
}

/// 이 방이 릴레이와 어긋났다(#813 1단계 — host-core `RoomSync::diverged`, 봇 `room status` 의 `relay_diverged` 와 같은 값).
/// `reason` = `epoch_regressed`(릴레이 방 epoch < 이 기기 MLS epoch — 릴레이가 오래된 스냅샷으로 돌아갔다) 또는 `not_a_member`
/// (내 그룹은 나를 멤버로 아는데 릴레이가 403 `not_a_member`) 또는 `undecryptable_run`(#942 S4 — 내 epoch 로 온 서로 다른 글 3건을
/// 잇달아 풀지 못함: 꺼져 있던 사이 릴레이가 commit 을 잃어 같은 epoch 의 다른 갈래에 있는 기기). 알리기만 한다 — 정지·복구 없음. 영속하지 않는다(다음 `poll` 이 다시 판정).
#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct RelayDivergedState {
    pub reason: String,
    pub relay_epoch: i64,
    pub local_epoch: i64,
}

#[derive(uniffi::Record, Clone, Debug, PartialEq, Eq)]
pub struct PostedEvent {
    pub seq: i64,
    pub epoch: i64,
    pub duplicate: bool,
}

/// `MlsRoom::invite` 의 결과(#574 형제 기기 초대 — 웹 `room.js invite` 와 같은 분기). 호스트는 `NoKeyPackage`·`Pending`·`Raced` 를
/// 「다음 틱에 다시」로, 오류는 포기로 다룬다.
#[derive(uniffi::Enum, Clone, Debug, PartialEq, Eq)]
pub enum MlsInvite {
    /// commit 이 올라가 echo 가 merge 됐고 Welcome(`welcome_seq`)도 올렸다.
    Invited { commit_seq: i64, welcome_seq: i64, epoch: i64 },
    /// commit 은 올라갔지만 이 `poll` 페이지에 echo 가 없었다 — Welcome 은 echo 가 merge 된 다음 `poll` 이 올린다.
    Posted { commit_seq: i64 },
    /// 대상의 key package 가 방에도 로비에도 없다(새 기기는 활성이 된 뒤 첫 틱에야 로비 키를 올린다).
    NoKeyPackage,
    /// 이 기기의 commit 이 아직 echo 되지 않았다 — `poll` 뒤 다시.
    Pending,
    /// 409 cas_mismatch: 방이 먼저 바뀌었다 — 대기 commit 을 버렸다(`clear_pending`), 다음 `poll` 뒤 다시.
    Raced,
}

/// `MlsRoom::remove` 의 결과(#875 — 봇 steward `remove` 와 같은 순서). 호스트는 `Pending`·`Raced` 를 「다음 틱에 다시」로 다룬다.
#[derive(uniffi::Enum, Clone, Debug, PartialEq, Eq)]
pub enum MlsRemove {
    /// commit 이 올라가 이 `poll` 에서 echo 가 merge 됐다 — 대상은 이 방의 명단에서 빠졌다.
    Removed { commit_seq: i64, epoch: i64 },
    /// commit 은 올라갔지만 이 페이지에 echo 가 없었다 — 다음 `poll` 이 merge 한다.
    Posted { commit_seq: i64 },
    /// 이 기기의 commit 이 아직 echo 되지 않았다(또는 초대 Welcome 이 대기 중) — `poll` 뒤 다시.
    Pending,
    /// 409 cas_mismatch: 방이 먼저 바뀌었다 — 대기 commit 을 버렸다(`clear_pending`), 다음 `poll` 뒤 다시.
    Raced,
    /// 대상이 이 방의 MLS 명단에 없다(이미 빠졌다).
    NotMember,
}

/// HTTP 바이트 전송(호스트 구현). `url` = base + 경로·쿼리, `headers` 에는 CF Access 헤더가 들어 있을 수 있다.
#[uniffi::export(foreign)]
pub trait HttpTransport: Send + Sync {
    fn send(&self, method: String, url: String, headers: Vec<HttpHeader>, body: Option<Vec<u8>>) -> Result<HttpResponse, RoomError>;
}

/// 방 관찰자(호스트 구현).
#[uniffi::export(foreign)]
pub trait RoomObserver: Send + Sync {
    /// 그룹 상태와 동기화 위치를 원자적으로 저장한다(tmp→fsync→rename). 돌아오기 전에는 바이트가 나가지 않는다.
    fn persist(&self, state: Vec<u8>, sync: RoomSyncState) -> Result<(), RoomError>;
    fn event(&self, event: RoomEvent);
    /// 다른 기기의 복호화된 application 메시지(페이지 순서). `client_id` 가 `file-v1-…` 이면 첨부(relay-app 규칙).
    /// `created_at` = 릴레이 기록 시각(Unix **초**, 릴레이가 주지 않으면 0) — 호스트는 이것을 글 시각으로 저장하고
    /// 0 일 때만 받은 시각으로 대신한다(공유 벡터 `messageTime`, #1110 — 웹 `room.js` · iOS `RoomSyncEngine.sentAt` 과 같은 규칙).
    fn application(&self, seq: i64, sender: String, client_id: String, plaintext: Vec<u8>, created_at: i64) -> Result<(), RoomError>;
    /// 방이 정지했다(`reason` = 정책 거부 코드 또는 `history_gap`). 재시작 뒤에도 정지가 유지되게 저장한다.
    fn halted(&self, reason: String, detail: String, sync: RoomSyncState) -> Result<(), RoomError>;
}

/// host-core `Client` 가 호스트 전송을 쓰게 하는 어댑터(`MlsRoom`·`MlsLobby` 공용).
pub(crate) struct ForeignTransport(pub(crate) Arc<dyn HttpTransport>);

impl api::Transport for ForeignTransport {
    fn send(
        &self, base: &str, method: &str, path_qs: &str, body: Option<&[u8]>, extra_headers: &[(&str, &str)],
    ) -> Result<Response, RelayError> {
        let headers = extra_headers
            .iter()
            .map(|(name, value)| HttpHeader { name: (*name).to_string(), value: (*value).to_string() })
            .collect();
        let resp = self
            .0
            .send(method.to_string(), format!("{base}{path_qs}"), headers, body.map(<[u8]>::to_vec))
            .map_err(|e| RelayError::Http(HttpError::Io(std::io::Error::other(e.to_string()))))?;
        Ok(Response { status: resp.status, body: resp.body })
    }
}

/// 한 방 = 파사드 `Device` 하나 + 동기화 위치. 메서드는 `&self`, 내부 Mutex 로 직렬화(uniffi Object 는 Send+Sync).
#[derive(uniffi::Object)]
pub struct MlsRoom {
    identity: String,
    inner: Mutex<Inner>,
    /// file-v2 blob 받기·올리기(#366 C)는 방 잠금 **밖**에서 한다(최대 50 MiB — 그동안 `poll`·`send` 가 막히지 않게, `MlsLobby.watch`
    /// 와 같은 방식): 호출마다 이 주소·전송·토큰으로 전용 `Client` 를 만든다. 토큰은 `set_access_token` 이 함께 바꾼다.
    blob_base: String,
    blob_transport: Arc<dyn HttpTransport>,
    blob_token: Mutex<Option<String>>,
}

struct Inner {
    device: Device,
    sync: RoomSync,
    sends: u64,
    /// 409 cas_mismatch 로 밀린 평문(시도 횟수·client_id 종류와 함께) — 다음 poll 뒤 순서대로 다시 보낸다.
    retry: VecDeque<Queued>,
    /// 릴레이가 아는 **같은 사람(actor)의** 읽음 위치(#571 B): `GET /events` 의 `read_seq` 와 `mark_read` 의 응답을 max 로 모은다.
    /// 영속하지 않는다 — 다음 `poll` 이 다시 실어 온다(옛 릴레이는 0). MLS 커서·ack 와 무관한 안내 신호다.
    read_seq: i64,
    /// `invite` 가 올린 commit 의 Welcome(대상·commit seq 와 함께) — 자기 echo 가 merge 된 뒤(`after_page`) 올린다. `RoomSyncState`
    /// 에 실려 영속된다(#574 후속): commit 이 나가기 전에 디스크에 있고, 올린 뒤에 지워진다.
    pending_invite: Option<PendingInvite>,
    /// 마지막으로 올린 Welcome(`invite` 가 결과에 싣는다).
    last_welcome: Option<PostedEvent>,
    client: Client,
    observer: Arc<dyn RoomObserver>,
}

/// 재시도 큐 한 항목. `file_v2` 는 그 평문이 file-v2 설명자라는 표시 — 다시 보낼 때도 `file-v2-<uuid>` 로 나가야 한다
/// (`<identity>-n` 으로 나가면 받는 쪽이 파일 키가 든 설명자를 글로 보여 준다).
struct Queued {
    plaintext: Vec<u8>,
    attempts: u32,
    file_v2: bool,
}

/// 재시도 상한(봇 `MAX_ECHO_ATTEMPTS` 와 같음).
const MAX_SEND_ATTEMPTS: u32 = 8;

fn snapshot_state(inner: &Inner) -> RoomSyncState {
    let s = &inner.sync;
    RoomSyncState {
        room: s.room.clone(), cursor: s.cursor, epoch: s.epoch, joined: s.joined, joinable: s.joinable,
        acked: s.acked, ack_sent: s.ack_sent, ack_disabled: s.ack_disabled, halted: s.halted, sends: inner.sends,
        pending_invite: inner.pending_invite.clone(),
    }
}

fn require_identifier(what: &str, s: &str) -> Result<(), RoomError> {
    if api::is_identifier(s) { Ok(()) } else { Err(RoomError::Host { reason: format!("invalid {what}: {s:?}") }) }
}

#[uniffi::export]
impl MlsRoom {
    /// 새 신원·새 방(그룹은 아직 없다 — `dispatch("create")` 또는 Welcome `poll`).
    #[uniffi::constructor]
    pub fn new(
        identity: String, room: String, base_url: String, transport: Arc<dyn HttpTransport>, observer: Arc<dyn RoomObserver>,
    ) -> Result<Arc<Self>, RoomError> {
        require_identifier("identity", &identity)?;
        require_identifier("room", &room)?;
        let device = Device::new(&identity).map_err(|e| mls_err(rejected(e)))?;
        let sync = RoomSync { room, joinable: true, ..RoomSync::default() };
        Ok(Self::assemble(identity, device, sync, 0, base_url, transport, observer))
    }

    /// 영속된 상태로 복원(`RoomObserver::persist` 가 받은 두 값).
    #[uniffi::constructor]
    pub fn import(
        identity: String, room: String, state: Vec<u8>, sync: RoomSyncState, base_url: String,
        transport: Arc<dyn HttpTransport>, observer: Arc<dyn RoomObserver>,
    ) -> Result<Arc<Self>, RoomError> {
        require_identifier("identity", &identity)?;
        require_identifier("room", &room)?;
        if sync.room != room {
            return Err(RoomError::Host { reason: format!("sync state is for room {:?}, not {room:?}", sync.room) });
        }
        let device = Device::import_state(&identity, &state).map_err(|e| mls_err(rejected(e)))?;
        let restored = RoomSync {
            room, cursor: sync.cursor, epoch: sync.epoch, joined: sync.joined, joinable: sync.joinable, dirty: false,
            acked: sync.acked, ack_sent: sync.ack_sent, ack_disabled: sync.ack_disabled, halted: sync.halted,
            ..RoomSync::default()
        };
        // 대기 Welcome(#574 후속): 모양이 온전한 것만 이어 받는다 — 빈 Welcome·대상 없음·식별자 위반은 올릴 수 없으니 버린다.
        let pending_invite = sync
            .pending_invite
            .filter(|p| !p.welcome.is_empty() && !p.targets.is_empty() && p.targets.iter().all(|t| api::is_identifier(t)));
        let room = Self::assemble(identity, device, restored, sync.sends, base_url, transport, observer);
        room.lock()?.pending_invite = pending_invite;
        Ok(room)
    }

    /// 다른 기기 상태로 이 방을 **시작**한다(#366 3c, iOS `LobbyKeyring.adoptRoom` 과 같은 규칙). 두 용도:
    /// - 로비 시드(`MlsLobby::seed_state`)로 방을 새로 만들 때(`after` = 0) — 서명키가 로비·다른 방들과 같아야
    ///   릴레이 정책 체인(기기당 키 1개)과 어긋나지 않는다(`new` 는 새 서명키를 만든다).
    /// - 로비 key package 로 받은 Welcome(`MlsLobby::welcomes`)을 열 때 — 그 key package 의 비밀은 로비 상태에만 있으니
    ///   그 상태로 엔진을 만들고 커서를 Welcome 앞(`after` = `seq - 1`)에 둔다. 다음 `poll` 이 join 한다.
    ///
    /// 그룹은 아직 없다(`dispatch("create")` 또는 Welcome `poll`). 돌아오기 전에 `persist` 를 한 번 부른다 — 상태·동기화 쌍이
    /// 네트워크 전에 디스크에 있어야 한다(§4 불변식 3).
    #[uniffi::constructor]
    #[allow(clippy::too_many_arguments)]
    pub fn adopt(
        identity: String, room: String, state: Vec<u8>, after: i64, base_url: String,
        transport: Arc<dyn HttpTransport>, observer: Arc<dyn RoomObserver>,
    ) -> Result<Arc<Self>, RoomError> {
        require_identifier("identity", &identity)?;
        require_identifier("room", &room)?;
        if after < 0 {
            return Err(RoomError::Host { reason: format!("adopt: cursor {after} must not be negative") });
        }
        let device = Device::import_state(&identity, &state).map_err(|e| mls_err(rejected(e)))?;
        let sync = RoomSync { room, cursor: after, acked: after, ack_sent: after, joinable: true, ..RoomSync::default() };
        let adopted = Self::assemble(identity, device, sync, 0, base_url, transport, observer);
        {
            let mut inner = adopted.lock()?;
            let mut host = Host { inner: &mut inner, identity: &adopted.identity, file_v2: false };
            room::SendHost::persist(&mut host).map_err(relay_err)?;
        }
        Ok(adopted)
    }

    pub fn identity(&self) -> String {
        self.identity.clone()
    }

    /// CF Access 토큰 교체(`None` = 인증 없음). 다음 요청부터 쓴다.
    pub fn set_access_token(&self, token: Option<String>) -> Result<(), RoomError> {
        let mut inner = self.lock()?;
        inner.client.set_access(match token.clone() { Some(t) => Access::Static(t), None => Access::None });
        *self.blob_token.lock().map_err(|_| RoomError::Host { reason: "blob token lock poisoned".into() })? = token;
        Ok(())
    }

    /// `POST /v2/rooms/{room}/close`(§3.4 B1, #366 3c): 방을 닫는다 — 멤버 전원이 그 뒤 410 `room_closed` 를 읽는다.
    /// 참 = 닫혔다(이미 닫혀 있었어도), 거짓 = 릴레이에 그 방이 없다(첫 초대가 나가지 않은 로컬 방). 403 `not_a_member` 등은
    /// `Relay` 오류. 로컬 상태는 그대로 — 버리는 것은 호스트 몫.
    pub fn close_room(&self) -> Result<bool, RoomError> {
        let inner = self.lock()?;
        inner.client.close_room(&inner.sync.room, &self.identity).map_err(relay_err)
    }

    /// 릴레이가 아는 **같은 사람(actor)의** 읽음 위치(#571 B): 마지막 `poll` 의 `GET /events` `read_seq` 와 이 기기의 `mark_read`
    /// 응답 중 큰 값. 영속하지 않으므로 재시작 뒤 첫 `poll` 전에는 0 — 호스트는 자기 로컬 값과 `max` 로 합쳐 쓴다(웹 `mergeRelayRead`).
    /// 옛 릴레이(필드 없음)는 늘 0.
    pub fn read_seq(&self) -> Result<i64, RoomError> {
        Ok(self.lock()?.read_seq)
    }

    /// `POST /v2/rooms/{room}/read {device, seq}`(#571 B): 이 기기가 `seq` 까지 봤다고 알린다. 릴레이는 (방, actor) 당 하나를
    /// `max` 로 보관하고 그 결과를 답하므로, 돌려주는 값은 `seq` 보다 클 수 있다(다른 기기가 더 읽었다). 이미 알고 있는 위치
    /// (`read_seq()`) 이하면 보내지 않고 그 값을 돌려준다. 옛 릴레이(라우트 없음 — 봉투 없는 404)와 404 `no_such_room`(첫 초대가
    /// 나가지 않은 로컬 방)은 **무시**하고 알고 있는 값을 돌려준다 — `close_room` 의 "없는 방 = 거짓" 과 같은 결. 그 밖의 봉투
    /// (410 `room_closed` · 403 `not_a_member`/`device_not_allowed` · 400 `bad_seq`)·전송 실패는 `Relay` 오류 — 안내 신호이므로
    /// 호스트는 로그만 남기고 넘어가도 된다. MLS 커서·ack 는 건드리지 않는다.
    pub fn mark_read(&self, seq: i64) -> Result<i64, RoomError> {
        if seq < 0 {
            return Err(RoomError::Host { reason: format!("mark_read: seq {seq} must not be negative") });
        }
        let mut inner = self.lock()?;
        if seq <= inner.read_seq {
            return Ok(inner.read_seq);
        }
        match inner.client.post_read(&inner.sync.room, &self.identity, seq) {
            Ok(answered) => {
                inner.read_seq = inner.read_seq.max(answered);
                Ok(inner.read_seq)
            }
            Err(RelayError::Status { status: 404 }) => Ok(inner.read_seq),
            Err(RelayError::Api { status: 404, code }) if code == "no_such_room" => Ok(inner.read_seq),
            Err(err) => Err(relay_err(err)),
        }
    }

    /// 동기화 한 바퀴(봇 `poll_room` 과 같은 순서). 상태가 움직였으면 끝에 영속한다.
    pub fn poll(&self) -> Result<(), RoomError> {
        let mut inner = self.lock()?;
        let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
        room::poll(&mut host, &self.identity).map_err(relay_err)?;
        if host.sync().dirty {
            room::SendHost::persist(&mut host).map_err(relay_err)?;
        }
        Ok(())
    }

    /// application 메시지 하나를 보낸다: 암호화 → dedup 키 예약 → 영속 → POST(review 2 B-H2).
    pub fn send(&self, plaintext: Vec<u8>) -> Result<SendResult, RoomError> {
        let mut inner = self.lock()?;
        let outcome = {
            let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
            room::send_application(&mut host, &self.identity, &plaintext).map_err(relay_err)?
        };
        Ok(match outcome {
            SendOutcome::Sent { client_id, response } => {
                SendResult::Sent { client_id, seq: response.seq, epoch: response.epoch, duplicate: response.duplicate }
            }
            SendOutcome::Conflict { client_id, .. } => {
                inner.retry.push_back(Queued { plaintext, attempts: 1, file_v2: false });
                inner.observer.event(RoomEvent::Conflict { client_id: client_id.clone(), attempt: 1 });
                SendResult::Queued { client_id }
            }
            SendOutcome::AlreadyDelivered { client_id, .. } => SendResult::AlreadyDelivered { client_id },
        })
    }

    /// 이 기기가 만든 commit(`dispatch("invite_with_commit")`/`remove_pending`)을 올린다. merge 는 자기 echo 를
    /// `poll` 이 만날 때(`OwnCommitMerged`) — 그 뒤 초대라면 `post_welcome`.
    pub fn post_commit(&self, commit: Vec<u8>) -> Result<PostedEvent, RoomError> {
        self.post_kind("commit", commit, Vec::new())
    }

    /// Welcome 을 대상 기기들에게 올린다(릴레이가 대상에게만 보여 준다).
    pub fn post_welcome(&self, welcome: Vec<u8>, targets: Vec<String>) -> Result<PostedEvent, RoomError> {
        self.post_kind("welcome", welcome, targets)
    }

    /// 전체 그룹 상태(봉인은 호스트 몫 — Android Keystore + EncryptedFile).
    pub fn export_state(&self) -> Result<Vec<u8>, RoomError> {
        let inner = self.lock()?;
        inner.device.export_state(&self.identity).map_err(|e| mls_err(rejected(e)))
    }

    /// 이 기기의 commit(초대·내보내기)이 아직 echo 로 merge 되지 않았나(#875 — `remove` 가 `Posted` 로 끝난 방을 호스트가
    /// 「내 commit 대기」로 보게). 초대 Welcome 대기는 `sync_state().pending_invite` 로 따로 보인다.
    pub fn has_pending_commit(&self) -> Result<bool, RoomError> {
        Ok(self.lock()?.device.has_pending())
    }

    pub fn sync_state(&self) -> Result<RoomSyncState, RoomError> {
        let inner = self.lock()?;
        Ok(snapshot_state(&inner))
    }

    /// 이 방이 릴레이와 어긋났는가(#813 1단계) — `None` 이면 맞다. 판정은 `poll`·`send` 가 host-core 규칙으로 한다.
    /// 앱 화면 표시는 2단계(iOS·Android).
    pub fn relay_diverged(&self) -> Result<Option<RelayDivergedState>, RoomError> {
        let inner = self.lock()?;
        Ok(inner.sync.diverged.as_ref().map(|d| RelayDivergedState {
            reason: d.reason.as_str().to_string(), relay_epoch: d.relay_epoch, local_epoch: d.local_epoch,
        }))
    }

    /// 형제 기기 초대(#574, 봇 `invite`·웹 `room.js invite` 와 같은 순서): 대상의 key package 를 방 풀 → 로비 순으로 소비 →
    /// `invite_with_commit` → 대기 Welcome 을 `sync` 에 싣고 영속 → commit 게시 → `poll`(자기 echo 를 merge) → Welcome 게시(대상에게만).
    /// 409 cas_mismatch 면 대기 commit 을 버리고 `Raced`; 이 페이지에 echo 가 없으면 `Posted`(Welcome 은 다음 `poll` 의 `after_page` 가
    /// 올린다 — 재시작 뒤에도, 대기 Welcome 이 영속되므로). 참여 전·정지된 방은 `Host` 오류.
    pub fn invite(&self, target: String) -> Result<MlsInvite, RoomError> {
        require_identifier("target", &target)?;
        let mut inner = self.lock()?;
        if inner.sync.halted {
            return Err(RoomError::Host { reason: "room is halted".into() });
        }
        if !inner.sync.joined {
            return Err(RoomError::Host { reason: "not a member of this room yet".into() });
        }
        if inner.device.has_pending() || inner.pending_invite.is_some() {
            return Ok(MlsInvite::Pending);
        }
        let room = inner.sync.room.clone();
        let pkg = match inner.client.consume_key_package(&room, &target, &self.identity).map_err(relay_err)? {
            Some(pkg) => pkg,
            None => match inner.client.consume_lobby_key_package(&room, &target, &self.identity).map_err(relay_err)? {
                Some(pkg) => pkg,
                None => return Ok(MlsInvite::NoKeyPackage),
            },
        };
        if api::ref_hex(&pkg.bytes) != pkg.key_ref {
            return Err(RoomError::Mls { reason: "consumed key package bytes do not match its sha256 ref".into() });
        }
        let framed = dispatch_guarded(&mut inner.device, &self.identity, "invite_with_commit", &pkg.bytes).map_err(mls_err)?;
        // `u32 LE commit_len ‖ commit ‖ welcome`
        let bad = || RoomError::Mls { reason: "invite frame".into() };
        if framed.len() < 4 { return Err(bad()); }
        let n = u32::from_le_bytes(framed[0..4].try_into().map_err(|_| bad())?) as usize;
        if framed.len() < 4 + n { return Err(bad()); }
        let (commit, welcome) = (framed[4..4 + n].to_vec(), framed[4 + n..].to_vec());
        // 대기 Welcome 은 commit 이 나가기 **전에** 디스크에(persist-before-bytes-leave, #574 후속): 게시 뒤 어디서 죽어도 재시작한
        // `poll` 이 echo 를 merge 하고 올린다. seq 는 게시 응답 뒤에 채운다(그 전에 죽으면 0 — echo 는 `has_pending` 으로 알아본다).
        inner.pending_invite = Some(PendingInvite { commit_seq: 0, targets: vec![target], welcome });
        inner.last_welcome = None;
        inner.sync.dirty = true;
        {
            let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
            room::SendHost::persist(&mut host).map_err(relay_err)?;
        }
        let posted = match Self::post_kind_in(&mut inner, &self.identity, "commit", commit, Vec::new()) {
            Ok(posted) => posted,
            Err(err) => {
                // 릴레이가 받지 않은 commit 은 버린다(봇과 같음) — 그 Welcome 도 함께, 그 상태도 디스크에.
                let _ = dispatch_guarded(&mut inner.device, &self.identity, "clear_pending", &[]);
                inner.pending_invite = None;
                inner.sync.dirty = true;
                let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
                room::SendHost::persist(&mut host).map_err(relay_err)?;
                return match err {
                    RelayError::Api { status: 409, ref code } if code == "cas_mismatch" => Ok(MlsInvite::Raced),
                    other => Err(relay_err(other)),
                };
            }
        };
        if let Some(pending) = inner.pending_invite.as_mut() {
            pending.commit_seq = posted.seq;
        }
        inner.sync.dirty = true;
        {
            let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
            room::poll(&mut host, &self.identity).map_err(relay_err)?;
            if host.sync().dirty {
                room::SendHost::persist(&mut host).map_err(relay_err)?;
            }
        }
        Ok(match inner.last_welcome.take() {
            Some(w) => MlsInvite::Invited { commit_seq: posted.seq, welcome_seq: w.seq, epoch: w.epoch },
            None => MlsInvite::Posted { commit_seq: posted.seq },
        })
    }

    /// 형제 기기 내보내기(#875 — 멈춘 참여 복구의 첫 절반, 봇 steward `remove` 와 같은 순서): 명단에서 대상의 키를 찾아
    /// `remove_pending` → 상태 영속 → commit 게시(커밋 뒤 멤버 목록 포함, #900) → `poll`(자기 echo 를 merge).
    /// 409 cas_mismatch 면 대기 commit 을 버리고 `Raced`, 그 밖의 게시 실패도 대기 commit 을 버리고 오류. 자기 자신·참여 전·정지된 방은 `Host` 오류.
    pub fn remove(&self, target: String) -> Result<MlsRemove, RoomError> {
        require_identifier("target", &target)?;
        if target == self.identity {
            return Err(RoomError::Host { reason: "cannot remove this device".into() });
        }
        let mut inner = self.lock()?;
        if inner.sync.halted {
            return Err(RoomError::Host { reason: "room is halted".into() });
        }
        if !inner.sync.joined {
            return Err(RoomError::Host { reason: "not a member of this room yet".into() });
        }
        if inner.device.has_pending() || inner.pending_invite.is_some() {
            return Ok(MlsRemove::Pending);
        }
        let frame = inner.device.members().map_err(|e| mls_err(rejected(e)))?;
        let roster = native_mls_host::policy::parse_roster(&frame).ok_or_else(|| RoomError::Mls { reason: "roster frame".into() })?;
        let Some(key) = roster.into_iter().find(|m| m.id == target).map(|m| m.key) else {
            return Ok(MlsRemove::NotMember);
        };
        let commit = dispatch_guarded(&mut inner.device, &self.identity, "remove_pending", &key).map_err(mls_err)?;
        // 대기 commit 상태는 commit 이 나가기 전에 디스크에(persist-before-bytes-leave — `invite` 와 같다).
        inner.sync.dirty = true;
        {
            let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
            room::SendHost::persist(&mut host).map_err(relay_err)?;
        }
        let posted = match Self::post_kind_in(&mut inner, &self.identity, "commit", commit, Vec::new()) {
            Ok(posted) => posted,
            Err(err) => {
                let _ = dispatch_guarded(&mut inner.device, &self.identity, "clear_pending", &[]);
                inner.sync.dirty = true;
                let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
                room::SendHost::persist(&mut host).map_err(relay_err)?;
                return match err {
                    RelayError::Api { status: 409, ref code } if code == "cas_mismatch" => Ok(MlsRemove::Raced),
                    other => Err(relay_err(other)),
                };
            }
        };
        inner.sync.dirty = true;
        {
            let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
            room::poll(&mut host, &self.identity).map_err(relay_err)?;
            if host.sync().dirty {
                room::SendHost::persist(&mut host).map_err(relay_err)?;
            }
        }
        Ok(if inner.device.has_pending() {
            MlsRemove::Posted { commit_seq: posted.seq }
        } else {
            MlsRemove::Removed { commit_seq: posted.seq, epoch: inner.sync.epoch }
        })
    }

    /// `MlsDevice::dispatch` 와 같은 진입점·같은 롤백(초대·key package·create 등). 성공하면 바로 영속한다 —
    /// 돌려받은 바이트(key package·commit·Welcome)가 릴레이로 나가기 전에 그 상태가 디스크에 있어야 한다.
    pub fn dispatch(&self, method: String, input: Vec<u8>) -> Result<Vec<u8>, MlsError> {
        let mut inner = self.lock().map_err(|e| MlsError::Invalid { reason: e.to_string() })?;
        let output = dispatch_guarded(&mut inner.device, &self.identity, &method, &input)?;
        // 방을 만들었거나(create) Welcome 으로 들어갔으면(join) 이제 멤버다 — 봇 steward 의 `create` 와 같다.
        if method == "create" || method == "join" {
            inner.sync.joined = true;
        }
        inner.sync.dirty = true;
        let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: false };
        room::SendHost::persist(&mut host).map_err(|e| MlsError::Invalid { reason: format!("persist: {e}") })?;
        Ok(output)
    }

    /// file-v2 첨부 열기(#366 C — FILE-V2 §4.3): 설명자 바이트(이력 attachment 칸 그대로) → `GET …/blobs/<id>`(방 잠금 밖) →
    /// 길이 → sha256 = blob → AES-256-GCM(AAD) → 크기. 오류: 설명자가 틀리면 `Host{"file-v2 <사유>"}`, 받은 바이트가 어긋나면
    /// `Host{"file-v2 integrity"}`(다시 받기), 릴레이(403 `not_a_member` · 404 `no_such_blob` · 410 · 전송 실패)는 `Relay{transient}`.
    pub fn open_file_v2(&self, descriptor: Vec<u8>) -> Result<Vec<u8>, RoomError> {
        let parsed = native_mls_host::file_v2::parse_descriptor(&descriptor).map_err(file_v2_err)?;
        let room = self.lock()?.sync.room.clone();
        let ciphertext = self.blob_client()?.get_blob(&room, &self.identity, &parsed.blob).map_err(relay_err)?;
        let plaintext = native_mls_host::file_v2::open(&ciphertext, &parsed).map_err(file_v2_err)?;
        Ok(plaintext.to_vec())
    }

    /// file-v2 첨부 보내기(#366 C — FILE-V2 §2·§3, 웹 `file-v2-outbox.js`·봇 #761 과 같은 순서): 새 키·nonce 로 봉인 →
    /// `POST …/blobs`(방 잠금 밖, 멱등) → 응답 id = sha256(암호문) 확인 → 설명자를 바깥 client_id `file-v2-<uuid>` 로 게시
    /// (암호화 → 영속 → POST, `send` 와 같은 B-H2). 409 cas_mismatch 면 `Queued` — 다음 `poll` 이 **file-v2 client_id 그대로** 다시 보낸다.
    /// `mime` 이 없으면 내용으로 정한다. `name` 은 FILE-V2 §1 `name` 규칙(1~255자, 제어 문자 없음) — 마지막 경로 조각만 넘긴다.
    /// 참여 전·정지된 방은 업로드 전에 `Host` 오류. 업로드 뒤 게시가 실패(`Relay` 오류)하면 호스트가 같은 파일로 다시 부르면 된다 —
    /// 다시 부르면 새 키로 봉인하므로 새 blob 이 생긴다(앞 blob 은 아무 설명자도 가리키지 않는 고아 — 릴레이 보존 정리 몫).
    pub fn send_file_v2(&self, plaintext: Vec<u8>, mime: Option<String>, name: Option<String>) -> Result<MlsFileV2Outgoing, RoomError> {
        use native_mls_host::file_v2 as core;
        let room = {
            let inner = self.lock()?;
            if inner.sync.halted {
                return Err(RoomError::Host { reason: "room is halted".into() });
            }
            if !inner.sync.joined {
                return Err(RoomError::Host { reason: "not a member of this room yet".into() });
            }
            inner.sync.room.clone()
        };
        let mime = mime.unwrap_or_else(|| core::sniff_mime(&plaintext).to_string());
        let sealed = core::seal(&plaintext, &mime, name.as_deref()).map_err(file_v2_err)?;
        let id = self.blob_client()?.post_blob(&room, &self.identity, &sealed.ciphertext).map_err(relay_err)?;
        if id != sealed.blob {
            return Err(RoomError::Host { reason: "file-v2 upload id mismatch".into() });
        }
        let descriptor = sealed.descriptor.to_vec();
        let mut inner = self.lock()?;
        let outcome = {
            let mut host = Host { inner: &mut inner, identity: &self.identity, file_v2: true };
            room::send_application(&mut host, &self.identity, &descriptor).map_err(relay_err)?
        };
        let result = match outcome {
            SendOutcome::Sent { client_id, response } => {
                SendResult::Sent { client_id, seq: response.seq, epoch: response.epoch, duplicate: response.duplicate }
            }
            SendOutcome::Conflict { client_id, .. } => {
                inner.retry.push_back(Queued { plaintext: descriptor.clone(), attempts: 1, file_v2: true });
                inner.observer.event(RoomEvent::Conflict { client_id: client_id.clone(), attempt: 1 });
                SendResult::Queued { client_id }
            }
            SendOutcome::AlreadyDelivered { client_id, .. } => SendResult::AlreadyDelivered { client_id },
        };
        Ok(MlsFileV2Outgoing {
            result, descriptor, blob: sealed.blob.clone(), size: plaintext.len() as u64, kind: core::kind_for(&mime).to_string(), mime,
        })
    }
}

impl MlsRoom {
    #[allow(clippy::too_many_arguments)]
    fn assemble(
        identity: String, device: Device, sync: RoomSync, sends: u64, base_url: String,
        transport: Arc<dyn HttpTransport>, observer: Arc<dyn RoomObserver>,
    ) -> Arc<Self> {
        let client = Client::with_transport(&base_url, Access::None, Box::new(ForeignTransport(transport.clone())));
        Arc::new(Self {
            identity,
            inner: Mutex::new(Inner {
                device, sync, sends, retry: VecDeque::new(), read_seq: 0, pending_invite: None, last_welcome: None, client, observer,
            }),
            blob_base: base_url,
            blob_transport: transport,
            blob_token: Mutex::new(None),
        })
    }

    /// 방 잠금 밖의 blob 전송용 `Client`(호출마다 새로 — `MlsLobby.watch` 와 같음).
    fn blob_client(&self) -> Result<Client, RoomError> {
        let token = self.blob_token.lock().map_err(|_| RoomError::Host { reason: "blob token lock poisoned".into() })?.clone();
        let access = match token { Some(t) => Access::Static(t), None => Access::None };
        Ok(Client::with_transport(&self.blob_base, access, Box::new(ForeignTransport(self.blob_transport.clone()))))
    }

    fn lock(&self) -> Result<MutexGuard<'_, Inner>, RoomError> {
        self.inner.lock().map_err(|_| RoomError::Host { reason: "room lock poisoned".into() })
    }

    fn post_kind(&self, kind: &str, bytes: Vec<u8>, targets: Vec<String>) -> Result<PostedEvent, RoomError> {
        let mut inner = self.lock()?;
        Self::post_kind_in(&mut inner, &self.identity, kind, bytes, targets).map_err(relay_err)
    }

    /// 잠금을 쥔 채로 게시(`post_kind`·`invite`·`after_page` 공용): dedup 키 예약 → 영속 → POST.
    fn post_kind_in(inner: &mut Inner, identity: &str, kind: &str, bytes: Vec<u8>, targets: Vec<String>) -> Result<PostedEvent, RelayError> {
        let mut host = Host { inner, identity, file_v2: false };
        let client_id = room::SendHost::reserve_client_id(&mut host);
        host.sync().dirty = true;
        room::SendHost::persist(&mut host)?;
        let (room, epoch) = (host.inner.sync.room.clone(), host.inner.sync.epoch);
        // #900: 정책이 켜진 릴레이(server.go M3b)는 commit 에 **커밋 뒤** 멤버 목록을 요구한다(없으면 400
        // commit_members_required). 봇 steward·웹 `membersWire`·iOS RoomMembership 과 같은 규칙: 파사드
        // `members_after_pending` 명단을 기기 ID 순으로, actor = 기기 ID 의 첫 `-` 앞.
        let roster: Vec<String> = if kind == "commit" {
            let frame = host.inner.device.members_after_pending().map_err(|_| RelayError::Local("post-commit roster unavailable"))?;
            let mut ids: Vec<String> = native_mls_host::policy::parse_roster(&frame)
                .ok_or(RelayError::Local("post-commit roster frame"))?
                .into_iter()
                .map(|m| m.id)
                .collect();
            ids.sort();
            ids.dedup();
            ids
        } else {
            Vec::new()
        };
        let members: Vec<api::MemberWire> =
            roster.iter().map(|id| api::MemberWire { device: id, actor: id.split('-').next().unwrap_or(id) }).collect();
        let post = EventPost {
            device: identity, client_id: &client_id, kind, epoch, revision: None, group_id: &room,
            targets, members, bytes,
        };
        let resp = host.inner.client.post_event(&room, &post)?;
        Ok(PostedEvent { seq: resp.seq, epoch: resp.epoch, duplicate: resp.duplicate })
    }
}

// ---- host-core 쪽 어댑터 ----

/// 파사드 `Device` 를 host-core `MlsGroup` 으로(봇 `Bound` 와 같은 프레이밍).
pub(crate) struct Bound<'a> {
    dev: &'a mut Device,
    own: &'a str,
    room: &'a str,
}

impl room::MlsGroup for Bound<'_> {
    type Snapshot = Zeroizing<Vec<u8>>;
    fn snapshot(&self) -> Result<Self::Snapshot, ()> {
        self.dev.export_state(self.own).map(Zeroizing::new).map_err(drop)
    }
    fn restore(&mut self, snapshot: &Self::Snapshot) -> Result<(), ()> {
        *self.dev = Device::import_state(self.own, snapshot).map_err(drop)?;
        Ok(())
    }
    fn stage_commit(&mut self, commit: &[u8]) -> Result<Vec<u8>, ()> { self.dev.stage_commit(commit).map_err(drop) }
    fn merge_staged(&mut self) -> Result<(), ()> { self.dev.merge_staged().map_err(drop) }
    fn discard_staged(&mut self) { let _ = self.dev.discard_staged(); }
    fn members(&self) -> Result<Vec<u8>, ()> { self.dev.members().map_err(drop) }
    fn join(&mut self, welcome: &[u8]) -> Result<(), ()> { self.dev.join(welcome).map_err(drop) }
    fn decrypt(&mut self, ciphertext: &[u8]) -> Result<(Vec<u8>, Vec<u8>), ()> {
        decrypt_frame(self.dev, self.room, ciphertext)
    }
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Vec<u8>, ()> {
        encrypt_frame(self.dev, self.room, self.own, plaintext)
    }
    fn epoch(&self) -> Option<u64> { self.dev.epoch() }
}

struct Host<'a> {
    inner: &'a mut Inner,
    identity: &'a str,
    /// 참이면 이번 송신의 바깥 client_id 를 `file-v2-<uuid>` 로(FILE-V2 §1 — 받는 쪽이 평문을 설명자로 읽고 **글로 보이지 않는다**).
    /// `send_file_v2` 와 그 재시도만 켠다. 거짓이면 `<identity>-<8 hex>`.
    file_v2: bool,
}

impl room::RoomAccess for Host<'_> {
    type Group<'g> = Bound<'g> where Self: 'g;
    fn sync(&mut self) -> &mut RoomSync { &mut self.inner.sync }
    fn group(&mut self) -> Bound<'_> {
        let inner = &mut *self.inner;
        Bound { dev: &mut inner.device, own: self.identity, room: &inner.sync.room }
    }
}

impl room::RoomHost for Host<'_> {
    fn fetch(&mut self, room: &str, after: i64, ack: Option<i64>) -> Result<api::EventsResponse, RelayError> {
        let page = self.inner.client.get_events(room, self.identity, after, ack)?;
        // #571 B: 같은 사람의 다른 기기가 읽은 위치 — 줄어들지 않는다(옛 릴레이는 0 을 실어 오므로 그대로).
        self.inner.read_seq = self.inner.read_seq.max(page.read_seq);
        Ok(page)
    }

    fn report(&mut self, event: SyncEvent<'_>) {
        let mapped = match event {
            SyncEvent::AckRefused { ack, status, code } => RoomEvent::AckRefused { ack, status, code: code.to_string() },
            SyncEvent::Joined { epoch, seq } => RoomEvent::Joined { epoch, seq },
            SyncEvent::WelcomeIgnored { seq, joined } => RoomEvent::WelcomeIgnored { seq, joined },
            SyncEvent::Rejected { seq, kind, bytes } => RoomEvent::Rejected { seq, kind: kind.to_string(), bytes: bytes as u64 },
            SyncEvent::CommitApplied { ev, report, members, outer_checked } => RoomEvent::CommitApplied {
                seq: ev.seq, committer: ev.device.clone(), epoch: ev.epoch + 1,
                adds: report.adds.iter().map(|m| m.id.clone()).collect(),
                removes: report.removes.iter().map(|m| m.id.clone()).collect(),
                members: members.to_vec(), outer_checked,
            },
            // 복호화된 본문은 `application` 콜백으로 간다 — 로그에는 길이만.
            SyncEvent::Application { .. } => return,
            SyncEvent::Undecryptable { seq, bytes } => RoomEvent::Undecryptable { seq, bytes: bytes as u64 },
        };
        self.inner.observer.event(mapped);
    }

    fn halt(&mut self, halt: Halt<'_>) -> Result<(), RelayError> {
        let (reason, detail) = match halt {
            Halt::Refused { ev, refusal } => {
                // 거부된 commit 은 버려졌고 epoch 는 그대로 — 그 사실(halted)이 상태와 함께 저장돼야 한다.
                self.inner.sync.dirty = true;
                (refusal.reason.to_string(), format!("seq {} committer {} epoch {} {}", ev.seq, ev.device, ev.epoch, refusal.detail))
            }
            Halt::Gap { first_seq, relay_epoch, from, to } => (
                "history_gap".to_string(),
                format!("after {} first_seq {first_seq} missing {from}..{to} epoch {} relay_epoch {relay_epoch}",
                        self.inner.sync.cursor, self.inner.sync.epoch),
            ),
        };
        let snapshot = snapshot_state(self.inner);
        self.inner.observer.halted(reason, detail, snapshot).map_err(host_err)
    }

    fn application(&mut self, ev: &StoredRow, sender: Vec<u8>, plaintext: Vec<u8>) -> Result<(), RelayError> {
        self.inner
            .observer
            .application(ev.seq, String::from_utf8_lossy(&sender).into_owned(), ev.client_id.clone(), plaintext, ev.created_at)
            .map_err(host_err)
    }

    fn own_event(&mut self, ev: &StoredRow) -> Result<(), RelayError> {
        if ev.kind == "commit" && self.inner.device.has_pending() {
            // 이 기기가 올린 commit 이 돌아왔다: 여기서 merge 하고 epoch 를 옮긴다(봇 `own_commit_echo`).
            let outcome = room::guarded(&mut self.group(), |g| g.dev.merge_pending().map_err(drop))?;
            let event = match outcome {
                Ok(()) => {
                    self.inner.sync.epoch = ev.epoch + 1;
                    self.inner.sync.dirty = true;
                    // 대기 Welcome 의 commit 이 이것이다(#574 후속): 게시 응답 전에 멈췄던 재시작이면 seq 를 여기서 안다.
                    if let Some(pending) = self.inner.pending_invite.as_mut() {
                        pending.commit_seq = ev.seq;
                    }
                    RoomEvent::OwnCommitMerged { seq: ev.seq, epoch: ev.epoch + 1 }
                }
                Err(()) => {
                    // merge 가 거부된 commit 의 Welcome 은 쓸모가 없다(#574 invite) — 버린다.
                    if let Some(pending) = self.inner.pending_invite.take() {
                        self.inner.sync.dirty = true;
                        self.inner.observer.event(RoomEvent::WelcomeDropped { commit_seq: ev.seq, targets: pending.targets });
                    }
                    RoomEvent::OwnCommitMergeRejected { seq: ev.seq }
                }
            };
            self.inner.observer.event(event);
        } else {
            self.inner.observer.event(RoomEvent::OwnEvent { seq: ev.seq, kind: ev.kind.clone() });
        }
        Ok(())
    }

    /// 이 poll 전에 밀린 것만 다시 보낸다(봇과 같은 규칙): 또 거부되면 다음 poll 로, 한도를 넘기면 버린다.
    /// 그 전에, `invite` 의 대기 Welcome(#574 후속 — 영속되어 재시작 뒤에도 여기 온다)을 처리한다. 대기 commit 이 더는 없으면
    /// 둘 중 하나다: (1) echo 가 merge 됐다(`commit_seq` 를 알고 커서가 그 뒤) → 대상에게 올린다(봇 `PendingCommit` 과 같은 순서;
    /// 실패하면 그대로 두고 다음 poll 이 다시 — 디스크에는 아직 Welcome 이 있다). (2) merge 없이 사라졌다(릴레이에 닿지 않은 commit 을
    /// 외부 commit 이 지웠다) → 올리면 안 되는 Welcome 이라 버린다(`WelcomeDropped`). 대기 commit 이 아직 있으면 echo 를 기다린다.
    fn after_page(&mut self) -> Result<(), RelayError> {
        let own = self.identity;
        if let Some(pending) = self.inner.pending_invite.clone() {
            if !self.inner.device.has_pending() {
                if pending.commit_seq > 0 && self.inner.sync.cursor >= pending.commit_seq {
                    let posted = MlsRoom::post_kind_in(self.inner, own, "welcome", pending.welcome, pending.targets)?;
                    self.inner.pending_invite = None;
                    self.inner.sync.dirty = true;
                    self.inner.last_welcome = Some(posted);
                } else {
                    self.inner.pending_invite = None;
                    self.inner.sync.dirty = true;
                    self.inner.observer.event(RoomEvent::WelcomeDropped { commit_seq: pending.commit_seq, targets: pending.targets });
                }
            }
        }
        let due = std::mem::take(&mut self.inner.retry);
        for Queued { plaintext, attempts, file_v2 } in due {
            if attempts >= MAX_SEND_ATTEMPTS {
                self.inner.observer.event(RoomEvent::Dropped {
                    bytes: plaintext.len() as u64, error: "send replay attempts exhausted".into(),
                });
                continue;
            }
            self.file_v2 = file_v2;
            let outcome = room::send_application(self, own, &plaintext);
            self.file_v2 = false;
            match outcome {
                Ok(SendOutcome::Sent { client_id, response }) => self.inner.observer.event(RoomEvent::Replayed {
                    client_id, seq: response.seq, epoch: response.epoch,
                }),
                Ok(SendOutcome::Conflict { client_id, .. }) => {
                    self.inner.retry.push_back(Queued { plaintext, attempts: attempts + 1, file_v2 });
                    self.inner.observer.event(RoomEvent::Conflict { client_id, attempt: attempts + 1 });
                }
                Ok(SendOutcome::AlreadyDelivered { client_id, .. }) => {
                    self.inner.observer.event(RoomEvent::AlreadyDelivered { client_id });
                }
                Err(err) => {
                    self.inner.observer.event(RoomEvent::Dropped { bytes: plaintext.len() as u64, error: err.to_string() });
                    return Err(err);
                }
            }
        }
        Ok(())
    }
}

impl room::SendHost for Host<'_> {
    /// iOS 와 같은 모양 `<identity>-<8 hex>`; 카운터는 영속된다(`RoomSyncState::sends`).
    fn reserve_client_id(&mut self) -> String {
        if self.file_v2 {
            // 카운터는 건드리지 않는다(봇 `FileSender` 와 같음) — uuid 는 매번 새것이라 재시작 뒤에도 겹치지 않는다.
            return native_mls_host::file_v2::new_client_id();
        }
        self.inner.sends += 1;
        format!("{}-{:08x}", self.identity, self.inner.sends)
    }

    fn persist(&mut self) -> Result<(), RelayError> {
        let state = self.inner.device.export_state(self.identity).map_err(|_| RelayError::Local("state export rejected"))?;
        let snapshot = snapshot_state(self.inner);
        self.inner.observer.persist(state, snapshot).map_err(host_err)?;
        self.inner.sync.dirty = false;
        self.inner.sync.acked = self.inner.sync.cursor;
        Ok(())
    }

    fn post(&mut self, room: &str, post: &EventPost<'_>) -> Result<api::EventResponse, RelayError> {
        self.inner.client.post_event(room, post)
    }
}

// ---- 프레이밍(봇 session.rs 와 바이트 동일) ----

fn push_identity(out: &mut Vec<u8>, part: &[u8]) {
    out.extend_from_slice(&(part.len() as u32).to_le_bytes());
    out.extend_from_slice(part);
}

fn read_identity(bytes: &[u8], at: &mut usize) -> Option<Vec<u8>> {
    let end = at.checked_add(4)?;
    if bytes.len() < end { return None; }
    let len = u32::from_le_bytes(bytes[*at..end].try_into().ok()?) as usize;
    *at = end.checked_add(len)?;
    if bytes.len() < *at { return None; }
    Some(bytes[end..*at].to_vec())
}

/// encrypt 입력: `u32 LE room_len ‖ room ‖ u32 LE client_len ‖ client ‖ plaintext`.
fn encrypt_frame(device: &mut Device, room: &str, client_id: &str, plaintext: &[u8]) -> Result<Vec<u8>, ()> {
    let mut input = Vec::with_capacity(8 + room.len() + client_id.len() + plaintext.len());
    push_identity(&mut input, room.as_bytes());
    push_identity(&mut input, client_id.as_bytes());
    input.extend_from_slice(plaintext);
    device.encrypt(&input).map_err(drop)
}

/// decrypt 입력: `u32 LE room_len ‖ room ‖ ciphertext`; 출력(DECRYPT_FORMAT 2)에서 sender 와 평문을 꺼낸다.
fn decrypt_frame(device: &mut Device, room: &str, ciphertext: &[u8]) -> Result<(Vec<u8>, Vec<u8>), ()> {
    let mut input = Vec::with_capacity(4 + room.len() + ciphertext.len());
    push_identity(&mut input, room.as_bytes());
    input.extend_from_slice(ciphertext);
    let out = device.decrypt(&input).map_err(drop)?;
    let mut at = 0;
    let sender = read_identity(&out, &mut at).ok_or(())?;
    let _client = read_identity(&out, &mut at).ok_or(())?;
    Ok((sender, out[at..].to_vec()))
}
