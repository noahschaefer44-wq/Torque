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
const quote = s => "'" + s.replace(/'/g, `'\\''`) + "'";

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
      out.push(b);
      if (!flushing) { flushing = true; setTimeout(() => { flushing = false; term.write(Uint8Array.from(out)); out = [] }, 12) }
    });
    vm.add_listener("serial1-output-byte", b => {
      if (b === 10) { this.answer(line.trim()); line = "" } else line += String.fromCharCode(b);
    });
    await new Promise(r => vm.add_listener("emulator-ready", r));
    ready = true;
    send1(`T ${Math.floor(Date.now() / 1000)}\nG 0\n`);
    await this.put(files);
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
  /// Skript der KI, läuft neben der Shell des Nutzers
  async run(tag, script) {
    try { const r = await agent(script); post({ kind: "done", tag, code: r.code, text: r.text }) }
    catch (e) { post({ kind: "done", tag, code: 124, text: String(e.message) }) }
    this.save();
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
  print(text) { term.write(text.replace(/\x1b/g, "").replace(/\r?\n/g, "\r\n")) },
  tint(color) { term.options.theme = { ...term.options.theme, cursor: color } },
  pause() { vm?.stop() },
  async resume() { if (!vm) return; await vm.run(); send1(`T ${Math.floor(Date.now() / 1000)}\n`) }
};
let resizing; new ResizeObserver(() => { clearTimeout(resizing); resizing = setTimeout(() => machine.size(), 150) }).observe(document.getElementById("t"));
term.write("Linux startet"); post({ kind: "page" });
