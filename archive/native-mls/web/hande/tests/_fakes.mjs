// 한데 웹 테스트 공용 가짜(#1047 B-1). 파일마다 복사해 두던 대역 중 모양이 같은 것만 모았다 — `*.test.mjs` 가 아니라 node --test 가 따로 돌리지 않는다.
// 모듈마다 계약이 다른 대역(워커·릴레이·키 입력 document 등)은 각 테스트 파일에 그대로 둔다.

// ---- 저장소 ----

/** Map 기반 저장소(getItem·setItem·removeItem). `map` 으로 저장된 값을 바로 본다. Object.keys 는 저장 키를 돌려주지 않는다. */
export function memStorage(init = {}) {
  const map = new Map(Object.entries(init));
  return { map, getItem: (k) => (map.has(k) ? map.get(k) : null), setItem: (k, v) => map.set(k, String(v)), removeItem: (k) => map.delete(k) };
}

/** localStorage 처럼 Object.keys(storage) 가 저장 키를 돌려주는 저장소 — 키를 훑는 코드(drafts.js · local-room.js)용. */
export function keyedStorage(init = {}) {
  const store = new Map(Object.entries(init));
  const storage = {
    getItem: (k) => (store.has(k) ? store.get(k) : null),
    setItem: (k, v) => store.set(k, String(v)),
    removeItem: (k) => store.delete(k),
  };
  return new Proxy(storage, { ownKeys: () => [...store.keys()], getOwnPropertyDescriptor: (_, k) => (store.has(k) ? { enumerable: true, configurable: true, value: store.get(k) } : undefined) });
}

// ---- 최소 가짜 DOM ----
// ui.js 의 el() 빌더와 renderShell 이 쓰는 만큼만: createElement·createElementNS·createTextNode, 속성·dataset·classList,
// 트리 조작(append·prepend·insertBefore·replaceChildren·replaceWith·remove), textContent, addEventListener + click(),
// 시트용 dialog(open · showModal · close).
// 선택자는 태그 · `.클래스` · `[속성]` · `[속성=값]` 과 자손(공백)·자식(`>`) 결합, `:scope` 만 — 모르는 선택자는 던진다(조용히 틀리지 않게).
// 배치·스크롤·스타일 계산은 없다. focus() 는 activeElement 만 바꾼다(이벤트 없음). 이벤트는 대상 노드의 리스너만 부른다(버블링 없음).

const kebab = (name) => name.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`);

function detach(node) {
  const parent = node.parentNode;
  if (!parent) return;
  parent.childNodes.splice(parent.childNodes.indexOf(node), 1);
  node.parentNode = null;
}

class FakeText {
  constructor(data, doc) {
    this.nodeType = 3;
    this.data = String(data);
    this.ownerDocument = doc;
    this.parentNode = null;
  }
  get textContent() { return this.data; }
  set textContent(value) { this.data = String(value); }
  remove() { detach(this); }
}

const SCOPE = Symbol('scope');
const COMPOUND = /^([a-zA-Z][\w-]*|\*)?((?:\.[\w-]+|\[[\w-]+(?:=(?:"[^"]*"|'[^']*'|[^\]"'\s]*))?\])*)$/;
const PART = /\.([\w-]+)|\[([\w-]+)(?:=(?:"([^"]*)"|'([^']*)'|([^\]"'\s]*)))?\]/g;

function parseSelector(selector) {
  const steps = [];
  let combinator = null;
  for (const token of String(selector).trim().replace(/\s*>\s*/g, ' > ').split(/\s+/)) {
    if (token === '>') { combinator = '>'; continue; }
    let compound = SCOPE;
    if (token !== ':scope') {
      const m = COMPOUND.exec(token);
      if (!m || token === '') throw new Error(`가짜 DOM: 지원하지 않는 선택자 ${selector}`);
      const parts = [...m[2].matchAll(PART)];
      compound = {
        tag: m[1] && m[1] !== '*' ? m[1].toLowerCase() : null,
        classes: parts.filter((p) => p[1]).map((p) => p[1]),
        attrs: parts.filter((p) => p[2]).map((p) => [p[2], p[3] ?? p[4] ?? p[5]]),
      };
    }
    steps.push({ combinator: steps.length === 0 ? null : combinator ?? ' ', compound });
    combinator = null;
  }
  return steps;
}

function matchCompound(node, compound, scope) {
  if (node?.nodeType !== 1) return false;
  if (compound === SCOPE) return node === scope;
  if (compound.tag && node.tagName.toLowerCase() !== compound.tag) return false;
  if (!compound.classes.every((name) => node.classList.contains(name))) return false;
  return compound.attrs.every(([name, value]) => (value === undefined ? node.hasAttribute(name) : node.getAttribute(name) === value));
}

function matchSteps(node, steps, i, scope) {
  if (!matchCompound(node, steps[i].compound, scope)) return false;
  if (i === 0) return true;
  if (steps[i].combinator === '>') return matchSteps(node.parentNode, steps, i - 1, scope);
  for (let up = node.parentNode; up; up = up.parentNode) if (matchSteps(up, steps, i - 1, scope)) return true;
  return false;
}

class FakeElement {
  constructor(tag, doc, namespaceURI = null) {
    this.nodeType = 1;
    this.namespaceURI = namespaceURI;
    this.tagName = namespaceURI ? tag : tag.toUpperCase();   // SVG 요소는 브라우저처럼 소문자 그대로
    this.ownerDocument = doc;
    this.parentNode = null;
    this.childNodes = [];
    this.attrs = new Map();
    this.listeners = new Map();
    this.style = {};
    const node = this;
    this.dataset = new Proxy({}, {
      get: (_, key) => (typeof key === 'string' ? node.getAttribute(`data-${kebab(key)}`) ?? undefined : undefined),
      set: (_, key, value) => { node.setAttribute(`data-${kebab(key)}`, value); return true; },
      deleteProperty: (_, key) => { node.removeAttribute(`data-${kebab(key)}`); return true; },
      has: (_, key) => node.hasAttribute(`data-${kebab(key)}`),
    });
  }

  getAttribute(name) { return this.attrs.has(name) ? this.attrs.get(name) : null; }
  setAttribute(name, value) { this.attrs.set(name, String(value)); }
  removeAttribute(name) { this.attrs.delete(name); }
  hasAttribute(name) { return this.attrs.has(name); }

  get className() { return this.getAttribute('class') ?? ''; }
  set className(value) { this.setAttribute('class', value); }
  get classList() {
    const names = () => this.className.split(/\s+/).filter(Boolean);
    const write = (list) => this.setAttribute('class', list.join(' '));
    const add = (...more) => write([...new Set([...names(), ...more])]);
    const remove = (...less) => write(names().filter((name) => !less.includes(name)));
    return {
      contains: (name) => names().includes(name),
      add, remove,
      toggle: (name, force) => { const on = force ?? !names().includes(name); if (on) add(name); else remove(name); return on; },
    };
  }
  get hidden() { return this.hasAttribute('hidden'); }
  set hidden(value) { if (value) this.setAttribute('hidden', ''); else this.removeAttribute('hidden'); }
  get disabled() { return this.hasAttribute('disabled'); }
  set disabled(value) { if (value) this.setAttribute('disabled', ''); else this.removeAttribute('disabled'); }
  /** dialog · details 의 open — 브라우저처럼 `open` 속성을 그대로 반영한다. */
  get open() { return this.hasAttribute('open'); }
  set open(value) { if (value) this.setAttribute('open', ''); else this.removeAttribute('open'); }

  /** dialog 만. 모달 배경 · 포커스 가두기 · top layer 는 없다 — open 만 켠다. */
  showModal() {
    if (this.tagName !== 'DIALOG') throw new Error('가짜 DOM: showModal 은 dialog 만');
    this.open = true;
  }
  /** dialog 만. 열려 있으면 닫고 close 리스너를 부른다 — 브라우저는 다음 task 에 부르지만 여기서는 바로 부른다. */
  close() {
    if (this.tagName !== 'DIALOG') throw new Error('가짜 DOM: close 는 dialog 만');
    if (!this.open) return;
    this.open = false;
    const event = { type: 'close', target: this, currentTarget: this };
    for (const fn of this.listeners.get('close') ?? []) fn(event);
  }

  get children() { return this.childNodes.filter((child) => child.nodeType === 1); }
  get firstChild() { return this.childNodes[0] ?? null; }
  get lastElementChild() { return this.children.at(-1) ?? null; }
  get previousElementSibling() { const row = this.parentNode?.children ?? []; return row[row.indexOf(this) - 1] ?? null; }
  get nextSibling() { return this.parentNode ? this.parentNode.childNodes[this.parentNode.childNodes.indexOf(this) + 1] ?? null : null; }
  get parentElement() { return this.parentNode; }
  /** document.body 아래에 붙어 있을 때만 true(브라우저와 같은 뜻). */
  get isConnected() {
    let top = this;
    while (top.parentNode) top = top.parentNode;
    return top === this.ownerDocument.body;
  }
  get textContent() { return this.childNodes.map((child) => child.textContent).join(''); }
  set textContent(value) { this.replaceChildren(...(value === '' || value == null ? [] : [String(value)])); }

  insertBefore(node, ref) {
    const child = typeof node === 'string' ? this.ownerDocument.createTextNode(node) : node;
    detach(child);
    const at = ref == null ? this.childNodes.length : this.childNodes.indexOf(ref);
    if (at < 0) throw new Error('가짜 DOM: ref 가 이 노드의 자식이 아니다');
    this.childNodes.splice(at, 0, child);
    child.parentNode = this;
    return child;
  }
  append(...nodes) { for (const node of nodes) this.insertBefore(node, null); }
  prepend(...nodes) { const first = this.firstChild; for (const node of nodes) this.insertBefore(node, first); }
  replaceChildren(...nodes) { for (const child of [...this.childNodes]) detach(child); this.append(...nodes); }
  replaceWith(node) { if (this.parentNode) { this.parentNode.insertBefore(node, this); detach(this); } }
  remove() { detach(this); }
  contains(node) { for (let up = node; up; up = up.parentNode) if (up === this) return true; return false; }

  addEventListener(type, fn) { if (!this.listeners.has(type)) this.listeners.set(type, []); this.listeners.get(type).push(fn); }
  removeEventListener(type, fn) { this.listeners.set(type, (this.listeners.get(type) ?? []).filter((f) => f !== fn)); }
  /** 이 노드의 click 리스너만 부른다(버블링 없음). */
  click() {
    const event = { type: 'click', target: this, currentTarget: this, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; } };
    for (const fn of this.listeners.get('click') ?? []) fn(event);
    return event;
  }

  /** 문서에 붙어 있고 꺼지지 않은 노드만 포커스를 받는다. */
  focus() { if (this.isConnected && !this.disabled) this.ownerDocument.activeElement = this; }

  matches(selector) { const steps = parseSelector(selector); return matchSteps(this, steps, steps.length - 1, this); }
  closest(selector) {
    const steps = parseSelector(selector);
    for (let node = this; node?.nodeType === 1; node = node.parentNode) if (matchSteps(node, steps, steps.length - 1, this)) return node;
    return null;
  }
  querySelectorAll(selector) {
    const steps = parseSelector(selector);
    const found = [];
    const walk = (node) => { for (const child of node.children) { if (matchSteps(child, steps, steps.length - 1, this)) found.push(child); walk(child); } };
    walk(this);
    return found;
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] ?? null; }
}

/** 가짜 document: body 하나, activeElement = body. */
export function fakeDocument() {
  const doc = {
    createElement: (tag) => new FakeElement(tag, doc),
    createElementNS: (ns, tag) => new FakeElement(tag, doc, ns),
    createTextNode: (text) => new FakeText(text, doc),
  };
  doc.body = doc.createElement('body');
  doc.activeElement = doc.body;
  return doc;
}

/**
 * 전역 document · window · navigator 를 가짜로 바꾼다(ui.js 는 전역 document 로 그린다). restore() 로 되돌린다.
 * window 에는 matchMedia 가 없다 — 좁은 화면 · 마우스 없음. 「복사」(navigator.clipboard.writeText)는 글만 `copied` 에 모으고
 * 끝나지 않는 Promise 를 돌려준다 — 복사 뒤 문구를 되돌리는 1.8초 타이머가 걸리지 않게.
 */
export function installFakeDom() {
  const names = ['document', 'window', 'navigator'];
  const saved = names.map((name) => [name, Object.getOwnPropertyDescriptor(globalThis, name)]);
  const document = fakeDocument();
  const copied = [];
  const values = { document, window: {}, navigator: { clipboard: { writeText: (text) => { copied.push(text); return new Promise(() => {}); } } } };
  for (const name of names) Object.defineProperty(globalThis, name, { value: values[name], configurable: true, writable: true });
  return {
    document, copied,
    restore() {
      for (const [name, descriptor] of saved) {
        if (descriptor) Object.defineProperty(globalThis, name, descriptor);
        else delete globalThis[name];
      }
    },
  };
}
