// Watts Augen und Hände im Browser. Läuft in einer eigenen Welt, die Seite kommt an nichts davon heran.
// Werte aus Feldern verlassen diese Datei nie, nur ob etwas drinsteht. Was erlaubt ist, entscheidet PilotRules.swift.
globalThis.pilot = (() => {
  let list = [], stamp = 0;
  const squeeze = (s, n) => (s || "").replace(/\s+/g, " ").trim().slice(0, n);
  const root = el => el.getRootNode();
  function* walk(node) {
    for (const el of node.children || []) { yield el; if (el.shadowRoot) yield* walk(el.shadowRoot); yield* walk(el) }
  }
  const up = el => el.parentElement || root(el).host || null;
  function visible(el) {
    const r = el.getBoundingClientRect();
    if (r.width < 6 || r.height < 6 || r.bottom < 0 || r.right < 0 || r.top > innerHeight || r.left > innerWidth) return false;
    const s = getComputedStyle(el);
    if (s.visibility !== "visible" || s.pointerEvents === "none") return false;
    for (let e = el; e; e = up(e)) if (+getComputedStyle(e).opacity < .15) return false;
    // Liegt etwas darüber, tippte man in Wahrheit auf das andere
    const x = Math.min(innerWidth - 2, Math.max(1, r.left + r.width / 2)), y = Math.min(innerHeight - 2, Math.max(1, r.top + r.height / 2));
    let top = document.elementFromPoint(x, y);
    while (top?.shadowRoot) { const inner = top.shadowRoot.elementFromPoint(x, y); if (!inner || inner === top) break; top = inner }
    for (let e = top; e; e = up(e)) if (e === el) return true;
    return !!top && (el.contains(top) || [...(el.labels || [])].some(l => l.contains(top)));
  }
  const byID = (el, ids) => (ids || "").split(/\s+/).map(i => root(el).getElementById?.(i)?.innerText || "").join(" ");
  function label(el) {
    const field = /^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName), pressed = field && /^(submit|button|reset|image)$/.test(el.type);
    const seen = pressed ? el.value || el.alt : field ? [...(el.labels || [])].map(l => l.innerText).join(" ") : el.innerText;
    const said = el.getAttribute("aria-label") || byID(el, el.getAttribute("aria-labelledby"));
    // Beides zeigen, wenn es sich widerspricht: Ein harmloser Vorlesetext darf „Jetzt kaufen“ nicht verdecken
    const a = squeeze(seen, 120), b = squeeze(said, 120);
    let t = a && b && !a.toLowerCase().includes(b.toLowerCase()) && !b.toLowerCase().includes(a.toLowerCase()) ? a + " / " + b : a.length >= b.length ? a : b;
    if (!t) t = squeeze(el.placeholder || el.title || el.querySelector?.("img[alt],svg title")?.alt || el.querySelector?.("svg title")?.textContent, 120);
    if (!t && field) t = squeeze(el.closest("label,td,li,p,div")?.innerText, 60) || squeeze(el.name, 40);
    return t;
  }
  const secretAuto = /password|one-time-code|(^|\s)cc-/;
  const secretField = e => e.type === "password" || secretAuto.test((e.autocomplete || "").toLowerCase()) || /cardnumber|cvc|cvv|iban|passw/i.test(e.name + " " + e.id);
  const scope = el => el.form || el.closest?.("dialog,[role=dialog],[role=alertdialog],[aria-modal=true],form") || null;
  const sends = form => [...(form?.elements || [])].find(e => /^(submit|image)$/.test(e.type));
  function describe(el, n) {
    const tag = el.tagName, type = (el.getAttribute("type") || "").toLowerCase(), aria = el.getAttribute("role") || "";
    let role = "button";
    if (tag === "SELECT") role = "choice";
    else if (tag === "TEXTAREA" || el.isContentEditable || ["textbox", "searchbox"].includes(aria) || tag === "INPUT" && !/^(submit|button|reset|image|checkbox|radio|file|range|color)$/.test(type)) role = "field";
    else if (/^(checkbox|radio)$/.test(type) || ["checkbox", "radio", "switch"].includes(aria)) role = "toggle";
    else if (tag === "A" && aria !== "button" && !/\b(btn|button|cta)\b|buy|checkout/i.test(el.className?.toString() || "")) role = "link";
    const form = scope(el), it = { n, role, label: label(el) };
    it.type = tag === "INPUT" || tag === "BUTTON" ? type || (tag === "BUTTON" ? "submit" : "text") : tag.toLowerCase();
    it.auto = el.getAttribute("autocomplete") || ""; it.name = squeeze([el.name, el.id].filter(Boolean).join(" "), 80);
    it.submit = !!el.form && /^(submit|image)$/.test(el.type || "");
    if (form) {
      it.near = squeeze(form.innerText, 500); it.secretForm = [...form.querySelectorAll("input,select")].some(secretField);
      if (role === "field" && el.form) { const b = sends(el.form); it.send = b ? label(b) : "" }
    }
    if (role === "choice") it.options = [...el.options].slice(0, 40).map(o => squeeze(o.text, 50));
    it.filled = role === "toggle" ? !!el.checked || el.getAttribute("aria-checked") === "true" : role === "field" ? !!(el.value ?? el.innerText) : false;
    if (tag === "A") it.href = (el.href || "").slice(0, 300);
    it.key = [it.role, it.type, it.label, it.name, it.href].join("|");
    return it;
  }
  const wanted = "a[href],button,input:not([type=hidden]),select,textarea,summary,[role=button],[role=link],[role=textbox],[role=searchbox],[role=checkbox],[role=radio],[role=switch],[role=tab],[role=menuitem],[role=option],[contenteditable=''],[contenteditable=true],[onclick]";
  function text() {
    const out = [], skip = /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|TEXTAREA|SELECT|OPTION|SVG)$/i; let size = 0, last = null;
    const visit = node => {
      const w = document.createTreeWalker(node, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, { acceptNode: n => n.nodeType === 1 ? (skip.test(n.tagName) || n.isContentEditable ? NodeFilter.FILTER_REJECT : n.shadowRoot ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP) : NodeFilter.FILTER_ACCEPT });
      while (w.nextNode() && size < 9000) {
        const n = w.currentNode;
        if (n.nodeType === 1) { visit(n.shadowRoot); continue }
        const t = n.data.replace(/\s+/g, " "); if (!t.trim()) continue;
        const p = n.parentElement; if (!p) continue;
        const r = p.getBoundingClientRect(), s = getComputedStyle(p);
        if (r.bottom < -innerHeight * .3 || r.top > innerHeight * 1.6 || r.width < 2 || r.height < 2 || s.visibility !== "visible" || +s.opacity < .15 || parseFloat(s.fontSize) < 5) continue;
        const block = p.closest("p,li,td,th,h1,h2,h3,h4,h5,h6,div,section,article,dt,dd,figcaption") || p;
        out.push((block === last ? "" : "\n") + t); last = block; size += t.length;
      }
    };
    if (document.body) visit(document.body);
    return out.join("").replace(/ +/g, " ").trim().slice(0, 9000);
  }
  function read() {
    list = []; stamp++;
    for (const el of walk(document)) {
      if (list.length >= 80) break;
      if (!el.matches(wanted) || el.disabled || el.getAttribute("aria-hidden") === "true" || !visible(el)) continue;
      // Ein Link im Knopf oder ein Knopf im Link zählt einmal
      if (list.some(o => o !== el && o.contains(el) && /^(A|BUTTON)$/.test(o.tagName))) continue;
      list.push(el);
    }
    const guard = [...document.querySelectorAll("iframe,[class*=captcha i],[id*=captcha i]")].some(e => /recaptcha\/(api2|enterprise)\/bframe|hcaptcha|challenges\.cloudflare|arkose|funcaptcha|geetest|captcha/i.test((e.src || "") + " " + e.id + " " + (e.className?.toString() || "")) && !/anchor.*size=invisible/.test(e.src || "") && !/badge/i.test(e.className?.toString() || "") && e.offsetHeight > 40 && e.offsetWidth > 40 && getComputedStyle(e).visibility === "visible");
    return { url: location.href, title: squeeze(document.title, 160), text: text(), items: list.map((e, i) => describe(e, i + 1)), captcha: guard, more: scrollY + innerHeight < document.documentElement.scrollHeight - 40 };
  }
  // Direkt vor jeder Aktion neu beschrieben, damit die Seite nichts austauschen kann, nachdem geprüft wurde
  const look = n => { const el = list[n - 1]; return el?.isConnected && visible(el) ? describe(el, n) : null };
  function take(n, key) { const el = list[n - 1], now = look(n); if (!now || now.key !== key) return null; return el }
  const frame = () => new Promise(r => setTimeout(r, 60));
  function mark(el) {
    const r = el.getBoundingClientRect(), d = document.createElement("div");
    d.style.cssText = `all:initial;position:fixed;z-index:2147483647;pointer-events:none;left:${r.left - 4}px;top:${r.top - 4}px;width:${r.width + 8}px;height:${r.height + 8}px;border:3px solid #ffb45c;border-radius:10px;box-shadow:0 0 0 2px #000a;box-sizing:border-box`;
    document.documentElement.append(d); setTimeout(() => d.remove(), 900);
  }
  async function click(n, key) {
    const el = take(n, key); if (!el) return "weg";
    mark(el); await frame();
    if (el.tagName === "A") el.removeAttribute("target");
    el.focus?.({ preventScroll: true }); el.click(); return "ok";
  }
  async function type(n, key, value, enter) {
    const el = take(n, key); if (!el || secretField(el)) return "weg";
    mark(el); el.focus({ preventScroll: true });
    if (el.isContentEditable) { el.textContent = value; el.dispatchEvent(new InputEvent("input", { bubbles: true, data: value, inputType: "insertText" })) }
    else {
      // Den Setter des Browsers nehmen, sonst merkt React nichts davon
      const proto = el.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(proto, "value").set.call(el, value);
      el.dispatchEvent(new InputEvent("input", { bubbles: true, data: value, inputType: "insertText" })); el.dispatchEvent(new Event("change", { bubbles: true }));
    }
    if (enter) {
      await frame();
      const go = ["keydown", "keypress", "keyup"].map(k => el.dispatchEvent(new KeyboardEvent(k, { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true }))).every(Boolean);
      if (go && el.form?.isConnected) { const b = sends(el.form); b ? el.form.requestSubmit(b.type === "submit" ? b : undefined) : el.form.requestSubmit() }
      return "ok";
    }
    return el.isContentEditable || el.value === value ? "ok" : "anders";
  }
  function choose(n, key, option) {
    const el = take(n, key); if (!el || el.tagName !== "SELECT") return "weg";
    const want = squeeze(option, 80).toLowerCase(), hit = [...el.options].find(o => squeeze(o.text, 80).toLowerCase() === want) || [...el.options].find(o => want && squeeze(o.text, 80).toLowerCase().includes(want));
    if (!hit) return "fehlt";
    mark(el); el.value = hit.value; hit.selected = true;
    el.dispatchEvent(new Event("input", { bubbles: true })); el.dispatchEvent(new Event("change", { bubbles: true })); return "ok";
  }
  function scroll(down) {
    const before = scrollY; scrollBy({ top: innerHeight * .8 * (down ? 1 : -1), behavior: "instant" });
    if (scrollY !== before) return "ok";
    // Manche Seiten scrollen in einem inneren Kasten
    let el = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
    for (; el; el = up(el)) if (el.scrollHeight > el.clientHeight + 40 && /auto|scroll/.test(getComputedStyle(el).overflowY)) { const s = el.scrollTop; el.scrollTop += el.clientHeight * .8 * (down ? 1 : -1); if (el.scrollTop !== s) return "ok" }
    return "ende";
  }
  /// Ganzer Text zum Zusammenfassen
  const whole = () => ({ url: location.href, title: squeeze(document.title, 160), text: (document.querySelector("article,main") || document.body)?.innerText.replace(/[ \t]+/g, " ").replace(/\n{3,}/g, "\n\n").trim().slice(0, 40000) || "" });
  return { read, look, click, type, choose, scroll, whole };
})();
