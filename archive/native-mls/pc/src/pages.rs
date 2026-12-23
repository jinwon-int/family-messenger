//! 릴레이가 준 쪽을 지나가며, 코어가 알려 주지 않는 두 가지를 적는다: 글마다 어느 세대의 열쇠로 잠겼는지와, 릴레이가 어디까지 훑었는지.

use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};

use family_mls_ios_ffi::{HttpHeader, HttpResponse, HttpTransport, RoomError};
use native_mls_host::api::EventsResponse;

use crate::rooms::lock;

/// 방 하나에서 마지막으로 받은 쪽.
#[derive(Default)]
struct Page {
    /// 번호 → 잠긴 세대.
    epochs: BTreeMap<i64, u64>,
    scanned: i64,
}

pub struct Pages {
    inner: Arc<dyn HttpTransport>,
    last: Mutex<BTreeMap<String, Page>>,
}

impl Pages {
    pub fn over(inner: Arc<dyn HttpTransport>) -> Arc<Pages> {
        Arc::new(Pages { inner, last: Mutex::default() })
    }

    /// 마지막 쪽의 `seq` 번이 잠긴 세대.
    pub fn epoch(&self, room: &str, seq: i64) -> Option<u64> {
        lock(&self.last).get(room)?.epochs.get(&seq).copied()
    }

    /// 마지막 쪽을 만들며 릴레이가 훑은 끝. 남에게 온 초대처럼 보여 주지 않은 것도 센다.
    pub fn scanned(&self, room: &str) -> i64 {
        lock(&self.last).get(room).map_or(0, |page| page.scanned)
    }
}

impl HttpTransport for Pages {
    fn send(&self, method: String, url: String, headers: Vec<HttpHeader>, body: Option<Vec<u8>>) -> Result<HttpResponse, RoomError> {
        let room = room_of(&url).filter(|_| method == "GET").map(String::from);
        let response = self.inner.send(method, url, headers, body)?;
        if let Some(room) = room.filter(|_| response.status == 200) {
            // 읽지 못한 쪽은 코어도 읽지 못한다.
            if let Ok(page) = serde_json::from_slice::<EventsResponse>(&response.body) {
                let epochs = page.events.iter().filter_map(|row| Some((row.seq, sealed_in(&row.bytes)?))).collect();
                lock(&self.last).insert(room, Page { epochs, scanned: page.next_after });
            }
        }
        Ok(response)
    }
}

/// `…/v2/rooms/<방>/events?…`
fn room_of(url: &str) -> Option<&str> {
    let (_, rest) = url.split_once("/v2/rooms/")?;
    rest.split_once("/events?").map(|(room, _)| room)
}

/// MLS 글이 잠긴 세대(RFC 9420 §6): 판 `u16` · 갈래 `u16` · 방 이름(앞에 길이) · 세대 `u64`. 앞머리는 본문과 함께 인증된다 —
/// 열린 글이면 이 값을 속일 수 없다.
fn sealed_in(message: &[u8]) -> Option<u64> {
    let rest = message.strip_prefix(&[0, 1, 0])?;
    let (_, rest) = rest.split_first().filter(|(form, _)| matches!(form, 1 | 2))?; // 공개 글 · 비공개 글
    // 길이 칸은 앞 두 비트가 제 크기를 알린다: 1 · 2 · 4 바이트.
    let size = match rest.first()? >> 6 {
        0 => 1,
        1 => 2,
        2 => 4,
        _ => return None,
    };
    let (length, rest) = rest.split_at_checked(size)?;
    let length = length.iter().enumerate().fold(0, |n, (i, b)| n << 8 | usize::from(if i == 0 { b & 0x3f } else { *b }));
    let epoch = rest.get(length..)?.first_chunk::<8>()?;
    Some(u64::from_be_bytes(*epoch))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_epoch_is_read_behind_any_group_name() {
        let message = |form: u8, length: &[u8], name: usize| [&[0, 1, 0, form], length, &vec![7; name], &[0, 0, 0, 0, 0, 0, 1, 2], b"rest"].concat();
        for (form, length, name) in [(1, &[16][..], 16), (2, &[0][..], 0), (2, &[0x40, 200][..], 200), (2, &[0x80, 0, 1, 4][..], 260)] {
            assert_eq!(sealed_in(&message(form, length, name)), Some(258), "{form} {length:?}");
        }
        for (form, length, name) in [(3, &[16][..], 16), (2, &[0xc0][..], 0), (2, &[60][..], 16)] {
            assert_eq!(sealed_in(&message(form, length, name)), None, "{form} {length:?}");
        }
        let whole = message(2, &[2], 2);
        assert!((0..15).all(|cut| sealed_in(&whole[..cut]).is_none()), "a message cut short");
    }

    #[test]
    fn only_a_room_page_is_noted() {
        assert_eq!(room_of("https://chat.example.org/v2/rooms/pc-talk/events?device=a&after=3"), Some("pc-talk"));
        for other in ["https://chat.example.org/v2/rooms/pc-talk/events", "https://chat.example.org/v2/rooms/pc-talk/blobs/ab?device=a", "https://chat.example.org/v2/me"] {
            assert_eq!(room_of(other), None, "{other}");
        }
    }
}
