"""Write the PrintWatch alert sounds as 16-bit PCM mono 44100 Hz WAV files.

Usage: python tools/make_sounds.py applets/PrintWatch/sounds

  done.wav       two soft rising tones (chime), about 0.6 s
  attention.wav  three mid beeps, about 0.8 s
  failed.wav     low-high-low urgent pattern, about 1.2 s

Plain standard library, so the output is reproducible on any PC.
"""
import math
import os
import struct
import sys
import wave

RATE = 44100


def tone(freq, dur, amp, attack=0.01, release=0.05, harmonics=((1, 1.0),), decay=0.0):
    """One note: sine partials, linear attack, linear release, optional
    exponential decay (a bell-like chime when decay > 0)."""
    n = int(dur * RATE)
    out = []
    a_n = max(1, int(attack * RATE))
    r_n = max(1, int(release * RATE))
    norm = sum(w for _, w in harmonics)
    for i in range(n):
        t = i / RATE
        v = sum(w * math.sin(2 * math.pi * freq * k * t) for k, w in harmonics) / norm
        env = 1.0
        if i < a_n:
            env = i / a_n
        elif i > n - r_n:
            env = max(0.0, (n - i) / r_n)
        if decay:
            env *= math.exp(-decay * t)
        out.append(amp * env * v)
    return out


def silence(dur):
    return [0.0] * int(dur * RATE)


def mix_at(base, part, offset):
    """Add part into base starting at offset seconds (base grows if needed)."""
    start = int(offset * RATE)
    end = start + len(part)
    if end > len(base):
        base.extend([0.0] * (end - len(base)))
    for i, v in enumerate(part):
        base[start + i] += v
    return base


def write(path, samples):
    peak = max(1e-9, max(abs(s) for s in samples))
    scale = 1.0 if peak <= 1.0 else 1.0 / peak
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(
            struct.pack("<h", int(max(-1.0, min(1.0, s * scale)) * 32767)) for s in samples))
    return len(samples) / RATE


def done():
    # soft chime: E5 then A5, overlapping, bell partials with decay
    bell = ((1, 1.0), (2, 0.25), (3, 0.08))
    s = tone(659.25, 0.40, 0.30, attack=0.008, release=0.12, harmonics=bell, decay=4.0)
    mix_at(s, tone(880.0, 0.42, 0.30, attack=0.008, release=0.15, harmonics=bell, decay=4.0), 0.18)
    return s


def attention():
    # three mid beeps, 1000 Hz, 0.16 s on, 0.10 s off
    s = []
    for i in range(3):
        s += tone(1000.0, 0.16, 0.28, attack=0.008, release=0.03, harmonics=((1, 1.0), (3, 0.15)))
        if i < 2:
            s += silence(0.10)
    s += silence(0.10)
    return s


def failed():
    # urgent low-high-low, square-ish (odd partials), repeated twice
    sq = ((1, 1.0), (3, 0.33), (5, 0.2))
    s = []
    for freq in (440.0, 880.0, 440.0, 440.0, 880.0, 440.0):
        s += tone(freq, 0.17, 0.30, attack=0.005, release=0.02, harmonics=sq)
        s += silence(0.03)
    return s


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "applets/PrintWatch/sounds"
    os.makedirs(out, exist_ok=True)
    for name, fn in (("done", done), ("attention", attention), ("failed", failed)):
        path = os.path.join(out, name + ".wav")
        secs = write(path, fn())
        print("%s %.2f s" % (path, secs))


if __name__ == "__main__":
    main()
