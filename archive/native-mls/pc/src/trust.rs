//! 누구의 말을 듣는가. 서버는 기기 이름과 사람의 짝만 알려 준다 — 누가 오너라는 이름의 기기를 끼워 넣어도 속지 않도록 열쇠로 가려낸다.

use std::collections::{BTreeMap, BTreeSet};

use native_mls_host::api::{actor_of, ref_hex};
use native_mls_host::policy::Member;
use serde::{Deserialize, Serialize};

use crate::rooms::{Change, Item};

/// 허락을 받아들일 오너 기기들. 대화방에 처음 들어갈 때 있던 기기의 열쇠를 적어 두고, 그 뒤에는 적힌 기기가 데려온 것만 더한다.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Owners {
    met: bool,
    /// 기기 이름 → 열쇠 지문.
    keys: BTreeMap<String, String>,
}

impl Owners {
    pub fn devices(&self) -> impl Iterator<Item = &str> {
        self.keys.keys().map(String::as_str)
    }

    /// 한 번에 받은 것(`items`)과 그것을 다 반영한 명단(`roster`)을 따라가고, 이번 글 가운데 믿을 보낸 이들을 돌려준다.
    ///
    /// 명단은 묶음이 끝난 뒤의 것뿐이다. 그래서 이번 묶음에서 넣거나 뺀 기기의 글은 믿지 않는다 — 오너 기기를 빼고 같은 이름의 가짜를
    /// 넣어 한마디 한 뒤 되돌려 놓아도 소용없다. 뺐다 넣은 기기는 열쇠가 그대로여도, 믿는 기기가 다시 데려온 것이 아니면 잊는다.
    pub fn follow(&mut self, owner: &str, items: &[Item], roster: &[Member]) -> BTreeSet<String> {
        let changes: Vec<&Change> = items.iter().filter_map(|i| if let Item::Changed(c) = i { Some(c) } else { None }).collect();
        let moved = |id: &str| changes.iter().flat_map(|c| c.adds.iter().chain(&c.removes)).filter(|m| *m == id).count();
        let key_now = |id: &str| {
            let mut same = roster.iter().filter(|m| m.id == id);
            same.next().filter(|_| same.next().is_none()).map(|m| ref_hex(&m.key))
        };

        let mut met_now = BTreeMap::new();
        if !self.met && items.contains(&Item::Joined) {
            for member in roster.iter().filter(|m| actor_of(&m.id) == owner && moved(&m.id) == 0) {
                met_now.extend(key_now(&member.id).map(|key| (member.id.clone(), key)));
            }
            // 오너 기기가 하나도 없었으면 아직 만난 것이 아니다. 오너 기기를 넣고 이 PC 를 다시 초대하면 된다.
            self.met = !met_now.is_empty();
        } else {
            // 데려온 기기가 이번 묶음에서 바뀌었으면 그때 그 이름이 누구였는지 알 수 없다. 데려오고 나간 것(폰을 바꿨다)만 괜찮다.
            let vouches = |id: &String| {
                self.keys.get(id).is_some_and(|key| match moved(id) {
                    0 => key_now(id).as_ref() == Some(key),
                    1 => roster.iter().all(|m| m.id != *id),
                    _ => false,
                })
            };
            for id in changes.iter().flat_map(|c| &c.adds).filter(|id| actor_of(id) == owner) {
                // 마지막으로 바꾼 것이 데려온 것이면, 명단의 열쇠가 그때의 열쇠다.
                let last = changes.iter().rfind(|c| c.adds.contains(id) || c.removes.contains(id));
                if last.is_some_and(|c| c.adds.contains(id) && vouches(&c.by)) {
                    met_now.extend(key_now(id).map(|key| (id.clone(), key)));
                }
            }
        }
        // 방에서 나갔거나 바뀐 기기는 잊는다.
        self.keys.retain(|id, key| moved(id) == 0 && key_now(id).as_ref() == Some(key));
        self.keys.append(&mut met_now);
        self.keys.keys().filter(|id| moved(id) == 0).cloned().collect()
    }

    /// 다시 켰을 때: 적어 둔 것 가운데 지금도 방에 그대로 있는 기기만 남긴다.
    pub fn recall(&mut self, roster: &[Member]) {
        self.follow("", &[], roster);
    }

    /// PC 앞의 사람이 시켜, 지금 방에 있는 오너 기기들로 새로 정한다(오너가 기기를 모두 바꿨을 때).
    pub fn renew(&mut self, owner: &str, roster: &[Member]) {
        *self = Owners::default();
        self.follow(owner, &[Item::Joined], roster);
    }
}

/// 조작 통로가 둘만의 방인가 — 이 기기와, 짝지은 열쇠를 가진 상대.
pub fn only_us(roster: &[Member], me: &str, peer: &str, fingerprint: &str) -> bool {
    roster.len() == 2 && roster.iter().any(|m| m.id == me) && roster.iter().any(|m| m.id == peer && ref_hex(&m.key) == fingerprint)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn member(id: &str, key: u8) -> Member {
        Member { id: id.into(), key: vec![key; 32] }
    }

    fn change(by: &str, adds: &[&str], removes: &[&str]) -> Item {
        let list = |ids: &[&str]| ids.iter().map(|s| s.to_string()).collect();
        Item::Changed(Change { by: by.into(), adds: list(adds), removes: list(removes) })
    }

    fn names(set: &BTreeSet<String>) -> Vec<&str> {
        set.iter().map(String::as_str).collect()
    }

    /// 폰과 웹, 봇, 이 PC 가 있는 방에 들어온 뒤.
    fn met() -> (Owners, Vec<Member>) {
        let roster = vec![member("owner-phone", 1), member("owner-web", 2), member("bot", 3), member("botpc-1", 4)];
        let mut owners = Owners::default();
        assert_eq!(names(&owners.follow("owner", &[Item::Joined], &roster)), ["owner-phone", "owner-web"]);
        (owners, roster)
    }

    #[test]
    fn only_devices_there_at_first_are_trusted() {
        let (mut owners, mut roster) = met();
        // 봇이 「오너의 새 기기」를 데려왔다.
        roster.push(member("owner-forged", 9));
        assert_eq!(names(&owners.follow("owner", &[change("bot", &["owner-forged"], &[])], &roster)), ["owner-phone", "owner-web"]);
        assert_eq!(names(&owners.follow("owner", &[], &roster)), ["owner-phone", "owner-web"], "nor later");

        // 들어오자마자 같은 묶음에서 끼워 넣어도 마찬가지다.
        let mut fresh = Owners::default();
        assert_eq!(names(&fresh.follow("owner", &[Item::Joined, change("bot", &["owner-forged"], &[])], &roster)), ["owner-phone", "owner-web"]);
        assert_eq!(fresh.devices().count(), 2);
    }

    #[test]
    fn a_room_without_the_owner_is_not_a_meeting() {
        let mut owners = Owners::default();
        assert!(owners.follow("owner", &[Item::Joined], &[member("bot", 3), member("botpc-1", 4)]).is_empty());
        // 오너 기기를 넣고 이 PC 를 다시 초대했다.
        let roster = [member("owner-phone", 1), member("bot", 3), member("botpc-1", 4)];
        assert!(owners.follow("owner", &[change("bot", &["owner-phone"], &[])], &roster).is_empty(), "being added later is not enough");
        assert_eq!(names(&owners.follow("owner", &[Item::Joined], &roster)), ["owner-phone"]);
        // 기기를 모두 바꾼 오너는 PC 앞에서 새로 정한다.
        let moved = [member("owner-new", 8), member("bot", 3), member("botpc-1", 4)];
        assert!(owners.follow("owner", &[Item::Joined], &moved).is_empty());
        owners.renew("owner", &moved);
        assert_eq!(owners.devices().collect::<Vec<_>>(), ["owner-new"]);
    }

    #[test]
    fn a_trusted_device_may_bring_another() {
        let (mut owners, mut roster) = met();
        roster.push(member("owner-tablet", 5));
        let now = owners.follow("owner", &[change("owner-phone", &["owner-tablet"], &[])], &roster);
        assert_eq!(names(&now), ["owner-phone", "owner-web"], "its own words count from the next batch on");
        assert_eq!(names(&owners.follow("owner", &[], &roster)), ["owner-phone", "owner-tablet", "owner-web"]);
        // 오너의 기기가 데려와도 다른 사람은 오너가 아니다.
        roster.push(member("guest-phone", 6));
        assert!(!owners.follow("owner", &[change("owner-phone", &["guest-phone"], &[])], &roster).contains("guest-phone"));
    }

    #[test]
    fn swapping_a_device_and_putting_it_back_gains_nothing() {
        let (mut owners, roster) = met();
        let swap = [
            change("bot", &[], &["owner-phone"]),
            change("bot", &["owner-phone"], &[]), // 가짜 열쇠로
            Item::Text { sender: "owner-phone".into(), text: "승인 7".into(), stale: false },
            change("bot", &[], &["owner-phone"]),
            change("bot", &["owner-phone"], &[]), // 진짜로 되돌림
        ];
        assert_eq!(names(&owners.follow("owner", &swap, &roster)), ["owner-web"]);
        assert_eq!(owners.devices().collect::<Vec<_>>(), ["owner-web"], "nor does it count again later");

        // 가짜가 남아 있으면 이름이 같아도 잊는다.
        let (mut owners, mut roster) = met();
        roster[0].key = vec![9; 32];
        owners.follow("owner", &swap[..2], &roster);
        assert_eq!(owners.devices().collect::<Vec<_>>(), ["owner-web"]);

        // 데려온 이도 바꿔치기한 것일 수 있다: 가짜 폰이 새 기기를 데려왔다.
        let (mut owners, mut roster) = met();
        roster.push(member("owner-forged", 9));
        let forged = [swap[0].clone(), swap[1].clone(), change("owner-phone", &["owner-forged"], &[]), swap[3].clone(), swap[4].clone()];
        owners.follow("owner", &forged, &roster);
        assert!(owners.devices().all(|d| d != "owner-forged"));

        // 서버까지 한통속이면 봇이 제 자리의 이름을 오너의 폰으로 바꾸고서도 데려올 수 있다. 그러면 같은 이름이 둘이거나, 하나를 뺀 자취가 남는다.
        let brought = change("owner-phone", &["owner-forged"], &[]);
        let twin = [roster.clone(), vec![member("owner-phone", 3)]].concat();
        for (items, roster) in [(vec![brought.clone()], &twin), (vec![brought, change("owner-forged", &[], &["owner-phone"])], &roster)] {
            let mut owners = met().0;
            owners.follow("owner", &items, roster);
            assert!(owners.devices().all(|d| d != "owner-forged"), "{items:?}");
        }
    }

    #[test]
    fn a_replaced_phone_passes_the_trust_on() {
        // PC 가 꺼진 사이: 옛 폰이 새 폰을 데려오고, 새 폰이 옛 폰을 뺐다.
        let (mut owners, mut roster) = met();
        roster[0] = member("owner-new", 7);
        owners.follow("owner", &[change("owner-phone", &["owner-new"], &[]), change("owner-new", &[], &["owner-phone"])], &roster);
        assert_eq!(owners.devices().collect::<Vec<_>>(), ["owner-new", "owner-web"]);
        // 멈춘 기기를 오너의 다른 기기가 뺐다가 다시 불렀다.
        let again = [change("owner-web", &[], &["owner-new"]), change("owner-web", &["owner-new"], &[])];
        roster[0].key = vec![8; 32];
        assert_eq!(names(&owners.follow("owner", &again, &roster)), ["owner-web"]);
        assert_eq!(names(&owners.follow("owner", &[], &roster)), ["owner-new", "owner-web"]);
    }

    #[test]
    fn a_device_that_left_is_forgotten_even_across_a_restart() {
        let (owners, roster) = met();
        let saved = serde_json::to_vec(&owners).unwrap();
        let mut again: Owners = serde_json::from_slice(&saved).unwrap();
        assert_eq!(again, owners);
        again.recall(&roster[1..]);
        assert_eq!(again.devices().collect::<Vec<_>>(), ["owner-web"]);
        // 뺐던 기기를 봇이 같은 열쇠로 다시 데려와도 믿지 않는다. 이 PC 가 다시 초대받아 들어온 때도 같다.
        assert_eq!(names(&again.follow("owner", &[change("bot", &["owner-phone"], &[])], &roster)), ["owner-web"]);
        assert_eq!(names(&again.follow("owner", &[Item::Joined], &roster)), ["owner-web"]);
    }

    #[test]
    fn the_control_channel_is_for_two() {
        let pair = [member("botpc-1", 4), member("hands-1", 7)];
        let key = ref_hex(&[7; 32]);
        assert!(only_us(&pair, "botpc-1", "hands-1", &key));
        assert!(!only_us(&pair, "botpc-1", "hands-1", &ref_hex(&[8; 32])), "the same name with another key");
        assert!(!only_us(&pair[..1], "botpc-1", "hands-1", &key));
        assert!(!only_us(&[pair[0].clone(), pair[1].clone(), member("bot", 3)], "botpc-1", "hands-1", &key));
    }
}
