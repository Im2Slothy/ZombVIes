"""Makes mod/zombvies/siren.wav, the air raid siren in the background.

PURPOSE: the sound is synthesised from scratch, so it is free to share with the mod.
HOW: two "rotors" a minor third apart wind up, wail three times and wind down. Cutting the
highs and adding a long echo makes it sound far away. It ends in silence, so the mod can
simply play it again without a perfect loop.

RUN from the project folder (needs numpy):  python tools/make_siren.py
How loud it is in the game is not set here but by siren_volume in the mod's CONFIG.
"""
import wave
import numpy as np

RATE, SECONDS = 22050, 34
t = np.arange(RATE * SECONDS) / RATE

# Pitch: wind up over 5 s, three slow wails, wind down over 8 s.
wail = 395 + 55 * np.sin(2 * np.pi * (t - 5) / 6.0 - np.pi / 2)
up = np.clip(t / 5, 0, 1) ** 0.6
down = np.clip((29 - t) / 8, 0, 1) ** 0.8
pitch = 90 + (wail - 90) * np.minimum(up, down)

# Two rotors a minor third apart, each a soft-edged square, like a real mechanical siren.
def rotor(ratio):
    phase = 2 * np.pi * np.cumsum(pitch * ratio) / RATE
    return np.tanh(1.6 * np.sin(phase)) + 0.25 * np.sin(2 * phase)

dry = (rotor(1.0) + 0.7 * rotor(1.2)) * np.minimum(up, down) ** 1.3

# Distance: cut the highs, then add echoes off the buildings and a long tail.
spectrum = np.fft.rfft(dry)
freq = np.fft.rfftfreq(len(dry), 1 / RATE)
dry = np.fft.irfft(spectrum / (1 + (freq / 900) ** 2), len(dry))
rng = np.random.default_rng(6)
tail_t = np.arange(int(RATE * 3.5)) / RATE
room = rng.standard_normal(len(tail_t)) * np.exp(-tail_t * 1.6)
size = len(dry) + len(room)
wet = np.fft.irfft(np.fft.rfft(dry, size) * np.fft.rfft(room, size), size)[: len(dry)]
mix = 0.55 * dry / np.abs(dry).max() + 0.6 * wet / np.abs(wet).max()
mix *= np.clip((SECONDS - t) / 1.5, 0, 1)
pcm = (mix / np.abs(mix).max() * 0.8 * 32767).astype("<i2")

with wave.open("mod/zombvies/siren.wav", "wb") as f:
    f.setnchannels(1)
    f.setsampwidth(2)
    f.setframerate(RATE)
    f.writeframes(pcm.tobytes())
rms = [int(np.sqrt((pcm[i * RATE:(i + 2) * RATE].astype(float) ** 2).mean())) for i in range(0, SECONDS, 4)]
print("seconds", SECONDS, "peak", int(np.abs(pcm).max()), "loudness every 4 s", rms)
