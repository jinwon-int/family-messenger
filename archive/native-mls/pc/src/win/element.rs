//! 화면 요소의 이름과 역할 읽기(UI Automation). 「결제하기」를 누르려는지, 비밀번호 칸인지를 여기서 안다.
//!
//! 읽지 못하면 `None` 이거나 이름 없는 [`Kind::Unknown`] — 판정은 그때 오너에게 묻는다.

use std::collections::VecDeque;
use std::time::Duration;

use windows::core::{Interface, BSTR};
use windows::Win32::Foundation::POINT;
use windows::Win32::System::Com::{CoCreateInstance, CLSCTX_INPROC_SERVER};
use windows::Win32::UI::Accessibility::{
    CUIAutomation8, IUIAutomation, IUIAutomation2, IUIAutomationElement, IUIAutomationTreeWalker, IUIAutomationValuePattern, UIA_ButtonControlTypeId,
    UIA_CheckBoxControlTypeId,
    UIA_ComboBoxControlTypeId, UIA_CustomControlTypeId, UIA_DataItemControlTypeId, UIA_DocumentControlTypeId, UIA_EditControlTypeId,
    UIA_HeaderItemControlTypeId, UIA_HyperlinkControlTypeId, UIA_ImageControlTypeId, UIA_InvokePatternId, UIA_ListItemControlTypeId,
    UIA_MenuItemControlTypeId, UIA_PaneControlTypeId, UIA_RadioButtonControlTypeId, UIA_SplitButtonControlTypeId, UIA_TabItemControlTypeId,
    UIA_TreeItemControlTypeId, UIA_ValuePatternId, UIA_WindowControlTypeId, UIA_CONTROLTYPE_ID,
};

use super::os_error;
use crate::desktop::DeskResult;
use crate::geometry::Point;
use crate::policy::{site_of, Element, Kind};

/// 답하지 않는 앱 하나 때문에 멈춰 있지 않게.
const TIMEOUT_MS: u32 = 2000;
/// 글자 조각에서 그것을 담은 단추까지 올라가는 층수.
const CLIMB: usize = 6;
/// 누르는 일이 달린 바깥 상자를 찾는 층수. 페이지 전체에 달아 둔 것까지 세면 모든 곳이 단추가 된다.
const CLICK_HANDLER_NEAR: usize = 2;
/// 요소가 든 페이지들(문서 뿌리)을 찾아 올라가는 층수.
const PAGE_CLIMB: usize = 100;
/// 이름 없는 단추를 부를 글을 그 안에서 찾을 때 볼 요소 수와 깊이.
const INNER_NODES: usize = 12;
const INNER_DEPTH: usize = 2;
/// 브라우저는 누가 물어본 뒤에야 페이지 안의 요소를 알려 주기 시작한다 — 잠깐 기다렸다 다시 묻는다.
const RETRIES: usize = 3;
const RETRY_WAIT: Duration = Duration::from_millis(300);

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
        self.patiently(|| unsafe { self.automation.ElementFromPoint(POINT { x: at.x, y: at.y }) }.ok())
    }

    pub fn focused(&self) -> Option<Element> {
        self.patiently(|| unsafe { self.automation.GetFocusedElement() }.ok())
    }

    fn patiently(&self, find: impl Fn() -> Option<IUIAutomationElement>) -> Option<Element> {
        let mut last = None;
        for attempt in 0..RETRIES {
            if attempt > 0 {
                std::thread::sleep(RETRY_WAIT);
            }
            let found = find()?;
            let (mut element, whole_page) = self.describe(found.clone())?;
            element.sites = self.sites(found);
            if !whole_page {
                return Some(element);
            }
            last = Some(element);
        }
        last
    }

    /// 요소와, 그것이 「페이지 전체」로만 읽혔는지.
    fn describe(&self, first: IUIAutomationElement) -> Option<(Element, bool)> {
        let seen = read(&first)?;
        if seen.web_page {
            return Some((Element { kind: Kind::Unknown, ..Element::default() }, true));
        }
        let own_kind = kind_of(seen.role);
        if matches!(own_kind, Kind::Button | Kind::Link | Kind::Edit) {
            return Some((element(&first, own_kind, seen.name), false));
        }
        // 글자·그림이면 그것을 담은 단추나 링크를 찾는다. 누르는 일이 달렸다고만 알려 주는 것(웹의 div 단추)도 가까이 있으면 단추로 친다.
        let mut here = first.clone();
        let mut clickable = invokable(&first).then(|| first.clone());
        for level in 0..CLIMB {
            let Ok(parent) = (unsafe { self.walker.GetParentElement(&here) }) else { break };
            let Some(up) = read(&parent) else { break };
            if up.web_page || up.role == UIA_WindowControlTypeId {
                break;
            }
            let kind = kind_of(up.role);
            if matches!(kind, Kind::Button | Kind::Link | Kind::Edit) {
                let name = if up.name.is_empty() { seen.name } else { up.name };
                return Some((element(&parent, kind, name), false));
            }
            if clickable.is_none() && level < CLICK_HANDLER_NEAR && invokable(&parent) {
                clickable = Some(parent.clone());
            }
            here = parent;
        }
        let Some(button) = clickable else { return Some((element(&first, own_kind, seen.name), false)) };
        let name = if seen.name.is_empty() { self.words_inside(&button) } else { seen.name };
        Some((element(&first, Kind::Button, name), false))
    }

    /// 이 요소가 든 웹 페이지와 그 바깥 페이지들의 호스트. 크로뮴과 파이어폭스는 문서의 「값」으로 주소를 알려 준다.
    fn sites(&self, element: IUIAutomationElement) -> Vec<String> {
        let mut sites = Vec::new();
        if !in_browser_engine(&element) {
            return sites;
        }
        let mut here = element;
        for _ in 0..PAGE_CLIMB {
            if unsafe { here.CurrentControlType() }.is_ok_and(|role| role == UIA_DocumentControlTypeId) {
                let value = unsafe { here.GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId) };
                let site = site_of(&text(value.and_then(|v| unsafe { v.CurrentValue() })));
                if !site.is_empty() && !sites.contains(&site) {
                    sites.push(site);
                }
            }
            let Ok(parent) = (unsafe { self.walker.GetParentElement(&here) }) else { break };
            here = parent;
        }
        sites
    }

    /// 단추라고 밝히지 않은 단추는 이름도 없기 쉽다 — 안에 보이는 글로 부른다.
    fn words_inside(&self, button: &IUIAutomationElement) -> String {
        let mut words = Vec::new();
        let mut boxes = VecDeque::from([(button.clone(), 0)]);
        let mut left = INNER_NODES;
        while let Some((parent, depth)) = boxes.pop_front() {
            let mut next = unsafe { self.walker.GetFirstChildElement(&parent) }.ok();
            while let Some(child) = next.filter(|_| left > 0) {
                left -= 1;
                let name = text(unsafe { child.CurrentName() });
                if !name.is_empty() {
                    words.push(name);
                } else if depth < INNER_DEPTH {
                    boxes.push_back((child.clone(), depth + 1));
                }
                next = unsafe { self.walker.GetNextSiblingElement(&child) }.ok();
            }
        }
        words.join(" ")
    }
}

fn invokable(element: &IUIAutomationElement) -> bool {
    unsafe { element.GetCurrentPattern(UIA_InvokePatternId) }.is_ok()
}

fn element(source: &IUIAutomationElement, kind: Kind, name: String) -> Element {
    // 읽지 못하면 비밀번호 칸으로 친다: 틀리면 입력을 안 하는 쪽으로.
    let password = kind == Kind::Edit && unsafe { source.CurrentIsPassword() }.map_or(true, |b| b.as_bool());
    Element { name, kind, password, ..Element::default() }
}

fn read(element: &IUIAutomationElement) -> Option<Seen> {
    let role = unsafe { element.CurrentControlType() }.ok()?;
    let name = text(unsafe { element.CurrentName() });
    let web_page = matches!(role, UIA_DocumentControlTypeId | UIA_PaneControlTypeId) && in_browser_engine(element);
    Some(Seen { role, name, web_page })
}

fn text(read: windows::core::Result<BSTR>) -> String {
    read.map(|b| String::from_utf16_lossy(&b).trim().to_string()).unwrap_or_default()
}

fn in_browser_engine(element: &IUIAutomationElement) -> bool {
    let framework = text(unsafe { element.CurrentFrameworkId() });
    let class = text(unsafe { element.CurrentClassName() });
    matches!(framework.as_str(), "Chrome" | "Gecko") || class.starts_with("Chrome_") || class.starts_with("Mozilla")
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
