//! #366 3a 호스트 게이트: `MlsRoom` 이 Rust 로 구현한 호스트 콜백(in-memory 릴레이 + 관찰자) 위에서 봇과 같은
//! 동기화·송신 규칙으로 도는지. 릴레이는 와이어 JSON 만 흉내 내는 순서 매기기(MLS 검증 없음, cas 검사만).
//! 이 파일이 깨지면 "봇·Android 가 한 코드" 라는 2단계의 전제가 깨진 것이다.
//! 릴레이·관찰자 대역은 `tests/support/mod.rs`(3c 에서 `lobby_host.rs` 와 공유).
mod support;

use std::sync::atomic::Ordering;

use family_mls_ios_ffi::{MlsInvite, MlsRoom, RelayDivergedState, RoomError, RoomEvent, SendResult};
use support::{founded_pair, ok, relay_created_at, Harness, Observer, BASE};

#[test]
fn two_rooms_roundtrip_over_the_relay() {
    let h = Harness::new();
    let ((owner, owner_obs), (peer, peer_obs)) = founded_pair(&h);

    let sent = ok(owner.send(b"hello pc".to_vec()), "owner send");
    let SendResult::Sent { client_id, seq, duplicate, .. } = sent else { panic!("expected Sent, got {sent:?}") };
    assert_eq!((seq, duplicate), (2, false));
    assert!(client_id.starts_with("owner-phone-") && client_id.len() == "owner-phone-".len() + 8, "{client_id}");
    assert!(!client_id.contains("-echo-"), "a bot must not mistake app messages for echoes");

    ok(peer.poll(), "peer poll");
    assert_eq!(peer_obs.events(), [RoomEvent::Joined { epoch: 0, seq: 1 }]);
    assert_eq!(peer_obs.texts(), [(2, "owner-phone".to_string(), "hello pc".to_string())]);
    // #1110: 릴레이 기록 시각(`created_at`)이 호스트 콜백까지 그대로 온다 — 호스트는 이것을 글 시각으로 저장한다.
    assert_eq!(*peer_obs.created.lock().unwrap(), [(2, relay_created_at(2))]);
    let sync = ok(peer.sync_state(), "peer sync");
    assert_eq!((sync.cursor, sync.joined, sync.acked), (2, true, 2), "persisted after the page: acked == cursor");

    let back = ok(peer.send(b"hello phone".to_vec()), "peer send");
    assert!(matches!(back, SendResult::Sent { seq: 3, .. }), "{back:?}");
    ok(owner.poll(), "owner poll");
    assert_eq!(owner_obs.texts(), [(3, "owner-pc".to_string(), "hello phone".to_string())]);
    assert_eq!(*owner_obs.created.lock().unwrap(), [(3, relay_created_at(3))]);
    assert!(owner_obs.events().iter().any(|e| matches!(e, RoomEvent::OwnEvent { seq: 2, .. })), "{:?}", owner_obs.events());

    // B-H2: every send persists (new sends counter) before the POST.
    let trace = h.trace();
    let persist = trace.iter().position(|l| l == "persist owner-phone cursor=0 sends=2").expect("persist before send");
    let post = trace.iter().position(|l| l.starts_with("POST application owner-phone-")).expect("post");
    assert!(persist < post, "{trace:?}");
    // The next GET acks what the first page persisted (the peer's own send does not move its cursor).
    ok(peer.poll(), "peer poll again");
    assert!(h.trace().iter().any(|l| l == "GET owner-pc after=2 ack=2"), "{:?}", h.trace());
    assert_eq!(ok(peer.sync_state(), "sync").cursor, 3, "its own echo moved the cursor");
}

#[test]
fn own_commit_merges_on_its_echo_and_the_peer_applies_it() {
    let h = Harness::new();
    let ((owner, owner_obs), (peer, peer_obs)) = founded_pair(&h);
    ok(peer.poll(), "peer joins");
    let (third, third_obs) = h.room("owner-tablet");
    let kp = ok(third.dispatch("key_package".into(), Vec::new()), "third key package");
    let framed = ok(owner.dispatch("invite_with_commit".into(), kp), "invite_with_commit");
    // `u32 LE commit_len ‖ commit ‖ welcome`
    let len = u32::from_le_bytes(framed[..4].try_into().unwrap()) as usize;
    let (commit, welcome) = (framed[4..4 + len].to_vec(), framed[4 + len..].to_vec());

    let posted = ok(owner.post_commit(commit), "post commit");
    assert_eq!(posted.epoch, 1, "the relay moved its epoch");
    ok(owner.poll(), "owner sees its own commit");
    assert!(owner_obs.events().iter().any(|e| *e == RoomEvent::OwnCommitMerged { seq: posted.seq, epoch: 1 }), "{:?}", owner_obs.events());
    assert_eq!(ok(owner.sync_state(), "sync").epoch, 1);
    ok(owner.post_welcome(welcome, vec!["owner-tablet".into()]), "post welcome");

    ok(third.poll(), "third joins");
    assert!(third_obs.events().iter().any(|e| matches!(e, RoomEvent::Joined { .. })), "{:?}", third_obs.events());
    ok(peer.poll(), "peer applies the foreign commit");
    let applied = peer_obs.events().into_iter().find(|e| matches!(e, RoomEvent::CommitApplied { .. })).expect("commit applied");
    let RoomEvent::CommitApplied { committer, adds, members, outer_checked, .. } = applied else { unreachable!() };
    assert_eq!((committer.as_str(), adds, outer_checked), ("owner-phone", vec!["owner-tablet".to_string()], false));
    assert_eq!(members, ["owner-pc", "owner-phone", "owner-tablet"]);

    ok(owner.send(b"all three".to_vec()), "owner sends at epoch 1");
    ok(peer.poll(), "peer reads");
    ok(third.poll(), "third reads");
    assert_eq!(peer_obs.texts().last().map(|t| t.2.as_str()), Some("all three"));
    assert_eq!(third_obs.texts().last().map(|t| t.2.as_str()), Some("all three"));
}

/// #813 1단계: commit 으로 세운 방(릴레이 epoch == MLS epoch)은 어긋남이 없고, 릴레이가 그 commit 앞으로 돌아가면(복원) 다음 `poll`
/// 이 `epoch_regressed` 로 알린다 — 정지하지 않고, 보내기는 릴레이 epoch 로 그대로 된다.
#[test]
fn relay_behind_the_group_is_reported_not_halted() {
    let h = Harness::new();
    let (owner, _owner_obs) = h.room("owner-phone");
    let (peer, peer_obs) = h.room("owner-pc");
    ok(owner.dispatch("create".into(), Vec::new()), "create");
    let kp = ok(peer.dispatch("key_package".into(), Vec::new()), "peer key package");
    let framed = ok(owner.dispatch("invite_with_commit".into(), kp), "invite_with_commit");
    let len = u32::from_le_bytes(framed[..4].try_into().unwrap()) as usize;
    let (commit, welcome) = (framed[4..4 + len].to_vec(), framed[4 + len..].to_vec());
    assert_eq!(ok(owner.post_commit(commit), "post commit").epoch, 1);
    ok(owner.poll(), "own echo merges");
    ok(owner.post_welcome(welcome, vec!["owner-pc".into()]), "post welcome");
    ok(peer.poll(), "peer joins");
    assert!(peer_obs.events().iter().any(|e| matches!(e, RoomEvent::Joined { .. })), "{:?}", peer_obs.events());
    ok(owner.poll(), "owner in step");
    assert_eq!(ok(owner.relay_diverged(), "owner"), None, "own commit merged on its echo");
    assert_eq!(ok(peer.relay_diverged(), "peer"), None, "joined at the Welcome's epoch");

    h.relay.rewind_epoch("room-a");
    ok(owner.poll(), "owner after the restore");
    let behind = RelayDivergedState { reason: "epoch_regressed".into(), relay_epoch: 0, local_epoch: 1 };
    assert_eq!(ok(owner.relay_diverged(), "owner"), Some(behind));
    assert!(!ok(owner.sync_state(), "sync").halted, "notify only");
    assert!(matches!(ok(owner.send(b"still here".to_vec()), "send"), SendResult::Sent { .. }), "CAS uses the relay's epoch");
}

#[test]
fn conflict_is_queued_and_replayed_after_the_next_poll() {
    let h = Harness::new();
    let ((owner, owner_obs), (peer, peer_obs)) = founded_pair(&h);
    ok(peer.poll(), "peer joins");
    h.relay.bump_epoch("room-a");

    let queued = ok(owner.send(b"late".to_vec()), "send into a moved room");
    let SendResult::Queued { client_id } = queued else { panic!("expected Queued, got {queued:?}") };
    assert_eq!(owner_obs.events().last(), Some(&RoomEvent::Conflict { client_id: client_id.clone(), attempt: 1 }));
    assert!(h.relay.rows("room-a").iter().all(|r| r.kind != "application"), "nothing stored on 409");

    ok(owner.poll(), "poll refreshes the epoch and replays");
    let replayed = owner_obs.events().into_iter().find(|e| matches!(e, RoomEvent::Replayed { .. })).expect("replayed");
    let RoomEvent::Replayed { client_id: replay_id, epoch, .. } = replayed else { unreachable!() };
    assert_ne!(replay_id, client_id, "a replay reserves a fresh dedup key");
    assert_eq!(epoch, 1);
    ok(peer.poll(), "peer reads the replayed message");
    assert_eq!(peer_obs.texts().last().map(|t| t.2.as_str()), Some("late"));
}

#[test]
fn import_resumes_from_the_last_persisted_state() {
    let h = Harness::new();
    let ((owner, _), (peer, peer_obs)) = founded_pair(&h);
    ok(owner.send(b"one".to_vec()), "one");
    ok(peer.poll(), "peer reads one");
    let (state, sync) = peer_obs.last_persisted();
    assert_eq!((sync.cursor, sync.joined, sync.sends), (2, true, 0));
    drop(peer);

    let again_obs = Observer::new("owner-pc-again", h.trace.clone());
    let again = ok(
        MlsRoom::import("owner-pc".into(), "room-a".into(), state, sync, BASE.into(), h.relay.clone(), again_obs.clone()),
        "import",
    );
    ok(owner.send(b"two".to_vec()), "two");
    ok(again.poll(), "resumed poll");
    assert_eq!(again_obs.texts(), [(3, "owner-phone".to_string(), "two".to_string())], "only what came after the cursor");
    let sent = ok(again.send(b"back".to_vec()), "resumed send");
    assert!(matches!(sent, SendResult::Sent { .. }), "the restored ratchet still encrypts: {sent:?}");

    let wrong_room = again_obs.last_persisted();
    let err = MlsRoom::import("owner-pc".into(), "room-b".into(), wrong_room.0, wrong_room.1, BASE.into(), h.relay.clone(), again_obs.clone())
        .err()
        .expect("state bound to its room");
    assert!(matches!(err, RoomError::Host { .. }), "{err}");
}

#[test]
fn transport_failure_is_a_transient_relay_error() {
    let h = Harness::new();
    let ((owner, _), _) = founded_pair(&h);
    h.relay.down.store(true, Ordering::SeqCst);
    let err = owner.poll().err().expect("relay down");
    assert!(matches!(err, RoomError::Relay { transient: true, .. }), "{err}");
    let err = owner.send(b"x".to_vec()).err().expect("relay down on send");
    assert!(matches!(err, RoomError::Relay { transient: true, .. }), "{err}");
    h.relay.down.store(false, Ordering::SeqCst);
    ok(owner.poll(), "back");
}

/// #571 B: the read position is per actor — `owner-phone` and `owner-pc` are one person. `poll` carries the relay's
/// value on the page; `mark_read` posts the strict body, stores the answered max and never posts below what it knows.
#[test]
fn read_position_is_shared_across_an_actor_and_posted_on_mark_read() {
    let h = Harness::new();
    let ((owner, _), (peer, _)) = founded_pair(&h);
    ok(peer.poll(), "peer joins");
    ok(owner.send(b"one".to_vec()), "one"); // seq 2
    ok(owner.send(b"two".to_vec()), "two"); // seq 3
    ok(peer.poll(), "peer reads both");
    assert_eq!(ok(peer.read_seq(), "nothing read"), 0);

    // Another device of the same person (the web) read up to 2: the next page carries it.
    h.relay.rooms.lock().unwrap().get_mut("room-a").expect("room").reads.insert("owner".into(), 2);
    ok(peer.poll(), "peer polls");
    assert_eq!(ok(peer.read_seq(), "from the page"), 2, "GET /events read_seq is merged");

    assert_eq!(ok(peer.mark_read(3), "pc read it all"), 3);
    assert_eq!(h.relay.read_seq("room-a", "owner"), 3, "stored per actor");
    assert!(h.trace().iter().any(|l| l == "READ owner-pc seq=3"), "{:?}", h.trace());

    // The phone has not polled since: it posts a lower value and learns the actor max from the answer.
    assert_eq!(ok(owner.read_seq(), "phone before"), 0);
    assert_eq!(ok(owner.mark_read(1), "phone marks 1"), 3, "the relay answers max(current, posted)");
    assert_eq!(ok(owner.read_seq(), "phone after"), 3);
    assert_eq!(h.relay.read_seq("room-a", "owner"), 3, "monotonic on the relay");

    // Nothing at or below the known position is posted.
    let posted = |h: &Harness| h.trace().iter().filter(|l| l.starts_with("READ ")).count();
    let before = posted(&h);
    assert_eq!(ok(peer.mark_read(2), "older"), 3);
    assert_eq!(ok(peer.mark_read(3), "same"), 3);
    assert_eq!(posted(&h), before, "no POST below or at the known read_seq: {:?}", h.trace());

    // Local guard and relay refusals: the host sees an error it may log and ignore; nothing local moves.
    assert!(matches!(peer.mark_read(-1).err().expect("negative"), RoomError::Host { .. }));
    let err = peer.mark_read(99).err().expect("past last_seq");
    assert!(matches!(&err, RoomError::Relay { transient: false, .. }) && err.to_string().contains("bad_seq"), "{err}");
    let (guest, _) = h.room_in("guest-pc", "room-a");
    let err = guest.mark_read(1).err().expect("not a member");
    assert!(matches!(&err, RoomError::Relay { transient: false, .. }) && err.to_string().contains("not_a_member"), "{err}");
    assert_eq!(ok(peer.read_seq(), "unchanged"), 3);
    assert_eq!(ok(peer.sync_state(), "sync").acked, 3, "read position never touches the MLS cursor/ack");
}

/// A relay from before #571 B answers a bare 404 on `/read` and omits `read_seq`; a room the relay does not know yet is
/// 404 `no_such_room`. Both are ignored (the position stays local), a closed room is the usual `Relay` error.
#[test]
fn mark_read_is_ignored_on_a_relay_without_the_route_or_the_room() {
    let h = Harness::new();
    let ((owner, _), (peer, _)) = founded_pair(&h);
    ok(peer.poll(), "peer joins");
    ok(owner.send(b"one".to_vec()), "one");
    h.relay.no_read_route.store(true, Ordering::SeqCst);
    ok(peer.poll(), "old relay page parses");
    assert_eq!(ok(peer.read_seq(), "absent field"), 0);
    assert_eq!(ok(peer.mark_read(2), "old relay"), 0, "bare 404 is a no-op, not an error");
    assert_eq!(h.relay.read_seq("room-a", "owner"), 0);
    h.relay.no_read_route.store(false, Ordering::SeqCst);

    let (local_only, _) = h.room_in("owner-watch", "room-z");
    assert_eq!(ok(local_only.mark_read(1), "room not on the relay"), 0, "404 no_such_room is a no-op");
    assert!(h.trace().iter().any(|l| l == "READ owner-watch seq=1"), "it was posted: {:?}", h.trace());

    assert!(ok(owner.close_room(), "close"));
    let err = peer.mark_read(2).err().expect("closed room");
    assert!(matches!(&err, RoomError::Relay { transient: false, .. }) && err.to_string().contains("room_closed"), "{err}");
    h.relay.down.store(true, Ordering::SeqCst);
    let err = peer.mark_read(2).err().expect("relay down");
    assert!(matches!(err, RoomError::Relay { transient: true, .. }), "{err}");
}

#[test]
fn pruned_history_halts_the_room_before_anything_moves() {
    let h = Harness::new();
    let ((owner, _), (peer, peer_obs)) = founded_pair(&h);
    ok(peer.poll(), "peer joins at seq 1");
    for text in ["a", "b", "c"] {
        ok(owner.send(text.as_bytes().to_vec()), text);
    }
    h.relay.prune_before("room-a", 4); // seqs 2..3 are gone for a reader at cursor 1
    ok(peer.poll(), "a gap is reported, not an error");
    let halts = peer_obs.halts.lock().unwrap().clone();
    assert_eq!(halts.len(), 1);
    assert_eq!(halts[0].0, "history_gap");
    assert!(halts[0].1.contains("missing 2..3"), "{}", halts[0].1);
    assert!(halts[0].2.halted);
    assert_eq!(ok(peer.sync_state(), "sync").cursor, 1, "nothing of the page moved");
    assert!(peer_obs.texts().is_empty());
    ok(peer.poll(), "halted room does nothing");
    assert_eq!(h.trace().iter().filter(|l| l.starts_with("GET owner-pc")).count(), 3, "no fetch while halted: {:?}", h.trace());
}

/// #574 형제 기기 초대: `invite(target)` 이 대상의 로비 키를 소비해 commit 을 올리고, 자기 echo 를 merge 한 뒤 Welcome 을 대상에게만
/// 올린다(봇 `invite` 와 같은 순서). 대상은 `welcomes()`(`from` = 초대한 기기)로 발견해 `adopt` → join; 다른 멤버는 commit 을 적용한다.
#[test]
fn invite_consumes_the_lobby_package_and_posts_the_welcome_after_the_echo() {
    let h = Harness::new();
    let ((owner, owner_obs), (peer, peer_obs)) = founded_pair(&h);
    ok(peer.poll(), "peer joins");
    let (tablet, _) = h.lobby("owner-tablet");

    // 아직 로비 키가 없다(새 기기는 활성이 된 뒤 첫 틱에야 올린다) — 다음 틱에 다시.
    assert_eq!(ok(owner.invite("owner-tablet".into()), "invite without a key package"), MlsInvite::NoKeyPackage);
    assert!(h.trace().iter().any(|l| l == "CONSUME room owner-tablet by owner-phone for room-a"), "room pool first: {:?}", h.trace());
    ok(tablet.replenish(1), "tablet publishes a lobby key");

    let invited = ok(owner.invite("owner-tablet".into()), "invite");
    let MlsInvite::Invited { commit_seq, welcome_seq, epoch } = invited else { panic!("{invited:?}") };
    assert_eq!((commit_seq, welcome_seq, epoch), (2, 3, 1));
    assert!(h.trace().iter().any(|l| l == "CONSUME lobby owner-tablet by owner-phone for room-a"), "{:?}", h.trace());
    assert!(owner_obs.events().iter().any(|e| matches!(e, RoomEvent::OwnCommitMerged { seq: 2, epoch: 1 })), "{:?}", owner_obs.events());
    // persist-before-bytes-leave: the pending-commit state hit the store before the commit POST.
    let trace = h.trace();
    let persist = trace.iter().position(|l| l == "persist owner-phone cursor=0 sends=2").expect("persist before the commit post");
    let post = trace.iter().position(|l| l.starts_with("POST commit owner-phone-")).expect("commit post");
    assert!(persist < post, "{trace:?}");
    let rows = h.relay.rows("room-a");
    assert_eq!((rows[2].kind.as_str(), rows[2].targets.as_slice()), ("welcome", &["owner-tablet".to_string()][..]));
    // #900: the commit replicates the **post-commit** roster (the invitee included), sorted, actor = first '-' segment —
    // the relay with a device policy store refuses a commit without it (400 commit_members_required).
    assert_eq!(rows[1].kind, "commit");
    let mut want: Vec<(String, String)> = ["owner-pc", "owner-phone", "owner-tablet"].iter().map(|d| (d.to_string(), "owner".to_string())).collect();
    want.sort();
    assert_eq!(rows[1].members, want, "post-commit member list");

    // 대상: welcomes 에 `from` = 초대한 기기 → adopt → join.
    let pending = ok(tablet.welcomes(), "welcomes");
    assert_eq!(pending.len(), 1);
    assert_eq!((pending[0].room.as_str(), pending[0].seq, pending[0].from.as_str()), ("room-a", 3, "owner-phone"));
    let tablet_obs = Observer::new("owner-tablet", h.trace.clone());
    let tablet_room = ok(
        MlsRoom::adopt("owner-tablet".into(), "room-a".into(), ok(tablet.seed_state(), "seed"), 2, BASE.into(), h.relay.clone(), tablet_obs.clone()),
        "adopt",
    );
    ok(tablet_room.poll(), "tablet joins");
    assert!(tablet_obs.events().iter().any(|e| matches!(e, RoomEvent::Joined { .. })), "{:?}", tablet_obs.events());
    // 다른 멤버는 commit 을 적용하고, 셋이 같은 방에서 읽는다.
    ok(peer.poll(), "peer applies the add");
    assert!(peer_obs.events().iter().any(|e| matches!(e, RoomEvent::CommitApplied { adds, .. } if adds == &["owner-tablet".to_string()])), "{:?}", peer_obs.events());
    ok(tablet_room.send(b"hi all".to_vec()), "tablet sends");
    ok(owner.poll(), "owner reads");
    ok(peer.poll(), "peer reads");
    assert_eq!(owner_obs.texts().last().map(|t| t.2.as_str()), Some("hi all"));
    assert_eq!(peer_obs.texts().last().map(|t| t.2.as_str()), Some("hi all"));

    // 방이 먼저 움직였으면(409 cas_mismatch) 대기 commit 을 버리고 `Raced` — 다음 poll 뒤 다시 하면 된다.
    let (watch, _) = h.lobby("owner-watch");
    ok(watch.replenish(1), "watch publishes");
    h.relay.bump_epoch("room-a");
    assert_eq!(ok(owner.invite("owner-watch".into()), "invite into a moved room"), MlsInvite::Raced);
    ok(owner.poll(), "catch up");
    ok(watch.replenish(1), "watch publishes again (the raced consume used one)");
    assert!(matches!(ok(owner.invite("owner-watch".into()), "invite again"), MlsInvite::Invited { .. }));

    // 참여 전인 방에서는 초대할 수 없다.
    let (stranger, _) = h.room_in("stranger-pc", "room-a");
    let err = stranger.invite("owner-tablet".into()).expect_err("not joined");
    assert!(matches!(err, RoomError::Host { .. }), "{err}");
    let err = owner.invite("bad target".into()).expect_err("identifier rule");
    assert!(matches!(err, RoomError::Host { .. }), "{err}");
}

/// #574 후속 — `invite` 의 대기 Welcome 은 `RoomSyncState::pending_invite` 로 영속된다(commit 이 나가기 전에). 세 국면:
/// (1) echo 는 merge 됐는데 Welcome POST 가 끊겼다 → 재시작한 `poll` 이 올린다(`from` = 초대한 기기, 대상은 adopt·join).
/// (2) commit 게시 직후(응답을 영속하기 전, `commit_seq` 0) 죽었다 → 재시작한 `poll` 이 echo 를 merge 하고 올린다.
/// (3) 영속은 됐는데 commit 이 릴레이에 닿지 않았다 → 외부 commit 이 대기 commit 을 지우면 그 Welcome 은 버린다(`WelcomeDropped`).
#[test]
fn pending_welcome_survives_a_restart_and_is_posted_after_the_echo() {
    let h = Harness::new();
    let ((owner, owner_obs), (peer, peer_obs)) = founded_pair(&h);
    ok(peer.poll(), "peer joins");
    assert_eq!(ok(owner.sync_state(), "sync").pending_invite, None, "nothing pending before an invite");

    // (1) Welcome POST 가 끊긴다: commit 은 올라갔고(seq 2) echo 는 merge 됐다 — Welcome 만 디스크에 남는다.
    let (tablet, _) = h.lobby("owner-tablet");
    ok(tablet.replenish(1), "tablet publishes a lobby key");
    h.relay.fail_next_welcome.store(true, Ordering::SeqCst);
    let err = owner.invite("owner-tablet".into()).expect_err("the welcome post was cut");
    assert!(matches!(err, RoomError::Relay { transient: true, .. }), "{err}");
    assert!(owner_obs.events().iter().any(|e| *e == RoomEvent::OwnCommitMerged { seq: 2, epoch: 1 }), "{:?}", owner_obs.events());
    assert!(h.relay.rows("room-a").iter().all(|r| r.kind != "welcome" || r.seq == 1), "no welcome for the tablet reached the relay");
    let (state, sync) = owner_obs.last_persisted();
    let pending = sync.pending_invite.clone().expect("the pending welcome is on disk");
    assert_eq!((pending.commit_seq, pending.targets.as_slice(), pending.welcome.is_empty()), (2, &["owner-tablet".to_string()][..], false));
    assert_eq!((sync.cursor, sync.epoch), (2, 1), "persisted after the merged echo");
    // persist-before-bytes-leave: the welcome was on disk before the commit POST.
    let trace = h.trace();
    let persisted_with_welcome = trace.iter().position(|l| l == "persist owner-phone cursor=0 sends=2").expect("persist before the commit post");
    let commit_post = trace.iter().position(|l| l.starts_with("POST commit owner-phone-")).expect("commit post");
    assert!(persisted_with_welcome < commit_post, "{trace:?}");
    drop(owner);

    // 재시작: 대기 Welcome 이 있는 동안 새 초대는 `Pending`; 다음 `poll` 이 올리고 지운다.
    let again_obs = Observer::new("owner-phone-again", h.trace.clone());
    let again = ok(MlsRoom::import("owner-phone".into(), "room-a".into(), state, sync, BASE.into(), h.relay.clone(), again_obs.clone()), "import");
    assert_eq!(ok(again.sync_state(), "restored sync").pending_invite, Some(pending.clone()));
    assert_eq!(ok(again.invite("owner-tablet".into()), "invite while a welcome waits"), MlsInvite::Pending);
    ok(again.poll(), "the restored room posts the welcome");
    let rows = h.relay.rows("room-a");
    let welcome = rows.iter().find(|r| r.kind == "welcome" && r.targets == ["owner-tablet".to_string()]).expect("welcome row");
    assert_eq!((welcome.device.as_str(), welcome.seq), ("owner-phone", 3));
    assert_eq!(ok(again.sync_state(), "sync").pending_invite, None, "cleared once posted");
    assert_eq!(again_obs.last_persisted().1.pending_invite, None, "and cleared on disk");
    let listed = ok(tablet.welcomes(), "welcomes");
    assert_eq!((listed.len(), listed[0].room.as_str(), listed[0].seq, listed[0].from.as_str()), (1, "room-a", 3, "owner-phone"));
    let tablet_obs = Observer::new("owner-tablet", h.trace.clone());
    let tablet_room = ok(
        MlsRoom::adopt("owner-tablet".into(), "room-a".into(), ok(tablet.seed_state(), "seed"), 2, BASE.into(), h.relay.clone(), tablet_obs.clone()),
        "adopt",
    );
    ok(tablet_room.poll(), "tablet joins");
    assert!(tablet_obs.events().iter().any(|e| matches!(e, RoomEvent::Joined { .. })), "{:?}", tablet_obs.events());
    ok(peer.poll(), "peer applies the add");
    assert!(peer_obs.events().iter().any(|e| matches!(e, RoomEvent::CommitApplied { adds, .. } if adds == &["owner-tablet".to_string()])), "{:?}", peer_obs.events());
    ok(tablet_room.send(b"from the tablet".to_vec()), "tablet sends");
    ok(again.poll(), "the restored room reads at the right epoch");
    assert_eq!(again_obs.texts().last().map(|t| t.2.as_str()), Some("from the tablet"));

    // (2) commit 게시 직후 죽는다(응답을 영속하기 전): 디스크의 `commit_seq` 는 0 — echo 를 `has_pending` 으로 알아보고 seq 를 채워 올린다.
    let (watch, _) = h.lobby("owner-watch");
    ok(watch.replenish(1), "watch publishes");
    h.relay.fail_next_get.store(true, Ordering::SeqCst);
    let err = again.invite("owner-watch".into()).expect_err("the poll after the commit post was cut");
    assert!(matches!(err, RoomError::Relay { transient: true, .. }), "{err}");
    let (state, sync) = again_obs.last_persisted();
    let pending = sync.pending_invite.clone().expect("persisted before the commit post");
    assert_eq!((pending.commit_seq, pending.targets.as_slice()), (0, &["owner-watch".to_string()][..]));
    let commit_seq = h.relay.rows("room-a").iter().filter(|r| r.kind == "commit").map(|r| r.seq).max().expect("the commit did land");
    drop(again);
    let third_obs = Observer::new("owner-phone-third", h.trace.clone());
    let third = ok(MlsRoom::import("owner-phone".into(), "room-a".into(), state, sync, BASE.into(), h.relay.clone(), third_obs.clone()), "import");
    ok(third.poll(), "merge the echo, then post the welcome");
    assert!(third_obs.events().iter().any(|e| *e == RoomEvent::OwnCommitMerged { seq: commit_seq, epoch: 2 }), "{:?}", third_obs.events());
    assert!(h.relay.rows("room-a").iter().any(|r| r.kind == "welcome" && r.targets == ["owner-watch".to_string()] && r.seq > commit_seq), "welcome after the commit");
    assert_eq!(ok(third.sync_state(), "sync").pending_invite, None);
    assert_eq!(ok(watch.welcomes(), "welcomes")[0].from.as_str(), "owner-phone");

    // (3) 유령: 대기 Welcome 은 영속됐는데 commit 이 릴레이에 닿지 않았다. 살아 있는 객체는 바로 버리지만(오류 경로), 그 persist 와 POST
    // 사이에서 죽은 프로세스는 그 스냅샷으로 재시작한다 — echo 는 영영 없고, 외부 commit 이 대기 commit 을 지우면 Welcome 도 버린다.
    let (band, _) = h.lobby("owner-band");
    ok(band.replenish(1), "band publishes");
    h.relay.drop_next_commit.store(true, Ordering::SeqCst);
    let err = third.invite("owner-band".into()).expect_err("the commit post was cut");
    assert!(matches!(err, RoomError::Relay { transient: true, .. }), "{err}");
    assert_eq!(third_obs.last_persisted().1.pending_invite, None, "the live object dropped it with the pending commit");
    let ghost_snapshot: (Vec<u8>, _) = third_obs
        .persisted
        .lock()
        .unwrap()
        .iter()
        .rev()
        .find(|(_, s)| s.pending_invite.as_ref().is_some_and(|p| p.targets == ["owner-band".to_string()]))
        .cloned()
        .expect("the snapshot taken before the cut commit post");
    assert_eq!(ghost_snapshot.1.pending_invite.as_ref().map(|p| p.commit_seq), Some(0));
    drop(third);
    let ghost_obs = Observer::new("owner-phone-ghost", h.trace.clone());
    let ghost = ok(MlsRoom::import("owner-phone".into(), "room-a".into(), ghost_snapshot.0, ghost_snapshot.1, BASE.into(), h.relay.clone(), ghost_obs.clone()), "import");
    ok(ghost.poll(), "no echo will ever come");
    assert!(ok(ghost.sync_state(), "sync").pending_invite.is_some(), "still waiting");
    assert_eq!(ok(ghost.invite("owner-band".into()), "blocked by the pending commit"), MlsInvite::Pending);
    // 다른 멤버가 방을 움직인다(수동 초대 경로): 유령의 대기 commit 은 같은 epoch 라 OpenMLS 가 지운다.
    ok(peer.poll(), "peer catches up");
    let (desk, _) = h.room("owner-desk");
    let kp = ok(desk.dispatch("key_package".into(), Vec::new()), "desk key package");
    let framed = ok(peer.dispatch("invite_with_commit".into(), kp), "peer invites the desk");
    let len = u32::from_le_bytes(framed[..4].try_into().unwrap()) as usize;
    ok(peer.post_commit(framed[4..4 + len].to_vec()), "peer posts its commit");
    ok(ghost.poll(), "the foreign commit clears the pending one — the welcome goes with it");
    assert!(ghost_obs.events().iter().any(|e| matches!(e, RoomEvent::CommitApplied { committer, .. } if committer == "owner-pc")), "{:?}", ghost_obs.events());
    assert!(ghost_obs.events().iter().any(|e| *e == RoomEvent::WelcomeDropped { commit_seq: 0, targets: vec!["owner-band".into()] }), "{:?}", ghost_obs.events());
    assert_eq!(ok(ghost.sync_state(), "sync").pending_invite, None);
    assert_eq!(ghost_obs.last_persisted().1.pending_invite, None, "dropped on disk too");
    assert!(h.relay.rows("room-a").iter().all(|r| r.kind != "welcome" || !r.targets.contains(&"owner-band".to_string())), "no welcome for a commit that never landed");
    // 그 뒤의 초대는 정상(대기 commit 없음).
    ok(band.replenish(1), "band publishes again (the ghost consumed one)");
    assert!(matches!(ok(ghost.invite("owner-band".into()), "invite after the drop"), MlsInvite::Invited { .. }));
}

/// #875 멈춘 참여 복구의 첫 절반: `remove(target)` 이 명단에서 대상의 키를 찾아 `remove_pending` commit 을 올리고(커밋 뒤 멤버
/// 목록에서 대상이 빠짐, #900) 자기 echo 를 merge 한다(봇 steward `remove` 와 같은 순서). 다른 멤버는 그 commit 을 적용한다.
#[test]
fn remove_posts_a_commit_without_the_target_and_merges_its_echo() {
    let h = Harness::new();
    let ((owner, owner_obs), (peer, peer_obs)) = founded_pair(&h);
    ok(peer.poll(), "peer joins");

    // 자기 자신·명단에 없는 기기·식별자 위반.
    assert!(matches!(owner.remove("owner-phone".into()).expect_err("self"), RoomError::Host { .. }));
    assert_eq!(ok(owner.remove("owner-ghost".into()), "not a member"), family_mls_ios_ffi::MlsRemove::NotMember);
    assert!(matches!(owner.remove("bad target".into()).expect_err("identifier"), RoomError::Host { .. }));

    // 방이 먼저 움직였으면(409) 대기 commit 을 버리고 Raced — 다음 poll 뒤 다시.
    h.relay.bump_epoch("room-a");
    assert_eq!(ok(owner.remove("owner-pc".into()), "remove into a moved room"), family_mls_ios_ffi::MlsRemove::Raced);
    ok(owner.poll(), "catch up");

    let removed = ok(owner.remove("owner-pc".into()), "remove");
    let family_mls_ios_ffi::MlsRemove::Removed { commit_seq, epoch } = removed else { panic!("{removed:?}") };
    let rows = h.relay.rows("room-a");
    let row = rows.iter().find(|r| r.seq == commit_seq).expect("commit row");
    assert_eq!(row.kind, "commit");
    assert_eq!(row.members, vec![("owner-phone".to_string(), "owner".to_string())], "post-commit roster without the target");
    assert!(owner_obs.events().iter().any(|e| matches!(e, RoomEvent::OwnCommitMerged { seq, epoch: ep } if *seq == commit_seq && *ep == epoch)), "{:?}", owner_obs.events());
    // persist-before-bytes-leave: the pending-commit state hit the store before the commit POST.
    let trace = h.trace();
    let post = trace.iter().rposition(|l| l.starts_with("POST commit owner-phone-")).expect("commit post");
    assert!(trace[..post].iter().any(|l| l.starts_with("persist owner-phone")), "{trace:?}");

    // 다른 멤버는 그 commit 을 적용한다(자기가 빠진 commit).
    ok(peer.poll(), "peer reads its removal");
    assert!(
        peer_obs.events().iter().any(|e| matches!(e, RoomEvent::CommitApplied { removes, .. } if removes == &["owner-pc".to_string()])),
        "{:?}",
        peer_obs.events()
    );
    // 이미 빠진 기기를 다시 내보내면 NotMember.
    assert_eq!(ok(owner.remove("owner-pc".into()), "again"), family_mls_ios_ffi::MlsRemove::NotMember);
}
