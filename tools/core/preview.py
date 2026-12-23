"""Rendert die Kernformen mit derselben Mathematik wie die App. Aufruf: preview.py ziel.png"""
import sys, pathlib
from playwright.sync_api import sync_playwright
H = (pathlib.Path(__file__).parents[2] / "Torque/Core/CoreMath.h").read_text()
PAGE = """<body style="margin:0;background:#000"><canvas id=c width=1560 height=1040></canvas><script>
const E=`%s`,gl=c.getContext('webgl2',{preserveDrawingBuffer:true,antialias:false});gl.getExtension('EXT_color_buffer_float');gl.getExtension('OES_texture_float_linear');gl.getExtension('EXT_float_blend');
const HD='#version 300 es\\nprecision highp float;precision highp int;\\n',sh=(t,s)=>{const x=gl.createShader(t);gl.shaderSource(x,s);gl.compileShader(x);if(!gl.getShaderParameter(x,gl.COMPILE_STATUS))throw gl.getShaderInfoLog(x);return x},pr=(v,f)=>{const p=gl.createProgram();gl.attachShader(p,sh(35633,v));gl.attachShader(p,sh(35632,f));gl.linkProgram(p);if(!gl.getProgramParameter(p,35714))throw gl.getProgramInfoLog(p);return p};
const NV=240,NS=900,Q='out vec2 uv;void main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);gl_Position=vec4(p*2.-1.,0,1);uv=p;}';
const P=pr(HD+E+`uniform vec4 w0,w1,live,more;uniform float infl;out vec3 col;void main(){float id=float(gl_VertexID),k=float(gl_VertexID/240),v=(float(gl_VertexID%%240)+h3(id*.013))/240.;
float ev=0.;vec2 es[3]=vec2[3](vec2(9,10),vec2(13.5,15),vec2(18,19.5));for(int i=0;i<3;i++)ev=max(ev,smoothstep(es[i].x/24.-.004,es[i].x/24.+.004,v)*(1.-smoothstep(es[i].y/24.-.004,es[i].y/24.+.004,v)));
Bead b=bead(id,k,v,w0,w1,live,more,vec3(live.x*.25,0.,infl),ev,vec3(1.,.42,.07),vec3(1.,.70,.32),vec3(.74,.88,1.));float z=1./(3.1-b.p.z);gl_Position=vec4(b.p.xy*z*3.1*.62,0,1);gl_PointSize=clamp(b.size*1.5,1.,24.);col=b.c;}`,HD+'in vec3 col;out vec4 o;void main(){float d=length(gl_PointCoord-.5)*2.,a=clamp(1.-d*d,0.,1.);o=vec4(col*a*a,1);}');
const B=pr(HD+Q,HD+'in vec2 uv;out vec4 o;uniform sampler2D t;uniform vec2 d;void main(){vec3 c=vec3(0);float w=0.;for(int i=-9;i<=9;i++){float g=exp(-float(i*i)/28.);vec3 x=texture(t,uv+d*float(i)).rgb;c+=x*min(1.,8./max(x.r,max(x.g,x.b)+1e-3))*g;w+=g;}o=vec4(c/w,1);}');
const C=pr(HD+E+Q,HD+E+'in vec2 uv;out vec4 o;uniform sampler2D a,b;uniform vec4 w0,live;void main(){vec2 d=(uv*2.-1.)/.62;vec3 c=texture(a,uv).rgb+texture(b,uv).rgb*1.1;c+=vec3(1.,.36,.05)*ember(d,live.x)*w0.x*.42*(.62+live.w*.5+live.y*.9);o=vec4(expose(c*1.15),1);}');
const fb=s=>{const t=gl.createTexture();gl.bindTexture(3553,t);gl.texImage2D(3553,0,gl.RGBA16F,s,s,0,gl.RGBA,gl.HALF_FLOAT,null);for(const k of[10240,10241])gl.texParameteri(3553,k,9729);for(const k of[10242,10243])gl.texParameteri(3553,k,33071);const f=gl.createFramebuffer();gl.bindFramebuffer(36160,f);gl.framebufferTexture2D(36160,36064,3553,t,0);return{t,f,s}},S=fb(520),X=fb(130),Y=fb(130);gl.bindVertexArray(gl.createVertexArray());
const u=(p,o)=>{gl.useProgram(p);for(const k in o)gl.uniform4fv(gl.getUniformLocation(p,k),o[k])};
function draw(i,w0,w1,live,more){const o={w0,w1,live,more};gl.bindFramebuffer(36160,S.f);gl.viewport(0,0,520,520);gl.clearColor(0,0,0,1);gl.clear(16384);gl.enable(3042);gl.blendFunc(1,1);u(P,o);gl.uniform1f(gl.getUniformLocation(P,'infl'),window.FLOW||0);gl.drawArrays(0,0,NV*NS);gl.disable(3042);
for(const[a,b,x,y]of[[S,X,1,0],[X,Y,0,1]]){gl.bindFramebuffer(36160,b.f);gl.viewport(0,0,b.s,b.s);gl.useProgram(B);gl.bindTexture(3553,a.t);gl.uniform2f(gl.getUniformLocation(B,'d'),x/b.s,y/b.s);gl.drawArrays(4,0,3)}
gl.bindFramebuffer(36160,null);gl.viewport(i%%3*520,520-(i/3|0)*520,520,520);u(C,o);[S,Y].forEach((f,n)=>{gl.activeTexture(33984+n);gl.bindTexture(3553,f.t);gl.uniform1i(gl.getUniformLocation(C,'ab'[n]),n)});gl.activeTexture(33984);gl.drawArrays(4,0,3)}
const Z=[0,0,0,0],m=[.35,.7,1,.42];
draw(0,[1,0,0,0],Z,[6.3,0,1,0],m);window.FLOW=1;draw(1,[1,0,0,0],Z,[9.1,0,1,0],m);window.FLOW=0;draw(2,[0,0,0,1],Z,[4,0,1,0],m);draw(3,Z,[1,0,0,0],[4,0,1,0],m);draw(4,Z,[0,1,0,0],[4,.6,1,0],m);draw(5,Z,[0,0,1,0],[4,0,1,0],m);
</script>""" % H
with sync_playwright() as p:
    b = p.chromium.launch(args=["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"])
    g = b.new_page(viewport=dict(width=1560, height=1040))
    g.on("pageerror", lambda e: print("ERR", str(e)[:1500])); g.on("console", lambda m: print(m.text[:500]))
    g.set_content(PAGE); g.screenshot(path=sys.argv[1])
