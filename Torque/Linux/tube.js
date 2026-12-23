// Die Bildröhre: liest den Text aus xterm, zeichnet ihn einfarbig und schickt ihn durch einen Röhren-Shader.
const tube = (() => {
  const cv = document.getElementById("crt"), gl = cv.getContext("webgl2", { alpha: false, antialias: false, powerPreference: "low-power" });
  const page = document.createElement("canvas"), g = page.getContext("2d", { alpha: false });
  let W = 0, H = 0, D = 2, on = 0, goal = 0, shown = false, last = 0, dirty = true, curve = 1, tint = [1, .62, .16], hot = [1, .84, .5], calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const figure = { pose: "", text: "", at: 0, up: 0, want: 0, pics: {} };
  const mk = (t, s) => { const x = gl.createShader(t); gl.shaderSource(x, s); gl.compileShader(x); if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(x)); return x };
  const P = gl.createProgram();
  gl.attachShader(P, mk(gl.VERTEX_SHADER, `#version 300 es
out vec2 uv;void main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);gl_Position=vec4(p*2.-1.,0,1);uv=p;}`));
  gl.attachShader(P, mk(gl.FRAGMENT_SHADER, `#version 300 es
precision highp float;in vec2 uv;out vec4 o;uniform sampler2D t;uniform vec2 res;uniform vec4 k;uniform vec3 tint,hot;
void main(){vec2 s=(uv-.5)*2.;s*=1.+dot(s.yx*s.yx,vec2(.035,.018))*k.z;
float open=smoothstep(.30,.80,k.x),wide=smoothstep(.05,.30,k.x),flash=exp(-pow((k.x-.42)/.13,2.))*.9;
vec2 q=vec2(s.x/max(wide,.02),s.y/max(open,.003));vec2 tu=vec2(q.x,-q.y)*.5+.5;
float in1=smoothstep(1.,.985,abs(q.x))*smoothstep(1.,.992,abs(q.y));float e=1.3/res.x;
vec3 c=vec3(texture(t,vec2(tu.x+e,tu.y)).r,texture(t,tu).r,texture(t,vec2(tu.x-e,tu.y)).r);
float gw=0.;for(int i=-4;i<=4;i++)for(int j=-2;j<=2;j++)gw+=texture(t,tu+vec2(float(i)*5./res.x,float(j)*5./res.y)).r*exp(-float(i*i)*.10-float(j*j)*.35);gw/=11.;
float scan=.80+.20*sin(tu.y*res.y*3.14159/${"3."});float roll=1.+.05*sin(tu.y*5.-k.y*2.1);float vig=1.-dot(s,s)*.20;
vec3 a=mix(tint,hot,c.g);vec3 r=(c*a*1.45+gw*tint*.85)*scan*roll*vig+tint*vec3(.05,.036,.03)*vig;r+=hot*flash*(1.2-abs(q.y)*.4);
r+=(fract(sin(dot(uv*917.+k.y,vec2(12.9898,78.233)))*43758.5453)-.5)*.018;o=vec4(r*in1*k.w,1);}`));
  gl.linkProgram(P); gl.useProgram(P); gl.bindVertexArray(gl.createVertexArray());
  const tex = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, tex);
  for (const [a, b] of [[10240, 9729], [10241, 9729], [10242, 33071], [10243, 33071]]) gl.texParameteri(gl.TEXTURE_2D, a, b);
  const U = n => gl.getUniformLocation(P, n), uRes = U("res"), uK = U("k"), uTint = U("tint"), uHot = U("hot");

  const looks = { idle: { arm: "mug", brow: 1, lid: .55 }, key: { arm: "key", brow: 1.1, lid: .6 }, talk: { arm: "mug", mouth: "talk", brow: .6, lid: .4 }, smirk: { arm: "point", mouth: "smirk", brow: 1.3, lid: .5 }, blink: { arm: "mug", brow: 1, lid: 1 } };
  for (const k in looks) { const i = new Image(); i.onload = () => { figure.pics[k] = i; dirty = true }; i.src = "data:image/svg+xml;utf8," + encodeURIComponent(watt({ ink: "#000", pap: "#c9c9c9", mid: "#5d5d5d", halo: "#fff", ...looks[k] })) }

  const tall = () => Math.min(300, H * .42);
  function size() { D = Math.min(2, devicePixelRatio || 2); W = innerWidth; H = innerHeight; for (const c of [cv, page]) { c.width = W * D; c.height = H * D } dirty = true }
  function wrap(text, width) { const out = []; let l = ""; for (const w of text.split(/\s+/)) { if (l && g.measureText(l + " " + w).width > width) { out.push(l); l = w } else l = l ? l + " " + w : w } if (l) out.push(l); return out }
  function draw(now) {
    g.setTransform(D, 0, 0, D, 0, 0); g.globalAlpha = 1; g.fillStyle = "#000"; g.fillRect(0, 0, W, H);
    const screen = document.querySelector(".xterm-screen"); if (!screen) return;
    const b = screen.getBoundingClientRect(), cw = b.width / term.cols, ch = b.height / term.rows, buf = term.buffer.active, fs = term.options.fontSize;
    g.textBaseline = "middle"; g.font = fs + "px Dep"; g.fillStyle = "#fff";
    for (let y = 0; y < term.rows; y++) {
      const row = buf.getLine(buf.viewportY + y); if (!row) continue;
      for (let x = 0; x < term.cols; x++) {
        const c = row.getCell(x); if (!c) continue; const s = c.getChars(), px = b.left + x * cw, py = b.top + y * ch;
        const inv = c.isInverse(); if (inv) { g.globalAlpha = .9; g.fillRect(px, py, cw + .5, ch) }
        if (!s || s === " ") continue;
        g.fillStyle = inv ? "#000" : "#fff"; g.globalAlpha = c.isDim() ? .5 : c.isBold() ? 1 : .84; g.fillText(s, px, py + ch * .54); g.fillStyle = "#fff";
      }
    }
    if (buf.viewportY === buf.baseY && (calm || Math.sin(now * 7) > -.2)) { g.globalAlpha = .9; g.fillRect(b.left + buf.cursorX * cw, b.top + buf.cursorY * ch + 1, cw, ch - 2) }
    if (figure.up > .01) {
      const h = tall(), w = h * 400 / 520, t = now - figure.at, n = figure.text.length, talk = figure.text && t * 30 < n;
      const pic = figure.pics[talk ? (Math.sin(now * 17) > 0 ? "talk" : "idle") : figure.pose === "key" ? "key" : figure.text && figure.pose === "smirk" ? "smirk" : now % 4.7 < .14 ? "blink" : "idle"];
      g.globalAlpha = 1; if (pic) g.drawImage(pic, W - w - 10, H - h * figure.up, w, h);
      if (figure.text) { g.font = fs + "px Dep"; g.textBaseline = "top"; const L = wrap(figure.text, W - w - 34), lh = fs * 1.45; let k = t * 30; const y0 = H - L.length * lh - 20;
        g.fillStyle = "#fff"; L.forEach((l, i) => { g.fillText(l.slice(0, Math.max(0, Math.floor(k))), 16, y0 + i * lh); k -= l.length }) }
    }
    g.globalAlpha = 1;
    gl.bindTexture(gl.TEXTURE_2D, tex); gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, gl.RED, gl.UNSIGNED_BYTE, page);
  }
  function frame(ms) {
    if (!shown && on <= 0) { last = 0; return }
    requestAnimationFrame(frame); if (last && ms - last < 30) return;
    const dt = last ? Math.min(.05, (ms - last) / 1000) : .016, now = ms / 1000; last = ms;
    on = calm ? goal : Math.max(0, Math.min(1, on + (goal ? dt / .95 : -dt / .4)));
    const before = figure.up; figure.up += (figure.want - figure.up) * Math.min(1, dt * 7);
    if (dirty || figure.up > .01 || before > .01 || Math.floor(now * 4) !== Math.floor((now - dt) * 4)) { draw(now); dirty = false }
    gl.viewport(0, 0, cv.width, cv.height); gl.uniform2f(uRes, cv.width, cv.height); gl.uniform4f(uK, on, calm ? 0 : now % 600, curve, 1); gl.uniform3fv(uTint, tint); gl.uniform3fv(uHot, hot); gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
  addEventListener("resize", size); size(); term.onRender(() => dirty = true); term.onScroll(() => dirty = true);
  document.fonts.load("16px Dep").then(() => { term.options.fontFamily = "Dep"; machine.size(); dirty = true });
  return {
    show(v) { goal = v ? 1 : 0; const was = shown; shown = v; if (v && !was && on <= 0) requestAnimationFrame(frame) },
    // Watt kommt ins Bild. Leerer Text und keine Haltung: er geht.
    watt(pose, text) { figure.pose = pose; if (text !== figure.text) { figure.text = text; figure.at = performance.now() / 1000 } figure.want = pose ? 1 : 0; document.getElementById("t").style.bottom = (pose ? tall() + 12 : 10) + "px" },
    look(a, b, c, size) { tint = a; hot = b; curve = c; if (size && size !== term.options.fontSize) { term.options.fontSize = size; machine.size() } dirty = true }
  };
})();
machine.tube = tube;
