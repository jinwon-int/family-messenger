# 구성요소와 출처

직접 작성한 코드·문서는 루트 [MIT License](LICENSE)를 따릅니다.
이 라이선스는 외부 코드·패키지·컨테이너·고지의 기존 라이선스를 변경하지 않습니다.

| 구성요소 | 출처 | 라이선스 |
|---|---|---|
| Synapse 1.160.0 | https://github.com/element-hq/synapse | AGPL-3.0 (해당 릴리스 원문 기준) |
| Element Web 1.12.27 | https://github.com/element-hq/element-web | AGPL-3.0 (해당 릴리스 원문 기준) |
| PostgreSQL 17 | https://www.postgresql.org/about/licence/ | PostgreSQL License |

이 저장소는 upstream 서버/클라이언트 소스를 복사하지 않고 공개 이미지를 버전/digest로 참조합니다.
직접 작성한 부분은 배포 설정, 초기화·계정 도구, 테스트, 가족용 HTML/SVG와 문서입니다.
Upstream의 라이선스·저작권 표시를 유지하며, 향후 해당 소스를 수정·배포할 때는 원래 라이선스의 소스 제공 등 의무를 적용합니다.
각 이미지에 포함된 다른 구성요소는 해당 이미지의 원래 고지와 라이선스를 따릅니다.

## 웹 메시지 서식

`web/app/package-lock.json`은 DOMPurify 3.5.0
(https://github.com/cure53/DOMPurify, MPL-2.0 OR Apache-2.0)를 고정합니다.
Matrix HTML의 텍스트 서식만 허용하는 데 사용하며, 번들에 upstream 라이선스
고지를 유지합니다. 원본 고지는 설치 패키지의 `LICENSE`를 따릅니다.

## 한데 웹 글꼴

`archive/native-mls/web/hande/fonts/HandeSans-KS.woff2`는 Pretendard 1.3.9 가변 글꼴
(https://github.com/orioncactus/pretendard, SIL Open Font License 1.1)을 KS X 1001 한글 2,350자와
라틴 문자 · 문장 부호로 줄이고 이름을 Hande Sans로 바꾼 수정본입니다. Pretendard는 원 저작자가 예약한 이름이라
수정본에는 쓰지 않습니다. 저작권 표시와 라이선스 전문은 같은 폴더의 `OFL.txt`에 있고, `build.sh`가
글꼴과 함께 배포본에 넣습니다. 앱(iOS · Android)은 이 글꼴을 쓰지 않습니다.

## Native prototype

`server/go.mod` and `server/go.sum` pin `github.com/mattn/go-sqlite3` v1.14.52
(MIT), including the SQLite amalgamation (public domain). The driver is linked
through cgo; Go standard library/toolchain (BSD) and the host libc/loader remain
dependencies. No Tinode, ntfy or Gotify code/assets were copied. See
[server/README.md](server/README.md) for the runtime/build inventory and limits.

## 한데 릴레이

`archive/native-mls/server/go.mod`와 `go.sum`은 `github.com/mattn/go-sqlite3` v1.14.52(MIT)와
`golang.org/x/text` v0.45.0(https://pkg.go.dev/golang.org/x/text, BSD-3-Clause)을 고정합니다.
x/text는 링크 미리보기에서 UTF-8이 아닌 페이지의 글자를 UTF-8로 바꾸는 데 씁니다(#1179).

## 한데 PC 프로그램

`archive/native-mls/pc/Cargo.lock`은 윈도우 빌드에만 `windows` 0.101.0과 같은 저장소의 하위 크레이트
(https://github.com/microsoft/windows-rs, MIT OR Apache-2.0)를 고정합니다. 화면·입력·접근성 API의 바인딩입니다.
나머지는 앱의 공유 코어(`archive/native-mls/ios-ffi`)와 같은 크레이트이고, 그 안에 `uniffi`와 `hpke-rs`(MPL-2.0)가 있습니다.
`archive/native-mls/pc/notices.py`가 이들의 upstream 고지를 모으고, CI가 시험한 프로그램과 한 폴더에 남깁니다. PC로 옮길 때 함께 넣습니다.

## 암호화·브라우저 실험

OpenMLS/Rust 의존성의 버전·출처·라이선스는
`archive/experiments/openmls-browser/dependencies.json`과 `THIRD-PARTY-NOTICES.txt`,
`RUST-STDLIB-NOTICES.html`을 따릅니다. 커스터디 번들의 age·libsodium 의존성은
`archive/experiments/openmls-browser/custody/THIRD-PARTY-NOTICES.txt`와 `package-lock.json`을 따릅니다.
생성된 WASM·브라우저 번들·서버 바이너리를 배포할 때에도 포함된 외부 라이선스와 고지를 유지해야 합니다.
