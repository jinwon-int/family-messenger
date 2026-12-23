//! 적어 두는 것의 자물쇠(DPAPI). 같은 PC 의 같은 윈도우 사용자만 풀 수 있다 — 파일을 다른 곳으로 옮기면 열리지 않는다.

use std::io;

use windows::core::PCWSTR;
use windows::Win32::Foundation::{LocalFree, HLOCAL};
use windows::Win32::Security::Cryptography::{CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB};

pub fn lock(bytes: &[u8]) -> io::Result<Vec<u8>> {
    turn(bytes, |from, to| unsafe { CryptProtectData(from, PCWSTR::null(), None, None, None, CRYPTPROTECT_UI_FORBIDDEN, to) })
}

pub fn unlock(bytes: &[u8]) -> io::Result<Vec<u8>> {
    turn(bytes, |from, to| unsafe { CryptUnprotectData(from, None, None, None, None, CRYPTPROTECT_UI_FORBIDDEN, to) })
}

fn turn(bytes: &[u8], key: impl FnOnce(&CRYPT_INTEGER_BLOB, &mut CRYPT_INTEGER_BLOB) -> windows::core::Result<()>) -> io::Result<Vec<u8>> {
    let from = CRYPT_INTEGER_BLOB { cbData: bytes.len() as u32, pbData: bytes.as_ptr().cast_mut() };
    let mut to = CRYPT_INTEGER_BLOB::default();
    key(&from, &mut to)?;
    // 윈도우가 잡아 준 자리다 — 옮겨 담고, 지운 뒤 돌려준다.
    let made = unsafe { std::slice::from_raw_parts_mut(to.pbData, to.cbData as usize) };
    let out = made.to_vec();
    made.fill(0);
    unsafe { LocalFree(Some(HLOCAL(to.pbData.cast()))) };
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_what_was_locked_here_opens() {
        let secret = "열쇠와 출입증".as_bytes();
        let locked = lock(secret).unwrap();
        assert!(!locked.windows(6).any(|part| part == &secret[..6]), "the text itself is not on disk");
        assert_eq!(unlock(&locked).unwrap(), secret);
        assert_eq!(unlock(&lock(b"").unwrap()).unwrap(), b"");
        let mut touched = locked.clone();
        *touched.last_mut().unwrap() ^= 1;
        assert!(unlock(&touched).is_err());
        assert!(unlock(b"plain").is_err());
    }
}
