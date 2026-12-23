// Brücke eines Minis. Es sieht nur seinen eigenen kleinen Speicher, sonst nichts von Torque und kein Netz.
(() => {
  const h = window.webkit?.messageHandlers?.mini, post = h ? h.postMessage.bind(h) : m => window.__miniTest?.(m);
  const data = Object.assign(Object.create(null), window.__miniData); delete window.__miniData;
  const put = (k, s) => { k = String(k); s === null ? delete data[k] : data[k] = s; post({ kind: "store", key: k, value: s }) };
  const api = Object.freeze({
    save(k, v) { const s = JSON.stringify(v); put(k, s === undefined ? null : s) },
    load(k, other = null) { const s = data[String(k)]; if (s === undefined) return other; try { return JSON.parse(s) } catch { return s } },
    remove(k) { put(k, null) },
    tap() { post({ kind: "tap" }) }
  });
  Object.defineProperty(window, "mini", { value: api });
  // Viele Vorlagen benutzen localStorage. Hier landet es im selben Speicher.
  const store = { getItem: k => data[String(k)] ?? null, setItem: (k, v) => put(k, String(v)), removeItem: k => put(k, null), clear: () => Object.keys(data).forEach(k => put(k, null)), key: i => Object.keys(data)[i] ?? null, get length() { return Object.keys(data).length } };
  for (const n of ["localStorage", "sessionStorage"]) try { Object.defineProperty(window, n, { value: store }) } catch { }
  // Diese Wege kennt die Inhaltsregel nicht oder nur teilweise
  for (const n of ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel", "WebTransport", "open"]) try { Object.defineProperty(window, n, { value: undefined, writable: false, configurable: false }) } catch { }
  for (const n of ["geolocation", "mediaDevices", "sendBeacon", "share", "clipboard"]) try { Object.defineProperty(navigator, n, { value: undefined, configurable: false }) } catch { }
  let sent = 0; const tell = (text, line) => { if (sent++ < 10) post({ kind: "error", text: String(text).slice(0, 400), line: line || 0 }) };
  addEventListener("error", e => tell(e.message || "Unbekannter Fehler", e.lineno), true);
  addEventListener("unhandledrejection", e => tell(e.reason?.message || e.reason || "Unbekannter Fehler"));
  addEventListener("securitypolicyviolation", e => tell("Gesperrt: " + e.violatedDirective));
  const old = console.error; console.error = (...a) => { tell(a.map(x => x?.message || String(x)).join(" ")); old.apply(console, a) };
  addEventListener("DOMContentLoaded", () => setTimeout(() => post({ kind: "ready", empty: !document.body || !document.body.innerText.trim() && !document.body.querySelector("canvas,svg,input,button") }), 250));
})();
