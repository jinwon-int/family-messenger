//! 화면 요소의 이름과 역할 읽기(UI Automation). 「결제하기」를 누르려는지, 비밀번호 칸인지를 여기서 안다.
//!
//! 읽지 못하면 `None`, 안에 무엇이 있는지 모르면 이름 없는 [`Kind::Unknown`] — 판정은 그때 오너에게 묻는다.

use std::collections::VecDeque;
use std::time::Duration;

use windows::core::{Interface, BSTR};
use windows::Win32::Foundation::{E_FAIL, POINT};
use windows::Win32::System::Com::{CoCreateInstance, CLSCTX_INPROC_SERVER};
use windows::Win32::System::Ole::SafeArrayDestroy;
use windows::Win32::UI::Accessibility::{
    CUIAutomation8, IUIAutomation, IUIAutomation2, IUIAutomationElement, IUIAutomationTreeWalker, IUIAutomationValuePattern, UIA_ButtonControlTypeId,
    UIA_CheckBoxControlTypeId,
    UIA_ComboBoxControlTypeId, UIA_CustomControlTypeId, UIA_DataItemControlTypeId, UIA_DocumentControlTypeId, UIA_EditControlTypeId,
    UIA_GroupControlTypeId,
    UIA_HeaderItemControlTypeId, UIA_HyperlinkControlTypeId, UIA_ImageControlTypeId, UIA_InvokePatternId, UIA_ListItemControlTypeId,
    UIA_MenuItemControlTypeId, UIA_PaneControlTypeId, UIA_RadioButtonControlTypeId, UIA_SplitButtonControlTypeId, UIA_TabItemControlTypeId,
    UIA_TreeItemControlTypeId, UIA_ValuePatternId, UIA_WindowControlTypeId, UIA_CONTROLTYPE_ID,
};

use super::os_error;
use crate::desktop::DeskResult;
use crate::geometry::{Point, Rect};
use crate::policy::{site_of, Element, Kind};

/// 답하지 않는 앱 하나 때문에 멈춰 있지 않게.
const TIMEOUT_MS: u32 = 2000;
/// 글자 조각에서 그것을 담은 단추까지 올라가는 층수.
const CLIMB: usize = 6;
/// 누르는 일이 달린 바깥 상자를 찾는 층수. 페이지 전체에 달아 둔 것까지 세면 모든 곳이 단추가 된다.
const CLICK_HANDLER_NEAR: usize = 2;
/// 요소가 든 페이지들(문서 뿌리)을 찾아 올라가는 층수.
const PAGE_CLIMB: usize = 200;
/// 글자 칸에서 읽어 둘 글의 길이.
const MAX_VALUE: usize = 4000;
/// 이름 없는 단추를 부를 글을 그 안에서 찾을 때 볼 요소 수와 깊이.
const INNER_NODES: usize = 12;
const INNER_DEPTH: usize = 2;
/// 브라우저는 누가 물어본 뒤에야 페이지 안의 요소를 알려 주기 시작한다 — 잠깐 기다렸다 다시 묻는다.
const RETRIES: usize = 3;
const RETRY_WAIT: Duration = Duration::from_millis(300);

type Read<T> = windows::core::Result<T>;

pub struct Reader {
    automation: IUIAutomation,
    walker: IUIAutomationTreeWalker,
}

/// 요소 하나에서 읽은 것.
struct Seen {
    role: UIA_CONTROLTYPE_ID,
    name: String,
    /// 웹 페이지 전체(크로뮴·파이어폭스의 문서 뿌리)이거나 그 바깥 틀 — 안쪽을 읽지 못했다는 뜻이다.
    web_page: bool,
}

impl Reader {
    pub fn new() -> DeskResult<Reader> {
        let automation: IUIAutomation = unsafe { CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER) }.map_err(os_error("ui automation"))?;
        if let Ok(tuned) = automation.cast::<IUIAutomation2>() {
            let _ = unsafe { tuned.SetConnectionTimeout(TIMEOUT_MS) };
            let _ = unsafe { tuned.SetTransactionTimeout(TIMEOUT_MS) };
        }
        let walker = unsafe { automation.ControlViewWalker() }.map_err(os_error("ui automation"))?;
        Ok(Reader { automation, walker })
    }

    pub fn at(&self, at: Point) -> Option<Element> {
        self.patiently(|| unsafe { self.automation.ElementFromPoint(POINT { x: at.x, y: at.y }) })
    }

    pub fn focused(&self) -> Option<Element> {
        self.patiently(|| unsafe { self.automation.GetFocusedElement() })
    }

    /// 읽다가 하나라도 실패하면 읽은 데까지로 짐작하지 않고 다시 읽는다. 끝내 안 되면 모르는 것이다.
    fn patiently(&self, find: impl Fn() -> Read<IUIAutomationElement>) -> Option<Element> {
        let mut last = None;
        for attempt in 0..RETRIES {
            if attempt > 0 {
                std::thread::sleep(RETRY_WAIT);
            }
            match find().and_then(|found| self.describe(&found)) {
                Ok((element, false)) => return Some(element),
                Ok((element, true)) => last = Some(element),
                Err(_) => {}
            }
        }
        last
    }

    /// 요소와, 그것이 「페이지 전체」로만 읽혔는지.
    fn describe(&self, first: &IUIAutomationElement) -> Read<(Element, bool)> {
        let seen = read(first)?;
        let (sites, page) = self.pages(first)?;
        let done = |element: Element| Ok((Element { sites: sites.clone(), page: page.clone(), ..element }, seen.web_page));
        if seen.web_page || draws_itself(first, &seen)? {
            return done(element(first, Kind::Unknown, String::new())?);
        }
        let own_kind = kind_of(seen.role);
        if matches!(own_kind, Kind::Button | Kind::Link | Kind::Edit) {
            return done(element(first, own_kind, seen.name)?);
        }
        // 글자·그림이면 그것을 담은 단추나 링크를 찾는다. 누르는 일이 달렸다고만 알려 주는 것(웹의 div 단추)도 가까이 있으면 단추로 친다.
        let mut here = first.clone();
        let mut clickable = if invokable(first)? { Some(first.clone()) } else { None };
        for level in 0..CLIMB {
            let Some(parent) = maybe(unsafe { self.walker.GetParentElement(&here) })? else { break };
            let up = read(&parent)?;
            // 문서 안의 글은 문서를 치는 칸이 아니다.
            if up.web_page || matches!(up.role, UIA_WindowControlTypeId | UIA_DocumentControlTypeId) {
                break;
            }
            let kind = kind_of(up.role);
            if matches!(kind, Kind::Button | Kind::Link | Kind::Edit) {
                let name = if up.name.is_empty() { seen.name } else { up.name };
                return done(element(&parent, kind, name)?);
            }
            if clickable.is_none() && level < CLICK_HANDLER_NEAR && invokable(&parent)? {
                clickable = Some(parent.clone());
            }
            here = parent;
        }
        let Some(button) = clickable else {
            // 안을 스스로 그리면서 제 창도 이름도 없는 자리(Qt·자바 앱). 빈 바탕일 수도 있지만 알 수 없다.
            let area = matches!(seen.role, UIA_PaneControlTypeId | UIA_WindowControlTypeId | UIA_CustomControlTypeId | UIA_GroupControlTypeId);
            let blind = area && seen.name.is_empty() && page.is_empty();
            return done(element(first, if blind { Kind::Unknown } else { own_kind }, seen.name)?);
        };
        let name = if seen.name.is_empty() { self.words_inside(&button)? } else { seen.name };
        done(element(first, Kind::Button, name)?)
    }

    /// 이 요소가 든 웹 페이지와 그 바깥 페이지들의 호스트, 그리고 바로 그 페이지의 주소. 크로뮴과 파이어폭스는 문서의 「값」으로 주소를 알려 준다.
    fn pages(&self, element: &IUIAutomationElement) -> Read<(Vec<String>, String)> {
        let (mut sites, mut page) = (Vec::new(), String::new());
        if !in_browser_engine(element)? {
            return Ok((sites, page));
        }
        let mut here = element.clone();
        for _ in 0..PAGE_CLIMB {
            if unsafe { here.CurrentControlType() }? == UIA_DocumentControlTypeId {
                let address = value(&here)?.unwrap_or_default();
                let site = site_of(&address);
                if !site.is_empty() && !sites.contains(&site) {
                    sites.push(site);
                }
                if page.is_empty() {
                    page = address;
                }
            }
            match maybe(unsafe { self.walker.GetParentElement(&here) })? {
                Some(parent) => here = parent,
                None => return Ok((sites, page)),
            }
        }
        // 끝까지 올라가 보지 못했다 — 바깥에 어느 페이지가 있는지 모른다.
        Err(E_FAIL.into())
    }

    /// 단추라고 밝히지 않은 단추는 이름도 없기 쉽다 — 안에 보이는 글로 부른다.
    fn words_inside(&self, button: &IUIAutomationElement) -> Read<String> {
        let mut words = Vec::new();
        let mut boxes = VecDeque::from([(button.clone(), 0)]);
        let mut left = INNER_NODES;
        while let Some((parent, depth)) = boxes.pop_front() {
            let mut next = maybe(unsafe { self.walker.GetFirstChildElement(&parent) })?;
            while let Some(child) = next.filter(|_| left > 0) {
                left -= 1;
                let name = text(unsafe { child.CurrentName() })?;
                if !name.is_empty() {
                    words.push(name);
                } else if depth < INNER_DEPTH {
                    boxes.push_back((child.clone(), depth + 1));
                }
                next = maybe(unsafe { self.walker.GetNextSiblingElement(&child) })?;
            }
        }
        Ok(words.join(" "))
    }
}

/// 「그런 것이 없다」와 「읽지 못했다」를 가른다. 없으면 윈도우는 성공이라면서 빈 것을 준다.
fn maybe<T>(read: Read<T>) -> Read<Option<T>> {
    match read {
        Ok(found) => Ok(Some(found)),
        Err(err) if err.code().is_ok() => Ok(None),
        Err(err) => Err(err),
    }
}

fn invokable(element: &IUIAutomationElement) -> Read<bool> {
    Ok(maybe(unsafe { element.GetCurrentPattern(UIA_InvokePatternId) })?.is_some())
}

fn element(source: &IUIAutomationElement, kind: Kind, name: String) -> Read<Element> {
    // 읽지 못하면 비밀번호 칸으로 친다: 틀리면 입력을 안 하는 쪽으로.
    let password = kind == Kind::Edit && unsafe { source.CurrentIsPassword() }.map_or(true, |b| b.as_bool());
    // 한 줄·여러 줄 글자 칸만. 문서 전체는 길고, 값이 글이 아니라 주소이기도 하다.
    let holds_text = kind == Kind::Edit && !password && unsafe { source.CurrentControlType() }? == UIA_EditControlTypeId;
    let value = if holds_text { value(source).ok().flatten().map(|v| v.chars().take(MAX_VALUE).collect()) } else { None };
    let r = unsafe { source.CurrentBoundingRectangle() }?;
    Ok(Element { name, kind, password, value, id: runtime_id(source), area: Some(Rect::new(r.left, r.top, r.right, r.bottom)), ..Element::default() })
}

fn value(element: &IUIAutomationElement) -> Read<Option<String>> {
    match maybe(unsafe { element.GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId) })? {
        Some(pattern) => Ok(Some(String::from_utf16_lossy(&unsafe { pattern.CurrentValue() }?))),
        None => Ok(None),
    }
}

/// 이 요소의 번호. 화면이 다시 그려져도 같은 칸이면 그대로다.
fn runtime_id(element: &IUIAutomationElement) -> Vec<i32> {
    let Ok(array) = (unsafe { element.GetRuntimeId() }) else { return Vec::new() };
    if array.is_null() {
        return Vec::new();
    }
    // 우리에게 넘어온 정수 배열이다. 베끼고 돌려준다.
    let id = unsafe {
        let array = &*array;
        let count = array.rgsabound[0].cElements as usize;
        if array.cDims == 1 && array.cbElements as usize == size_of::<i32>() && !array.pvData.is_null() {
            std::slice::from_raw_parts(array.pvData.cast::<i32>(), count).to_vec()
        } else {
            Vec::new()
        }
    };
    let _ = unsafe { SafeArrayDestroy(array) };
    id
}

fn read(element: &IUIAutomationElement) -> Read<Seen> {
    let role = unsafe { element.CurrentControlType() }?;
    let name = text(unsafe { element.CurrentName() })?;
    let web_page = match role {
        UIA_PaneControlTypeId => in_browser_engine(element)?,
        // 「인터넷 익스플로러 모드」와 앱 속의 옛 웹 화면은 문서의 값이 주소다. 글을 치는 문서(워드, 메모장)는 그렇지 않다.
        UIA_DocumentControlTypeId => in_browser_engine(element)? || value(element)?.is_some_and(|v| v.contains("://") && !v.contains(char::is_whitespace)),
        _ => false,
    };
    Ok(Seen { role, name, web_page })
}

/// 안을 스스로 그리는 창(카카오톡, 증권 앱, 게임). 단추가 있어도 윈도우는 모르므로 빈 바탕처럼 보인다.
fn draws_itself(element: &IUIAutomationElement, seen: &Seen) -> Read<bool> {
    let bare = matches!(seen.role, UIA_PaneControlTypeId | UIA_WindowControlTypeId | UIA_CustomControlTypeId);
    Ok(bare && !unsafe { element.CurrentNativeWindowHandle() }?.0.is_null())
}

fn text(read: Read<BSTR>) -> Read<String> {
    read.map(|b| String::from_utf16_lossy(&b).trim().to_string())
}

fn in_browser_engine(element: &IUIAutomationElement) -> Read<bool> {
    let framework = text(unsafe { element.CurrentFrameworkId() })?;
    let class = text(unsafe { element.CurrentClassName() })?;
    Ok(matches!(framework.as_str(), "Chrome" | "Gecko" | "InternetExplorer")
        || class.starts_with("Chrome_")
        || class.starts_with("Mozilla")
        || class == "Internet Explorer_Server")
}

fn kind_of(role: UIA_CONTROLTYPE_ID) -> Kind {
    match role {
        UIA_ButtonControlTypeId
        | UIA_SplitButtonControlTypeId
        | UIA_MenuItemControlTypeId
        | UIA_CheckBoxControlTypeId
        | UIA_RadioButtonControlTypeId
        | UIA_TabItemControlTypeId
        | UIA_ComboBoxControlTypeId => Kind::Button,
        UIA_HyperlinkControlTypeId | UIA_ListItemControlTypeId | UIA_TreeItemControlTypeId | UIA_DataItemControlTypeId | UIA_HeaderItemControlTypeId => {
            Kind::Link
        }
        UIA_EditControlTypeId | UIA_DocumentControlTypeId => Kind::Edit,
        UIA_ImageControlTypeId | UIA_CustomControlTypeId => Kind::Unknown,
        _ => Kind::Surface,
    }
}
