//! 릴레이와 주고받는 HTTP(WinHTTP). 짝짓기한 주소에만 연결하고, 이 PC 의 출입증은 그 주소로만 나간다.

use core::ffi::c_void;

use family_mls_ios_ffi::{HttpHeader, HttpResponse, HttpTransport, RoomError};
use windows::core::{w, Error, HSTRING, PCWSTR};
use windows::Win32::Foundation::WIN32_ERROR;
use windows::Win32::Networking::WinHttp::*;

use crate::pairing::{Pairing, Pass};
use crate::rooms::host;

/// 이름 찾기 · 연결 · 보내기 · 받기에 기다리는 시간(밀리초). 받기는 릴레이가 새 소식을 기다려 주는 시간(최대 25초)보다 길다.
const TIMEOUTS: [i32; 4] = [10_000, 10_000, 30_000, 40_000];
/// 릴레이가 내주는 가장 큰 것은 50 MiB 첨부다.
const RESPONSE_MAX: usize = 64 << 20;

struct Handle(*mut c_void);

// WinHTTP 의 세션과 연결은 여러 스레드가 함께 쓸 수 있다. 요청은 만든 스레드에서 닫는다.
unsafe impl Send for Handle {}
unsafe impl Sync for Handle {}

impl Handle {
    fn new(raw: *mut c_void) -> windows::core::Result<Handle> {
        if raw.is_null() { Err(Error::from_thread()) } else { Ok(Handle(raw)) }
    }

    fn set(&self, option: u32, value: u32) -> windows::core::Result<()> {
        unsafe { WinHttpSetOption(Some(self.0.cast_const()), option, Some(&value.to_ne_bytes())) }
    }

    /// 응답 머리에 적힌 수.
    fn number(&self, what: u32) -> windows::core::Result<u32> {
        let (mut value, mut len) = (0u32, size_of::<u32>() as u32);
        let into = Some((&mut value as *mut u32).cast());
        unsafe { WinHttpQueryHeaders(self.0, what | WINHTTP_QUERY_FLAG_NUMBER, PCWSTR::null(), into, &mut len, std::ptr::null_mut()) }?;
        Ok(value)
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        let _ = unsafe { WinHttpCloseHandle(self.0) };
    }
}

pub struct Http {
    // 적힌 차례로 닫힌다: 연결 먼저, 세션 나중.
    connection: Handle,
    _session: Handle,
    secure: bool,
    base: String,
    pass: Option<Pass>,
}

impl Http {
    pub fn new(pairing: &Pairing) -> Result<Http, RoomError> {
        Http::connect(pairing).map_err(|err| host(said(&err)))
    }

    fn connect(pairing: &Pairing) -> windows::core::Result<Http> {
        let address: Vec<u16> = pairing.relay.encode_utf16().collect();
        let mut parts = URL_COMPONENTS { dwStructSize: size_of::<URL_COMPONENTS>() as u32, dwHostNameLength: u32::MAX, ..Default::default() };
        unsafe { WinHttpCrackUrl(&address, 0, &mut parts) }?;
        // `address` 안을 가리킨다.
        let name = HSTRING::from_wide(unsafe { std::slice::from_raw_parts(parts.lpszHostName.0, parts.dwHostNameLength as usize) });
        // https 가 아닌 주소는 이 컴퓨터 안뿐이다(`Pairing::read`).
        let secure = parts.nScheme == WINHTTP_INTERNET_SCHEME_HTTPS;
        let proxy = if secure { WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY } else { WINHTTP_ACCESS_TYPE_NO_PROXY };

        let session = Handle::new(unsafe { WinHttpOpen(w!("hande-pc"), proxy, PCWSTR::null(), PCWSTR::null(), 0) })?;
        let [find, connect, send, receive] = TIMEOUTS;
        unsafe { WinHttpSetTimeouts(session.0, find, connect, send, receive) }?;
        // 윈도우 10 의 옛 판은 TLS 1.3 을 모른다.
        let tls = |versions| session.set(WINHTTP_OPTION_SECURE_PROTOCOLS, versions);
        tls(WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2 | WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3).or_else(|_| tls(WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2))?;
        let connection = Handle::new(unsafe { WinHttpConnect(session.0, &name, parts.nPort, 0) })?;
        Ok(Http { connection, _session: session, secure, base: pairing.relay.clone(), pass: pairing.pass.clone() })
    }

    fn exchange(&self, method: &str, path: &str, headers: &[HttpHeader], body: Option<&[u8]>) -> windows::core::Result<HttpResponse> {
        let flags = if self.secure { WINHTTP_FLAG_SECURE } else { WINHTTP_OPEN_REQUEST_FLAGS(0) };
        let (method, path) = (HSTRING::from(method), HSTRING::from(path));
        let request = Handle::new(unsafe {
            WinHttpOpenRequest(self.connection.0, &method, &path, PCWSTR::null(), PCWSTR::null(), std::ptr::null(), flags)
        })?;
        // 다른 주소로 따라가면 출입증이 그리로 간다.
        request.set(WINHTTP_OPTION_DISABLE_FEATURE, WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_AUTHENTICATION)?;

        let mut lines: String = headers.iter().map(|h| format!("{}: {}\r\n", h.name, h.value)).collect();
        if body.is_some() && !headers.iter().any(|h| h.name.eq_ignore_ascii_case("content-type")) {
            lines += "Content-Type: application/json\r\n";
        }
        if let Some(pass) = &self.pass {
            lines += &format!("CF-Access-Client-Id: {}\r\nCF-Access-Client-Secret: {}\r\n", pass.id, pass.secret);
        }
        let lines: Vec<u16> = lines.encode_utf16().collect();
        let size = body.map_or(0, <[u8]>::len) as u32;
        let content = body.map(|bytes| bytes.as_ptr().cast());
        unsafe {
            WinHttpSendRequest(request.0, (!lines.is_empty()).then_some(&lines), content, size, size, 0)?;
            WinHttpReceiveResponse(request.0, std::ptr::null_mut())?;
        }

        let status = request.number(WINHTTP_QUERY_STATUS_CODE)?;
        let promised = request.number(WINHTTP_QUERY_CONTENT_LENGTH).ok();
        let (mut answer, mut chunk) = (Vec::new(), vec![0u8; 64 << 10]);
        loop {
            let mut got = 0u32;
            unsafe { WinHttpReadData(request.0, chunk.as_mut_ptr().cast(), chunk.len() as u32, &mut got) }?;
            if got == 0 {
                // 도중에 끊겨도 WinHTTP 는 다 받은 것처럼 끝낸다.
                if promised.is_some_and(|size| size as usize != answer.len()) {
                    return Err(WIN32_ERROR(ERROR_WINHTTP_CONNECTION_ERROR).into());
                }
                return Ok(HttpResponse { status: status as u16, body: answer });
            }
            answer.extend_from_slice(&chunk[..got as usize]);
            if answer.len() > RESPONSE_MAX {
                return Err(WIN32_ERROR(ERROR_WINHTTP_INVALID_SERVER_RESPONSE).into());
            }
        }
    }
}

impl HttpTransport for Http {
    fn send(&self, method: String, url: String, headers: Vec<HttpHeader>, body: Option<Vec<u8>>) -> Result<HttpResponse, RoomError> {
        let path = url.strip_prefix(&self.base).filter(|path| path.starts_with('/')).ok_or_else(|| host("짝짓기한 곳이 아닌 주소입니다"))?;
        let answer = self.exchange(&method, path, &headers, body.as_deref()).map_err(|err| host(said(&err)))?;
        // 릴레이의 오류는 모두 JSON 이다. 그 밖의 것은 앞문이나 그 앞의 서버가 쓴 안내 페이지다.
        match answer.status {
            300..=399 | 401 | 403 | 500..=599 if answer.body.first() == Some(&b'{') => Ok(answer),
            300..=399 | 401 | 403 => Err(host("릴레이 앞문이 이 PC 의 출입증을 받지 않습니다. 짝짓기 파일을 새로 받아 주세요.")),
            500..=599 => Err(host(format!("릴레이가 잠시 답하지 않습니다({}).", answer.status))),
            _ => Ok(answer),
        }
    }
}

fn said(err: &Error) -> String {
    // HRESULT 의 아래 16비트가 WinHTTP 의 번호다.
    let code = err.code().0 as u32 & 0xffff;
    match code {
        ERROR_WINHTTP_TIMEOUT | ERROR_WINHTTP_NAME_NOT_RESOLVED | ERROR_WINHTTP_CANNOT_CONNECT | ERROR_WINHTTP_CONNECTION_ERROR => {
            format!("릴레이에 닿지 않습니다. 인터넷 연결을 확인해 주세요({code}).")
        }
        ERROR_WINHTTP_SECURE_FAILURE | ERROR_WINHTTP_SECURE_CHANNEL_ERROR => {
            format!("안전한 연결을 맺지 못했습니다. PC 의 날짜와 시각을 확인해 주세요({code}).")
        }
        _ => format!("연결하지 못했습니다({code})."),
    }
}
