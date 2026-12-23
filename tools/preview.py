"""Rendert den Partikelkern mit derselben Mathematik wie die App (CoreMath.h) im Browser.
Aufruf: python3 tools/preview.py ausgabe.png"""
import sys, pathlib, json
from playwright.sync_api import sync_playwright
root = pathlib.Path(__file__).resolve().parent.parent
math = (root / "Torque/Core/CoreMath.h").read_text()
html = """<body style="margin:0;background:#000"><script>
const MATH=%s;
function run(o){
 const W=o.W,H=o.H,cv=document.createElement('canvas');cv.width=W;cv.height=H;
 const gl=cv.getContext('webgl2',{preserveDrawingBuffer:true});gl.getExtension('EXT_color_buffer_float');gl.getExtension('OES_texture_float_linear');
 const sh=(t,s)=>{const x=gl.createShader(t);gl.shaderSource(x,s);gl.compileShader(x);if(!gl.getShaderParameter(x,gl.COMPILE_STATUS))throw gl.getShaderInfoLog(x);return x};
 const pr=(v,f)=>{const p=gl.createProgram();gl.attachShader(p,sh(gl.VERTEX_SHADER,v));gl.attachShader(p,sh(gl.FRAGMENT_SHADER,f));gl.linkProgram(p);if(!gl.getProgramParameter(p,gl.LINK_STATUS))throw gl.getProgramInfoLog(p);return p};
 const hd='#version 300 es\\nprecision highp float;precision highp int;\\n'+MATH+'\\nuniform vec4 time,weights,place,tilt,colorA,colorB;';
 const P=pr(hd+`out vec3 col;void main(){float id=float(gl_VertexID);vec3 p=particle(id,tilt.w,time.x,time.y,weights,tilt.z,time.w);p=rotY(p,tilt.x);p=rotX(p,tilt.y);float z=1./(2.6-p.z);vec2 q=p.xy*z*2.6*place.z;gl_Position=vec4(place.x+q.x/time.z,place.y+q.y,0,1);float depth=smoothstep(-1.1,1.1,p.z);float sp=sparkle(id,time.x);gl_PointSize=max(1.,place.w*(.55+depth*.95)*(sp>1.6?1.7:1.));float r=length(p);col=mix(colorA.rgb,colorB.rgb,smoothstep(.55,1.15,r))*sp*(.16+.84*depth)*colorA.w/(1.+time.w*1.5);}`,
  hd+`in vec3 col;out vec4 o;void main(){float d=length(gl_PointCoord-.5)*2.;float a=clamp(1.-d,0.,1.);o=vec4(col*a*a,1);}`);
 const Q=`#version 300 es\\nout vec2 uv;void main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);gl_Position=vec4(p*2.-1.,0,1);uv=p;}`;
 const B=pr(Q,`#version 300 es\\nprecision highp float;in vec2 uv;out vec4 o;uniform sampler2D t;uniform vec2 d;void main(){vec3 c=vec3(0);float w=0.;for(int i=-16;i<=16;i++){float g=exp(-float(i*i)/90.);c+=texture(t,uv+d*float(i)).rgb*g;w+=g;}o=vec4(c/w,1);}`);
 const C=pr(Q,hd+`in vec2 uv;out vec4 o;uniform sampler2D a,b;void main(){vec2 n=uv*2.-1.;vec2 d=(n-place.xy)*vec2(time.z,1)/place.z;vec2 ca=d*.0007*(1.+time.w*6.);vec3 c=vec3(texture(a,uv+ca).r,texture(a,uv).g,texture(a,uv-ca).b);c+=texture(b,uv).rgb*1.25;c+=colorA.rgb*(haze(d)+slit(d,time.y))*colorA.w;c=1.-exp(-c*1.15);o=vec4(c,1);}`);
 const fb=(w,h)=>{const t=gl.createTexture();gl.bindTexture(gl.TEXTURE_2D,t);gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA16F,w,h,0,gl.RGBA,gl.HALF_FLOAT,null);for(const k of [gl.TEXTURE_MIN_FILTER,gl.TEXTURE_MAG_FILTER])gl.texParameteri(gl.TEXTURE_2D,k,gl.LINEAR);for(const k of [gl.TEXTURE_WRAP_S,gl.TEXTURE_WRAP_T])gl.texParameteri(gl.TEXTURE_2D,k,gl.CLAMP_TO_EDGE);const f=gl.createFramebuffer();gl.bindFramebuffer(gl.FRAMEBUFFER,f);gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_2D,t,0);return{t,f,w,h}};
 const S=fb(W,H),X=fb(W>>2,H>>2),Y=fb(W>>2,H>>2);
 const set=p=>{gl.useProgram(p);for(const k in o.u)gl.uniform4fv(gl.getUniformLocation(p,k),o.u[k])};
 gl.bindVertexArray(gl.createVertexArray());
 gl.bindFramebuffer(gl.FRAMEBUFFER,S.f);gl.viewport(0,0,W,H);gl.clearColor(0,0,0,1);gl.clear(gl.COLOR_BUFFER_BIT);gl.enable(gl.BLEND);gl.blendFunc(gl.ONE,gl.ONE);set(P);gl.drawArrays(gl.POINTS,0,o.u.tilt[3]);gl.disable(gl.BLEND);
 const bl=(a,b,x,y)=>{gl.bindFramebuffer(gl.FRAMEBUFFER,b.f);gl.viewport(0,0,b.w,b.h);gl.useProgram(B);gl.bindTexture(gl.TEXTURE_2D,a.t);gl.uniform2f(gl.getUniformLocation(B,'d'),x/b.w,y/b.h);gl.drawArrays(gl.TRIANGLES,0,3)};
 bl(S,X,1,0);bl(X,Y,0,1);
 gl.bindFramebuffer(gl.FRAMEBUFFER,null);gl.viewport(0,0,W,H);set(C);gl.activeTexture(gl.TEXTURE0);gl.bindTexture(gl.TEXTURE_2D,S.t);gl.activeTexture(gl.TEXTURE1);gl.bindTexture(gl.TEXTURE_2D,Y.t);gl.uniform1i(gl.getUniformLocation(C,'a'),0);gl.uniform1i(gl.getUniformLocation(C,'b'),1);gl.drawArrays(gl.TRIANGLES,0,3);
 return cv.toDataURL('image/png');
}</script>""" % json.dumps(math)

def frame(page, W, H, t=3.0, lv=0.0, w=(1, 0, 0, 0), w4=0.0, burst=0.0, center=(0, 0), scale=0.8, a=(.16, .72, 1), b=(.62, .93, 1), n=42000, tilt=(.15, .2), size=3.2):
    u = dict(time=[t, lv, W / H, burst], weights=list(w), place=[*center, scale, size], tilt=[*tilt, w4, n], colorA=[*a, .62], colorB=[*b, 0])
    import base64
    return base64.b64decode(page.evaluate("o=>run(o)", dict(W=W, H=H, u=u)).split(",")[1])

if __name__ == "__main__":
    from PIL import Image
    import io
    with sync_playwright() as p:
        b = p.chromium.launch(args=["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"])
        g = b.new_page(); g.set_content(html)
        S = 640
        forge = dict(a=(1, .42, .10), b=(1, .80, .45)); red = dict(a=(1, .16, .12), b=(1, .5, .3))
        shots = [dict(), dict(w=(0, 1, 0, 0), lv=.7), dict(w=(0, 0, 1, 0), **forge), dict(w=(0, 0, 0, 1), lv=.6), dict(w=(.35, 0, .65, 0)), dict(w=(0, 0, 0, 0), w4=1, **red)]
        sheet = Image.new("RGB", (S * 3, S * 2))
        for i, k in enumerate(shots):
            sheet.paste(Image.open(io.BytesIO(frame(g, S, S, **k))).convert("RGB"), (i % 3 * S, i // 3 * S))
        sheet.save(sys.argv[1])
