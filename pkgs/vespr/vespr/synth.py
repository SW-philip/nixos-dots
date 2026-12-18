"""Render the sounds to WAV at build time (stdlib only): python -m vespr.synth DIR

The bell belongs to time alone, so return is only the carriage."""

import math
import random
import struct
import sys
import wave
from pathlib import Path

SR = 44100
SCALE = [1046.5, 1174.7, 1318.5, 1568.0, 1760.0, 2093.0]  # C pentatonic, a note per star


def silence(seconds):
    return [0.0] * int(SR * seconds)


def add(buf, at, samples):
    o = int(SR * at)
    for i, v in enumerate(samples[:len(buf) - o]):
        buf[o + i] += v
    return buf


def noise(rng, dur, decay, cutoff, vol):
    """A burst of low-passed noise."""
    a = 1 - math.exp(-2 * math.pi * cutoff / SR)
    y, out = 0.0, []
    for i in range(int(SR * dur)):
        y += a * (rng.uniform(-1, 1) - y)
        out.append(y * math.exp(-i / SR / decay) * vol)
    return out


def thump(freq, dur, decay, vol):
    return [math.sin(2 * math.pi * freq * i / SR) * math.exp(-i / SR / decay) * min(1, i / 40) * vol
            for i in range(int(SR * dur))]


def key(seed):
    rng = random.Random(seed)
    b = silence(0.11)
    add(b, 0, noise(rng, 0.03, 0.004, rng.uniform(5200, 7500), 0.9))
    add(b, 0.001, thump(rng.uniform(170, 230), 0.07, 0.014, 0.4))
    add(b, rng.uniform(0.038, 0.05), noise(rng, 0.02, 0.003, 4000, 0.25))  # the key coming back up
    return b


def space():
    rng = random.Random(40)
    b = silence(0.14)
    add(b, 0, noise(rng, 0.04, 0.008, 2200, 0.8))
    return add(b, 0, thump(115, 0.1, 0.024, 0.45))


def carriage():
    rng = random.Random(41)
    b = silence(0.42)
    for n in range(13):
        add(b, n * 0.021, noise(rng, 0.015, 0.003, 4200, 0.28 + n * 0.012))
    add(b, 0.29, noise(rng, 0.05, 0.008, 3000, 0.8))
    return add(b, 0.29, thump(135, 0.1, 0.025, 0.45))


def blocked():
    return thump(88, 0.12, 0.028, 0.4)


def bell(freq, vol):
    out = []
    for i in range(int(SR * 1.6)):
        t = i / SR
        s = (math.sin(2 * math.pi * freq * t) * math.exp(-3.2 * t)
             + 0.4 * math.sin(2 * math.pi * freq * 2.76 * t) * math.exp(-8 * t)
             + 0.15 * math.sin(2 * math.pi * freq * 5.4 * t) * math.exp(-15 * t))
        out.append(s * min(1, t * 900) * vol)
    return out


def half():
    b = silence(1.9)
    add(b, 0, bell(SCALE[0] / 2, 0.22))
    return add(b, 0.22, bell(SCALE[3] / 2, 0.16))


def star(count):
    """The typewriter's bell, once per star so far, climbing the scale."""
    b = silence(0.2 * count + 1.6)
    for n in range(count):
        add(b, n * 0.2, bell(SCALE[n], 0.3))
    return b


SOUNDS = {
    **{f"key-{n}": (lambda n=n: key(n)) for n in range(1, 7)},
    "space": space, "return": carriage, "blocked": blocked, "half": half,
    **{f"star-{n}": (lambda n=n: star(n)) for n in range(1, len(SCALE) + 1)},
}


def main(out):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    for name, make in SOUNDS.items():
        with wave.open(str(out / f"{name}.wav"), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(SR)
            w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, v)) * 32767)) for v in make()))


if __name__ == "__main__":
    main(sys.argv[1])
