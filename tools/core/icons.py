"""Zeichnet die App-Symbole aus dem Kern und Watt. Aufruf: icons.py zielordner"""
import sys, pathlib, re
from playwright.sync_api import sync_playwright
root = pathlib.Path(__file__).parents[2]
src = (root / "tools/core/preview.py").read_text()
page = src.split('PAGE = """')[1].split('""" % H')[0] % (root / "Torque/Core/CoreMath.h").read_text()
page = page.replace("\\\\n", "\\n").replace("width=1560 height=1040", "width=1024 height=1024").replace("fb(520)", "fb(1024)").replace("fb(130)", "fb(256)").replace("0,0,520,520", "0,0,1024,1024")
page = re.sub(r"gl\.viewport\(i%3\*520.*?520,520\)", "gl.viewport(0,0,1024,1024)", page).replace("b.size*1.5", "b.size*3.1")
page = re.sub(r"const Z=.*?</script>", "const Z=[0,0,0,0],m=[.35,.7,1.3,.62];</script>", page, flags=re.S)
watt = (root / "Torque/Linux/watt.js").read_text()
out = pathlib.Path(sys.argv[1])
def fig(o, size, x, y): return f'<div style="position:absolute;left:{x}px;top:{y}px;width:{size}px" id=w></div><script>w.innerHTML=watt({o});w.firstChild.style.cssText="width:100%;height:auto;display:block"</script>'
with sync_playwright() as p:
    b = p.chromium.launch(args=["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"])
    g = b.new_page(viewport=dict(width=1024, height=1024)); g.on("pageerror", lambda e: print("ERR", str(e)[:800]))
    def core(name, t, heat, spark, scale):
        g.goto("about:blank"); g.set_content(page.replace(".62,0,1)", f"{scale},0,1)").replace("/.62;", f"/{scale};")); g.evaluate("a=>draw(0,[1,0,0,0],Z,[a[0],.12,1,a[1]],[.35,.7,a[2],.62])", [t, heat, spark]); g.screenshot(path=out / f"{name}.png")
    core("AppIcon", 6.3, 0, 0, 0.80)
    core("IconBlitz", float(sys.argv[2]) if len(sys.argv) > 2 else 9.35, 1, 1.5, 0.66)
    g.set_content(f'<body style="margin:0;background:#f5a03c;overflow:hidden"><script>{watt}</script>' + fig('{ink:"#170c03",pap:"#ffdcae",mid:"#c8651b",halo:"#ffdcae",arm:"mug",brow:1.1,lid:.55}', 1180, -110, 40)); g.screenshot(path=out / "IconWatt.png")
    g.set_content(f'<body style="margin:0;background:#120a02;overflow:hidden"><div style="position:absolute;inset:0;background:radial-gradient(circle at 50% 46%,#6b3a05,#1a0d02 72%)"></div><script>{watt}</script><div style="position:absolute;inset:0;filter:drop-shadow(0 0 26px #ff9a1f)">' + fig('{ink:"#1c0e02",pap:"#ffb43f",mid:"#a85a0c",halo:"#ffd27a",arm:"point",mouth:"smirk",brow:1.3,lid:.5}', 1000, 40, 70) + '</div><div style="position:absolute;inset:0;background:repeating-linear-gradient(0deg,rgba(0,0,0,.42) 0 9px,transparent 9px 22px)"></div>'); g.screenshot(path=out / "IconRoehre.png")
