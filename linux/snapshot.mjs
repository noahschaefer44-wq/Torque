// Startet das gebaute Linux einmal und friert es ein. Aufruf: node snapshot.mjs <Ordner mit kernel.bin, initrd.gz, BIOS> <libv86.mjs> <v86.wasm> <ziel>
import fs from "fs"; import path from "path"; import { pathToFileURL } from "url";
const [dir, lib, wasm, target] = process.argv.slice(2);
const { V86 } = await import(pathToFileURL(path.resolve(lib)));
const ab = f => { const b = fs.readFileSync(path.join(dir, f)); return { buffer: b.buffer.slice(b.byteOffset, b.byteOffset + b.length) } };
const vm = new V86({
  wasm_path: wasm, memory_size: 384 << 20, vga_memory_size: 2 << 20, bios: ab("seabios.bin"), vga_bios: ab("vgabios.bin"), bzimage: ab("kernel.bin"), initrd: ab("initrd.gz"),
  cmdline: "console=ttyS0 tsc=reliable mitigations=off random.trust_cpu=on quiet", filesystem: {}, uart1: true, net_device: { type: "virtio", relay_url: "fetch" },
  autostart: true, disable_keyboard: true, disable_mouse: true, disable_speaker: true
});
let shell = "", agent = "";
vm.add_listener("serial0-output-byte", b => shell += String.fromCharCode(b)); vm.add_listener("serial1-output-byte", b => agent += String.fromCharCode(b));
const until = async (f, s) => { const t = Date.now(); while (!f()) { if (Date.now() - t > s * 1000) { console.error("Zeit abgelaufen", shell.slice(-800)); process.exit(1) } await new Promise(r => setTimeout(r, 100)) } };
const send = s => vm.serial_send_bytes(1, new TextEncoder().encode(s));
await until(() => shell.includes("TORQUE-BEREIT") && shell.includes("$ "), 240);
// Python einmal laden, dann Zwischenspeicher leeren: startet später schnell und bleibt klein
send(`N 1\nD 1 ${Buffer.from("python3 -c 'import json,csv,re,math,datetime' ; sync; echo 3 > /proc/sys/vm/drop_caches").toString("base64")}\nR 1\n`);
await until(() => /O 1 \d+/.test(agent), 60);
await new Promise(r => setTimeout(r, 1500));
fs.writeFileSync(target, Buffer.from(await vm.save_state()));
process.exit(0);
