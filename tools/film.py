"""Kurzer Film der Kernzustände, gerendert mit CoreMath.h. Aufruf: python3 tools/film.py aus.mp4"""
import sys, math, subprocess, base64, pathlib
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import preview as P
from playwright.sync_api import sync_playwright
W, H, FPS = 540, 1170, 30
class S:
    def __init__(s, v, k): s.v = s.t = v; s.d = 0; s.k = k
    def step(s, dt):
        x = s.v - s.t; e = math.exp(-s.k * dt); j = (s.d + s.k * x) * dt; s.d = (s.d - s.k * j) * e; s.v = s.t + (x + j) * e
ice = ((.16, .72, 1), (.62, .93, 1)); hot = ((1, .52, .14), (.62, .93, 1)); forge = ((1, .42, .10), (1, .80, .45)); polar = ((.14, .92, .62), (.72, 1, .86)); red = ((1, .16, .12), (1, .5, .3))
# Zeit, Zustand, Farben, Mitte y, Radius, Impuls
cues = [(0, 0, ice, .1, .33, 1.1), (2.6, 1, (ice[1], ice[0]), .1, .33, 0), (4.6, 2, hot, .1, .33, 0), (6.6, 3, ice, .45, .24, .2), (8.6, 0, forge, .1, .33, .5), (10.2, 4, red, .1, .33, 0), (11.6, 0, polar, .1, .33, .4)]
w = [S(float(i == 0), 4.6) for i in range(5)]; a = [S(v, 5) for v in ice[0]]; b = [S(v, 5) for v in ice[1]]; cy = S(.1, 7); r = S(.02, 6); tempo = S(1, 4); lv = S(0, 26)
burst = 0; phase = 0; st = 0; n = int(13.4 * FPS)
with sync_playwright() as p:
    br = p.chromium.launch(args=["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"]); g = br.new_page(); g.set_content(P.html.replace("cv.toDataURL('image/png')", "cv.toDataURL('image/jpeg',.95)"))
    ff = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "image2pipe", "-c:v", "mjpeg", "-r", str(FPS), "-i", "-", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "17", "-preset", "medium", "-movflags", "+faststart", sys.argv[1]], stdin=subprocess.PIPE)
    for f in range(n):
        t = f / FPS
        for c in cues:
            if f == int(c[0] * FPS):
                st = c[1]; burst = max(burst, c[5]); cy.t = c[3]; r.t = c[4]; tempo.t = {2: 2.1, 4: 1.5}.get(st, 1)
                for i in range(5): w[i].t = float(i == st)
                for i in range(3): a[i].t = c[2][0][i]; b[i].t = c[2][1][i]
        lv.t = (.35 + .3 * math.sin(t * 9) + .25 * math.sin(t * 23 + 1)) * (st in (1, 3))
        for s in [*w, *a, *b, cy, r, tempo, lv]: s.step(1 / FPS)
        burst *= math.exp(-5.5 / FPS); phase += tempo.v / FPS
        ff.stdin.write(P.frame(g, W, H, t=phase, lv=max(0, lv.v), w=[x.v for x in w[:4]], w4=w[4].v, burst=burst, center=(0, cy.v), scale=max(.004, r.v), a=[x.v for x in a], b=[x.v for x in b], n=54000, size=2.2, tilt=(.15 + .25 * math.sin(t * .8), .2 + .1 * math.sin(t * .6))))
    ff.stdin.close(); ff.wait()
