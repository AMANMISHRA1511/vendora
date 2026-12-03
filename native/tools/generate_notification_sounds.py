"""Generate original PCM notification sounds using only the standard library."""
import math
import pathlib
import struct
import wave

RATE = 16000
ROOT = pathlib.Path(__file__).resolve().parents[1] / 'android/app/src/main/res/raw'

def generate(name, duration, windows):
    ROOT.mkdir(parents=True, exist_ok=True)
    frames = bytearray()
    for i in range(round(RATE * duration)):
        t = i / RATE
        value = 0
        for start, end, frequencies in windows:
            if start <= t < end:
                elapsed = t - start
                envelope = min(1, elapsed / .025, (end - t) / .025)
                value += 11000 * envelope * sum(math.sin(2 * math.pi * f * elapsed) for f in frequencies) / len(frequencies)
        frames.extend(struct.pack('<h', int(value)))
    with wave.open(str(ROOT / (name + '.wav')), 'wb') as out:
        out.setparams((1, 2, RATE, 0, 'NONE', 'not compressed'))
        out.writeframes(frames)

if __name__ == '__main__':
    generate('vedora_message', .65, [(0, .18, (660,)), (.21, .48, (880,))])
    generate('vedora_ring', 12, [(k + a, k + b, (440, 480)) for k in range(0, 12, 3) for a, b in ((0, .4), (.55, .95))])
