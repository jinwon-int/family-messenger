//! 열쇠 · 읽은 위치 · 짝짓기 정보를 두는 곳. 이름 하나에 내용 하나이고 통째로 쓴다 — 도중에 꺼져도 옛것이나 새것 하나가 온전히 남는다.

use std::fs::{self, File, OpenOptions, TryLockError};
use std::io::{self, Write};
use std::path::PathBuf;
use std::time::{Duration, Instant};

use family_mls_ios_ffi::RoomError;
use serde::{de::DeserializeOwned, Serialize};

use crate::rooms::host;

pub trait Store: Send + Sync {
    fn load(&self, name: &str) -> io::Result<Option<Vec<u8>>>;
    /// 돌아왔을 때는 디스크에 있다.
    fn save(&self, name: &str, bytes: &[u8]) -> io::Result<()>;
}

pub fn save_json<T: Serialize>(store: &dyn Store, name: &str, value: &T) -> Result<(), RoomError> {
    store.save(name, &serde_json::to_vec(value).map_err(host)?).map_err(host)
}

pub fn load_json<T: DeserializeOwned>(store: &dyn Store, name: &str) -> Result<Option<T>, RoomError> {
    let Some(bytes) = store.load(name).map_err(host)? else { return Ok(None) };
    serde_json::from_slice(&bytes).map(Some).map_err(|_| host(format!("{name}: 저장된 내용을 읽을 수 없습니다")))
}

/// 파일에 넣기 전에 잠그거나, 읽은 뒤에 푸는 일.
pub type Cipher = fn(&[u8]) -> io::Result<Vec<u8>>;

/// 폴더 하나. 같은 열쇠를 두 프로그램이 함께 쓰면 암호가 어긋나므로, 여는 동안 다른 프로그램은 들어오지 못한다.
pub struct Folder {
    dir: PathBuf,
    lock: Cipher,
    unlock: Cipher,
    _only_one: File,
}

impl Folder {
    /// 다른 프로그램이 쓰고 있으면 `wait` 만큼 기다린다. 그래도 비지 않으면 [`io::ErrorKind::WouldBlock`].
    pub fn open(dir: PathBuf, lock: Cipher, unlock: Cipher, wait: Duration) -> io::Result<Folder> {
        fs::create_dir_all(&dir)?;
        #[cfg(unix)]
        fs::set_permissions(&dir, std::os::unix::fs::PermissionsExt::from_mode(0o700))?;
        let only_one = private().open(dir.join("lock"))?;
        let start = Instant::now();
        while let Err(err) = only_one.try_lock() {
            match err {
                TryLockError::WouldBlock if start.elapsed() < wait => std::thread::sleep(Duration::from_millis(100)),
                TryLockError::WouldBlock => return Err(io::ErrorKind::WouldBlock.into()),
                TryLockError::Error(err) => return Err(err),
            }
        }
        Ok(Folder { dir, lock, unlock, _only_one: only_one })
    }

    /// 잠그지 않고 그대로 둔다. 파일은 그 사용자만 읽을 수 있다(리눅스).
    pub fn as_is(bytes: &[u8]) -> io::Result<Vec<u8>> {
        Ok(bytes.to_vec())
    }
}

/// 이 사용자만 읽고 쓰는 파일을 새로 쓴다.
pub fn private() -> OpenOptions {
    let mut options = OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    options
}

impl Store for Folder {
    fn load(&self, name: &str) -> io::Result<Option<Vec<u8>>> {
        match fs::read(self.dir.join(name)) {
            Ok(bytes) => (self.unlock)(&bytes).map(Some),
            Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(None),
            Err(err) => Err(err),
        }
    }

    fn save(&self, name: &str, bytes: &[u8]) -> io::Result<()> {
        let sealed = (self.lock)(bytes)?;
        let fresh = self.dir.join(format!("{name}.new"));
        let mut file = private().open(&fresh)?;
        file.write_all(&sealed)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&fresh, self.dir.join(name))?;
        #[cfg(unix)]
        File::open(&self.dir)?.sync_all()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn flip(bytes: &[u8]) -> io::Result<Vec<u8>> {
        Ok(bytes.iter().map(|b| b ^ 0xff).collect())
    }

    #[test]
    fn what_was_saved_comes_back_and_is_locked_on_disk() {
        let dir = std::env::temp_dir().join(format!("hande-pc-store-{}", std::process::id()));
        let store = Folder::open(dir.clone(), flip, flip, Duration::ZERO).unwrap();
        assert!(store.load("device").unwrap().is_none());
        store.save("device", b"first").unwrap();
        store.save("device", b"second").unwrap();
        assert_eq!(store.load("device").unwrap().as_deref(), Some(&b"second"[..]));
        assert_eq!(fs::read(dir.join("device")).unwrap(), flip(b"second").unwrap());
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(fs::metadata(dir.join("device")).unwrap().permissions().mode() & 0o777, 0o600);
        }
        let second = Folder::open(dir.clone(), flip, flip, Duration::ZERO);
        assert_eq!(second.err().map(|e| e.kind()), Some(io::ErrorKind::WouldBlock), "one program at a time");
        drop(store);
        assert!(Folder::open(dir.clone(), flip, flip, Duration::ZERO).is_ok());
        fs::remove_dir_all(dir).unwrap();
    }
}
