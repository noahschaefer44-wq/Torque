"""Erzeugt die fünf Töne der App. Aufruf: python3 tools/sounds.py"""
import wave, pathlib, numpy as np
SR = 44100; out = pathlib.Path(__file__).resolve().parent.parent / "Torque/Sounds"; out.mkdir(exist_ok=True)
def env(n, a, d): t = np.arange(n) / SR; return np.minimum(1, t / a) * np.exp(-t / d)
def tone(f0, f1, dur, a=.004, d=.12, h=(1, .3, .12)):
    n = int(SR * dur); f = f0 * (f1 / f0) ** (np.arange(n) / n); ph = 2 * np.pi * np.cumsum(f) / SR
    return sum(k * np.sin(ph * (i + 1)) for i, k in enumerate(h)) * env(n, a, d)
def air(dur, d, lo): 
    n = int(SR * dur); x = np.random.default_rng(3).normal(size=n); y = np.zeros(n); s = 0.
    for i in range(n): s += lo * (x[i] - s); y[i] = s
    return y * env(n, .02, d)
def mix(*parts):
    n = max(int(o * SR) + len(p) for o, p in parts); y = np.zeros(n)
    for o, p in parts: i = int(o * SR); y[i:i + len(p)] += p
    return y / np.abs(y).max() * .7
cues = dict(
    boot=mix((0, tone(55, 110, 1.6, .25, .7, (1, .5, .25))), (.12, 2.5 * air(1.3, .35, .08)), (.45, .35 * tone(660, 660, .9, .01, .3)), (.6, .3 * tone(990, 990, .8, .01, .28))),
    shift=mix((0, tone(420, 180, .16, .003, .05)), (0, 1.5 * air(.18, .05, .2))),
    open=mix((0, tone(520, 780, .14, .004, .06))),
    done=mix((0, tone(587, 587, .35, .004, .12)), (.09, tone(880, 880, .5, .004, .17))),
    warn=mix((0, tone(220, 208, .3, .004, .12)), (.16, tone(196, 185, .4, .004, .15))))
for k, y in cues.items():
    with wave.open(str(out / f"{k}.wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((y * 32767).astype("<i2").tobytes())
