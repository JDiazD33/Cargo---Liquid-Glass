"""Regenera la firma sonora incluida en Cargo. Requiere NumPy."""
from pathlib import Path
import wave

import numpy as np

rate = 48000
t = np.arange(6 * rate) / rate
mix = np.zeros((t.size, 2))


def voice(start, note, volume, decay, pan=0, bass=False):
    seconds = np.maximum(0, t - start)
    f = 440 * 2 ** ((note - 69) / 12)
    x = 2 * np.pi * f * seconds
    if bass:
        bend = 1.7 * (1 - np.exp(-seconds * 65))
        sample = np.sin(x + bend) + 0.24 * np.sin(2 * x) + 0.09 * np.sin(3 * x)
        attack = 0.016
    else:
        mod = 0.83 * np.sin(x * 2.005) * np.exp(-seconds * 11)
        sample = np.sin(x + mod) + 0.21 * np.sin(2.003 * x) + 0.07 * np.sin(3.97 * x) * np.exp(-seconds * 7)
        attack = 0.006
    sample *= volume * (1 - np.exp(-seconds / attack)) * np.exp(-seconds / decay)
    mix[:] += sample[:, None] * np.sqrt([1 - pan, 1 + pan])


for start, note, amp in [(0.12, 35, .56), (1.04, 30, .50), (1.96, 33, .54),
                         (2.65, 38, .36), (3.34, 28, .63), (4.26, 35, .55)]:
    voice(start, note, amp, .42, bass=True)
for i, (start, note) in enumerate([(0.12, 66), (.35, 73), (.81, 78), (1.04, 69), (1.5, 64),
                                   (1.96, 71), (2.19, 76), (2.65, 73), (3.34, 66),
                                   (3.57, 59), (4.26, 71), (4.27, 78), (4.29, 83)]):
    voice(start, note, .19 if i < 11 else .11, .45, .35 * np.cos(1.9 * i))
for delay, gain in [(0.23, .13), (.41, .09), (.69, .08), (.079, .09), (.137, .06)]:
    k = round(rate * delay)
    mix[k:] += gain * mix[:-k, ::-1]
mix *= np.minimum(1, (6 - t) / .80)[:, None] ** 2
mix = np.tanh(1.28 * mix)
with wave.open(str(Path(__file__).resolve().parents[1] / "Cargo" / "Resonancia.wav"), "wb") as audio:
    audio.setparams((2, 2, rate, 0, "NONE", "NONE"))
    audio.writeframes((mix * 30600).astype("<i2").tobytes())
