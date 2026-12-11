#!/usr/bin/env python3
"""Cuts the CC0 Amiga 600 recordings (asie, opengameart.org) into the
samples AmiCopy plays. Input: folder with the converted 16-bit WAVs
(floppy_access1..6, floppy_insert, floppy_eject). Output: Resources/Sounds."""
import os, struct, sys, wave

SR = 44100
src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)

def load(name):
    w = wave.open(os.path.join(src, name))
    n = w.getnframes()
    return [x / 32768 for x in struct.unpack('<%dh' % n, w.readframes(n))]

def save(name, s, peak=0.85):
    m = max(abs(x) for x in s) or 1
    g = peak / m
    w = wave.open(os.path.join(dst, name), 'wb')
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes(struct.pack('<%dh' % len(s), *[int(max(-1, min(1, x * g)) * 32767) for x in s]))

def fade(s, fin_ms, fout_ms):
    s = list(s); a = int(fin_ms * SR / 1000); b = int(fout_ms * SR / 1000)
    for i in range(min(a, len(s))): s[i] *= i / a
    for i in range(min(b, len(s))): s[-1 - i] *= i / b
    return s

def bursts(s, thr=0.02, gap_ms=15, min_ms=20):
    hop = int(SR * 0.002)
    env = [max(abs(x) for x in s[i:i + hop]) for i in range(0, len(s), hop)]
    segs, start, last = [], None, None
    for k, v in enumerate(env):
        if v >= thr:
            if start is None: start = k
            last = k
        elif start is not None and (k - last) * 2 > gap_ms:
            segs.append((start, last)); start = None
    if start is not None: segs.append((start, last))
    return [(a * hop, (b + 1) * hop) for a, b in segs if (b - a + 1) * 2 >= min_ms]

steps = seeks = 0
for i in range(1, 7):
    s = load('floppy_access%d.wav' % i)
    for a, b in bursts(s):
        a = max(0, a - int(SR * 0.001))
        seeks += 1
        save('seek_%02d.wav' % seeks, fade(s[a:b + int(SR * 0.01)], 0.5, 8))
        # one head step: the first click of the burst
        steps += 1
        save('step_%02d.wav' % steps, fade(s[a:a + int(SR * 0.009)], 0.3, 4), peak=0.7)

for n in ('insert', 'eject'):
    s = load('floppy_%s.wav' % n)
    save(n + '.wav', fade(s, 1, 20), peak=0.8)
print('steps', steps, 'seeks', seeks)
