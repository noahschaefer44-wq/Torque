// Verbindet Emulator, Terminal und App. Kanal 0 ist die Shell des Nutzers, Kanal 1 der Agent für die KI.
const post = m => { const h = window.webkit?.messageHandlers?.linux; h ? h.postMessage(m) : window.onTorque?.(m) };
const term = new Terminal({ fontFamily: "Dep, ui-monospace, monospace", fontSize: 14.667, lineHeight: 1.25, cursorBlink: false, scrollback: 3000, allowTransparency: true, theme: { background: "#00000000", foreground: "#e8eaed", cursor: "#58c8ff", selectionBackground: "#ffffff33" } });
const fit = new FitAddon.FitAddon(); term.loadAddon(fit); term.open(document.getElementById("t")); fit.fit();
const enc = new TextEncoder(), utf8 = new TextDecoder("utf-8");
const b64 = bytes => { let s = ""; for (let i = 0; i < bytes.length; i += 32768) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768)); return btoa(s) };
const unb64 = s => Uint8Array.from(atob(s), c => c.charCodeAt(0));
let vm, ready = false, seq = 1, line = "", out = [], flushing = false; const waiting = new Map();

const send0 = text => vm?.serial_send_bytes(0, enc.encode(text));
const send1 = text => vm.serial_send_bytes(1, enc.encode(text));
term.onData(send0);

function agent(script, seconds = 130) {
  return new Promise((done, fail) => {
    const id = seq++, data = b64(enc.encode(script));
    const timer = setTimeout(() => { waiting.delete(id); fail(new Error("Zeit abgelaufen")) }, seconds * 1000);
    waiting.set(id, r => { clearTimeout(timer); done(r) });
    let text = `N ${id}\n`;
    for (let i = 0; i < data.length; i += 900) text += `D ${id} ${data.slice(i, i + 900)}\n`;
    send1(text + `R ${id}\n`);
  });
}
// Helfer im Gast. „los“ startet eine Datei in der Shell des Nutzers und meldet Anfang und Ende über eine Steuerfolge, die xterm nicht zeigt.
const tools = {
  los: `#!/bin/bash
id=$(cat /tmp/los.id 2>/dev/null); rm -f /tmp/los.id
if [ -n "$id" ] || { [ ! -e "$1" ] && [ -e "/ablage/$1" ]; }; then cd /ablage; fi
if [ -n "$id" ]; then case "$1" in */*) cd "\${1%/*}"; set -- "\${1##*/}" "\${@:2}" ;; esac; fi
[ $# -gt 0 ] || { echo "los datei.py startet ein Programm aus /ablage"; exit 1; }
export PYTHONDONTWRITEBYTECODE=1
trap : INT
printf '\\e]777;a;%s\\a' "$id"
case "$1" in
  +*) apk add -U "\${@#+}" ;;
  *.py) python3 "$@" ;;
  *) bash "$@" ;;
esac
c=$?
printf '\\e]777;e;%s;%s\\a' "$id" "$c"
exit $c
`,
  // Prüft ohne Ausführen: Syntax, fehlende Module, liest es Eingaben? Ohne Importe, weil jeder im Emulator Zeit kostet.
  "torque-pruefen": `#!/usr/bin/python3
import sys
f = sys.argv[1]
try:
    s = open(f, encoding="utf-8").read(); t = compile(s, f, "exec", 1024); compile(s, f, "exec")
except (SyntaxError, ValueError) as e:
    print("syntax", getattr(e, "lineno", 0) or 0, getattr(e, "msg", None) or e, sep="\\t"); sys.exit(0)
print("zeilen", s.count("\\n") + 1, sep="\\t")
names, stack, reads = {}, [(t, False)], False
while stack:
    n, soft = stack.pop(); k = type(n).__name__
    if k == "Import":
        for a in n.names: names[a.name.split(".")[0]] = names.get(a.name.split(".")[0], True) and soft
    elif k == "ImportFrom" and not n.level: names[n.module.split(".")[0]] = names.get(n.module.split(".")[0], True) and soft
    elif k == "Name" and n.id == "input" or k == "Attribute" and n.attr == "stdin": reads = True
    soft = soft or k == "Try" and bool(n.handlers)
    for x in getattr(n, "_fields", ()):
        v = getattr(n, x, None)
        for c in v if isinstance(v, list) else [v]:
            if hasattr(c, "_fields"): stack.append((c, soft))
if reads: print("eingabe")
where = [f.rpartition("/")[0] or "."] + sys.path[1:]
for m, soft in names.items():
    if soft or m in sys.builtin_module_names: continue
    if m in ("tkinter", "turtle") or not any(getattr(p, "find_spec", None) and p.find_spec(m, where) for p in sys.meta_path): print("fehlt", m, sep="\\t")
`
};
const quote = s => "'" + s.replace(/'/g, `'\\''`) + "'";

// Vordergrund der Shell: g ist die Gruppe der Shell selbst, t die Gruppe, der das Terminal gerade gehört.
const front = `read -r _ _ _ _ g _ _ t _ < /proc/$(pgrep -o -f 'bash --login')/stat`;
const plain = s => s.replace(/\x1b\][^\x07]*\x07/g, "").replace(/\x1b\[[0-?]*[ -\/]*[@-~]/g, "").replace(/\x1b./g, "").replace(/\r+\n/g, "\n").replace(/[^\n]*\r/g, "").replace(/[^\n]\x08/g, "").replace(/[\x00-\x08\x0b-\x1f]/g, "");
let job = null;

const machine = {
  async boot({ files = [], net = "" } = {}) {
    vm = new V86({
      wasm_path: "v86.wasm", memory_size: 384 << 20, vga_memory_size: 2 << 20,
      bios: { url: "seabios.bin" }, vga_bios: { url: "vgabios.bin" },
      initial_state: { url: "state.bin.zst" }, filesystem: {}, uart1: true,
      net_device: { type: "virtio", relay_url: "fetch", cors_proxy: net || undefined },
      autostart: true, disable_keyboard: true, disable_mouse: true, disable_speaker: true
    });
    vm.add_listener("serial0-output-byte", b => {
      out.push(b); if (job) job.raw.push(b);
      if (!flushing) { flushing = true; setTimeout(() => { flushing = false; term.write(Uint8Array.from(out)); out = []; if (job) this.watch() }, 12) }
    });
    vm.add_listener("serial1-output-byte", b => {
      if (b === 10) { this.answer(line.trim()); line = "" } else line += String.fromCharCode(b);
    });
    await new Promise(r => vm.add_listener("emulator-ready", r));
    ready = true;
    send1(`T ${Math.floor(Date.now() / 1000)}\nG 0\n`);
    await this.put(files);
    await agent(Object.entries(tools).map(([n, t]) => `echo ${b64(enc.encode(t))} | base64 -d > /usr/local/bin/${n}; chmod 755 /usr/local/bin/${n}`).join("\n"));
    this.size();
    await this.save(true);   // nur merken, die Dateien liegen ja schon auf dem iPhone
    send0("\f");
    post({ kind: "ready" });
  },
  answer(l) {
    const m = l.match(/^O (\d+) (\d+) ?(.*)$/); if (!m) return;
    const f = waiting.get(+m[1]); waiting.delete(+m[1]);
    f?.({ code: +m[2], text: utf8.decode(unb64(m[3])) });
  },
  async put(files) {
    if (!files.length) return;
    const dirs = [...new Set(files.map(f => f.path.split("/").slice(0, -1).join("/")).filter(Boolean))];
    if (dirs.length) await agent("mkdir -p " + dirs.map(quote).join(" "));
    for (const f of files) await vm.create_file(f.path, unb64(f.data));
  },
  /// Legt eine Datei ab. Erst daneben, dann umbenannt, damit nie eine halbe liegen bleibt.
  async store(path, text) {
    const to = quote("/ablage/" + path), part = quote("/ablage/" + path + ".teil");
    const r = await agent(`mkdir -p "$(dirname ${to})" && base64 -d > ${part} <<'E' && mv -f ${part} ${to}\n${b64(enc.encode(text)).replace(/.{76}/g, "$&\n")}\nE`);
    if (r.code) throw new Error(r.text || "Ablegen ging nicht");
    this.save();
  },
  /// Kurzer Auftrag ohne Abgleich der Dateien
  async ask(tag, script) {
    try { const r = await agent(script, 60); post({ kind: "done", tag, code: r.code, text: r.text }) }
    catch (e) { post({ kind: "done", tag, code: 124, text: String(e.message) }) }
  },
  /// Startet in der sichtbaren Shell, der Nutzer kann also tippen. `what` ist eine Datei in /ablage oder +paket.
  async launch(tag, what) {
    const fail = (code, text) => { if (job?.tag === tag) job = null; post({ kind: "done", tag, code, text, refused: true }) };
    for (let i = 0; job?.stop && i < 60; i++) await new Promise(r => setTimeout(r, 100));   // das vorige Programm endet gerade
    if (job) return post({ kind: "done", tag, code: 125, refused: true, text: "Es läuft noch ein Programm." });
    job = { tag, raw: [], started: false, waits: false, quiet: 0, stop: false }; const mine = job;
    try {
      const r = await agent(`${front}\nif [ "$g" = "$t" ]; then echo ${tag} > /tmp/los.id; else cat /proc/$t/comm; exit 9; fi`, 30);
      if (job !== mine) return;
      if (mine.stop) { job = null; return post({ kind: "done", tag, code: 130, text: "" }) }
      if (r.code) return fail(126, `Im Terminal läuft noch „${r.text.trim()}“. Beende das zuerst.`);
      mine.raw = []; term.scrollToBottom();
      send0("\x05\x15los " + what.map(w => /^[\w.+\/-]+$/.test(w) ? w : quote(w)).join(" ") + "\n");
      setTimeout(() => { if (job === mine && !mine.started) fail(127, "Das Terminal antwortet nicht.") }, 25000);
    } catch (e) { fail(124, String(e.message)) }
  },
  /// Sucht in der Ausgabe nach Anfang und Ende und merkt, wenn das Programm auf Eingabe wartet.
  watch() {
    const j = job; if (!j) return; clearTimeout(j.quiet);
    let text = utf8.decode(Uint8Array.from(j.raw));
    if (!j.started) {
      const a = `\x1b]777;a;${j.tag}\x07`, i = text.indexOf(a); if (i < 0) return;
      j.started = true; text = text.slice(i + a.length); j.raw = [...enc.encode(text)];
      post({ kind: "run", tag: j.tag, waits: false });
      if (j.stop) { j.stop = false; this.stop() }
    }
    const m = text.match(/\x1b\]777;e;([^;\x07]*);(\d+)\x07/);
    if (m && m[1] === j.tag) { job = null; clearInterval(j.kill); post({ kind: "done", tag: j.tag, code: j.stop ? 130 : +m[2], text: plain(text.slice(0, m.index)) }); this.save(); return }
    if (j.raw.length > 80000) j.raw = j.raw.slice(-40000);
    if (j.waits) { j.waits = false; post({ kind: "run", tag: j.tag, waits: false }) }
    j.quiet = setTimeout(() => this.waits(j), 500);
  },
  async waits(j) {
    if (job !== j || j.waits) return;
    const r = await agent(`${front}\nfor c in $(cat /proc/$t/task/$t/children); do cat /proc/$c/wchan; echo; done`, 30).catch(() => null);
    if (job !== j || !r) return;
    if (/wait_woken|n_tty_read|do_select|poll/.test(r.text)) { j.waits = true; post({ kind: "run", tag: j.tag, waits: true, text: plain(utf8.decode(Uint8Array.from(j.raw))).split("\n").pop() }) }
    else j.quiet = setTimeout(() => this.waits(j), 1500);
  },
  /// Erst höflich, dann mit Nachdruck. Trifft nur das Programm, die Shell bleibt.
  stop() {
    const j = job; if (!j || j.stop) return; j.stop = true; if (!j.started) return;
    send0("\x03"); let n = 0;
    j.kill = setInterval(() => { if (job !== j) return clearInterval(j.kill); agent(`${front}\n[ "$g" = "$t" ] || for c in $(cat /proc/$t/task/$t/children); do kill -${n++ ? 9 : 15} $c; done`, 20).catch(() => { }) }, 1500);
  },
  /// Geänderte Dateien aus /ablage an die App geben
  known: new Map(), saving: false,
  async save(only = false) {
    if (!ready || this.saving) return; this.saving = true;
    try {
      const seen = new Set();
      // Der Agent liefert höchstens 20.000 Bytes, deshalb seitenweise. Die letzte Zeile kann abgeschnitten sein.
      for (let from = 1; from < 5000;) {
        const r = await agent(`cd /ablage && find . -type f -size -20480k ! -name '.*' -exec stat -c '%Y:%s:%n' {} + | tail -n +${from}`, 60);
        const lines = r.text.split("\n").slice(0, -1); if (!lines.length) break;
        from += lines.length;
        for (const l of lines) {
          const m = l.match(/^(\d+):(\d+):\.\/(.*)$/); if (!m) continue;
          seen.add(m[3]); const stamp = m[1] + ":" + m[2];
          if (this.known.get(m[3]) === stamp) continue;
          try {
            if (!only) post({ kind: "files", changed: [{ path: m[3], data: b64(new Uint8Array(await vm.read_file(m[3]))) }], gone: [] });
            this.known.set(m[3], stamp);
          } catch (e) { }
        }
      }
      // Gelöscht gilt nur, was der Gast bei eingehängter Ablage ausdrücklich nicht mehr findet. Zu groß oder nicht gelistet zählt nicht.
      const lost = [...this.known.keys()].filter(k => !seen.has(k)).slice(0, 200); if (!lost.length) return;
      const r = await agent("cd /ablage && grep -q ' /ablage 9p ' /proc/mounts || exit 1\n" + lost.map((p, i) => `[ -e ${quote("./" + p)} ] || echo ${i}`).join("\n") + "\nexit 0", 30);
      if (r.code !== 0) return;
      const gone = r.text.split("\n").filter(Boolean).map(i => lost[+i]).filter(Boolean); gone.forEach(k => this.known.delete(k));
      if (gone.length) post({ kind: "files", changed: [], gone });
    } catch (e) { } finally { this.saving = false }
  },
  size() { fit.fit(); if (ready) agent(`stty -F /dev/ttyS0 cols ${term.cols} rows ${term.rows}`).catch(() => { }) },
  type(text) { send0(text) },
  tint(color) { term.options.theme = { ...term.options.theme, cursor: color } },
  pause() { vm?.stop() },
  async resume() { if (!vm) return; await vm.run(); send1(`T ${Math.floor(Date.now() / 1000)}\n`) }
};
let resizing; new ResizeObserver(() => { clearTimeout(resizing); resizing = setTimeout(() => machine.size(), 150) }).observe(document.getElementById("t"));
term.write("Linux startet"); post({ kind: "page" });
