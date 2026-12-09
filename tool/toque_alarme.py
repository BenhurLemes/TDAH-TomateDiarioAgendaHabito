"""Toque de alarme original do TDAH: jazz calmo, lo-fi, de 8 compassos.

Clima: noite tranquila, piano elétrico macio, baixo redondo, bateria de
vassourinha e uma melodia suave tipo vibrafone. Tudo sintetizado aqui
(nenhuma amostra, nenhuma melodia ou harmonia copiada de terceiros).
Gera um loop sem emenda: as caudas que passam do fim voltam para o começo e
o reverb é convolução circular.

Uso: python3 tool/toque_alarme.py <saida.wav>
Depois: ffmpeg -i saida.wav -c:a libvorbis -q:a 5 toque_tdah.ogg (Android).
"""
import sys
import wave

import numpy as np
from scipy.signal import butter, sosfilt

SR = 44100
BPM = 78
S16 = 60 / BPM / 4  # duração de uma semicolcheia
SWING = 0.62  # colcheias com balanço (a do contratempo chega atrasada)
BARS = 8
N = int(round(BARS * 16 * S16 * SR))
rng = np.random.default_rng(11)


def t16(bar, pos):
    """Hora de uma semicolcheia, com balanço nas colcheias."""
    beat, frac = divmod(pos, 4)
    # 0..2 (primeira colcheia) estica; 2..4 (segunda) encolhe
    split = SWING * 4
    if frac < 2:
        f = frac / 2 * split
    else:
        f = split + (frac - 2) / 2 * (4 - split)
    return (bar * 16 + beat * 4 + f) * S16


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def lp(x, f, order=2):
    return sosfilt(butter(order, f, 'low', fs=SR, output='sos'), x)


def hp(x, f, order=2):
    return sosfilt(butter(order, f, 'high', fs=SR, output='sos'), x)


def bp(x, lo, hi, order=2):
    return sosfilt(butter(order, [lo, hi], 'band', fs=SR, output='sos'), x)


class Track:
    def __init__(self):
        self.buf = np.zeros((2, N))

    def add(self, start_s, sig, pan=0.0, gain=1.0):
        i = int(round(start_s * SR))
        l = np.cos((pan + 1) * np.pi / 4)
        r = np.sin((pan + 1) * np.pi / 4)
        idx = (i + np.arange(len(sig))) % N  # volta para o começo: loop
        np.add.at(self.buf[0], idx, sig * gain * l)
        np.add.at(self.buf[1], idx, sig * gain * r)


def env(n, attack, decay, sustain, hold_n, release):
    """Ataque linear, queda exponencial até o sustain, solta no fim."""
    k = np.arange(n)
    a_n = max(1, int(attack * SR))
    e = np.minimum(k / a_n, 1.0)
    e = e * (sustain + (1 - sustain) * np.exp(-np.maximum(k - a_n, 0) / (decay * SR)))
    after = k >= hold_n
    if hold_n < n:
        e[after] *= np.exp(-(k[after] - hold_n) / (release * SR))
    return e


# ---------------------------------------------------------------- instrumentos
def kick(vel=1.0):
    n = int(0.4 * SR)
    t = np.arange(n) / SR
    f = 45 + 60 * np.exp(-t * 30)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 8)
    return lp(body, 900) * vel


def brush(vel=1.0):
    """Vassourinha na caixa: ruído macio com um pouquinho de corpo."""
    n = int(0.45 * SR)
    t = np.arange(n) / SR
    noise = bp(rng.standard_normal(n), 900, 6000) * np.exp(-t * 9)
    swish = np.minimum(t / 0.015, 1)
    tone = np.sin(2 * np.pi * 200 * t) * np.exp(-t * 35) * 0.25
    return (noise * swish * 0.6 + tone) * vel


def shaker(vel=1.0):
    n = int(0.09 * SR)
    t = np.arange(n) / SR
    noise = hp(rng.standard_normal(n), 6000, 2)
    e = np.minimum(t / 0.01, 1) * np.exp(-t * 45)
    return noise * e * vel


def bass(m, dur, vel=1.0):
    """Baixo redondo, quase só fundamental (tipo baixo acústico abafado)."""
    n = int((dur + 0.3) * SR)
    t = np.arange(n) / SR
    f = hz(m)
    x = np.sin(2 * np.pi * f * t) + 0.25 * np.sin(4 * np.pi * f * t)
    pluck = lp(rng.standard_normal(n), 600) * np.exp(-t * 60) * 0.15
    e = env(n, 0.01, 0.5, 0.55, int(dur * SR), 0.08)
    return (x + pluck) * e * vel


def epiano(m, dur, vel=1.0):
    """Piano elétrico macio por FM: pouco brilho, sino suave por baixo."""
    n = int((dur + 1.0) * SR)
    t = np.arange(n) / SR
    f = hz(m)
    idx = 0.9 * np.exp(-t * 4) + 0.12
    car = np.sin(2 * np.pi * f * t + idx * np.sin(2 * np.pi * f * t))
    bell = np.sin(2 * np.pi * f * 4 * t) * np.exp(-t * 25) * 0.05
    e = env(n, 0.004, 1.4, 0.25, int(dur * SR), 0.35)
    trem = 1 + 0.12 * np.sin(2 * np.pi * 3.8 * t)
    return (car + bell) * e * trem * vel


def vibes(m, dur, vel=1.0):
    """Melodia: timbre de vibrafone com motor lento, ataque redondo."""
    n = int((dur + 1.2) * SR)
    t = np.arange(n) / SR
    f = hz(m)
    x = (
        np.sin(2 * np.pi * f * t)
        + 0.18 * np.sin(2 * np.pi * f * 4 * t) * np.exp(-t * 6)
        + 0.06 * np.sin(2 * np.pi * f * 10 * t) * np.exp(-t * 30)
    )
    e = env(n, 0.006, 1.6, 0.3, int(dur * SR), 0.5)
    motor = 1 + 0.18 * np.sin(2 * np.pi * 4.5 * t)
    return x * e * motor * vel


def pad(notes, dur):
    n = int((dur + 1.0) * SR)
    t = np.arange(n) / SR
    out = np.zeros(n)
    for m in notes:
        for det in (-0.08, 0.08):
            out += np.sin(2 * np.pi * hz(m + det) * t)
    e = env(n, 0.9, 3.0, 0.8, int(dur * SR), 0.6)
    return out / (2 * len(notes)) * e


# -------------------------------------------------------------------- partitura
# Abmaj9 | Gm11 | Fm9 | Bb13 | Ebmaj9 | Cm9 | Fm9 | G7(b9 b13)
ROOTS = [44, 43, 41, 34, 39, 36, 41, 43]
FIFTH = [7, 7, 7, 7, 7, 7, 7, 7]
VOICE = [
    [60, 63, 67, 70],
    [53, 58, 60, 62],
    [56, 60, 63, 67],
    [56, 62, 67, 72],
    [55, 58, 62, 65],
    [58, 62, 63, 67],
    [56, 60, 63, 67],
    [53, 59, 63, 68],
]

# melodia original: (posição em semicolcheias, nota MIDI, duração)
MELODY = [
    [(2, 72, 2), (4, 75, 2), (6, 79, 4), (10, 77, 2), (12, 75, 4)],
    [(0, 74, 6), (6, 70, 2), (8, 72, 2), (10, 74, 2), (12, 77, 4)],
    [(0, 79, 3), (3, 77, 1), (4, 75, 4), (8, 72, 2), (10, 68, 2), (12, 72, 4)],
    [(0, 74, 8), (8, 72, 2), (10, 74, 2), (12, 79, 2), (14, 77, 2)],
    [(0, 74, 4), (4, 70, 2), (6, 74, 2), (8, 77, 4), (12, 79, 4)],
    [(0, 82, 4), (4, 79, 2), (6, 77, 2), (8, 75, 6), (14, 74, 2)],
    [(0, 72, 4), (4, 75, 2), (6, 79, 2), (8, 80, 4), (12, 79, 2), (14, 75, 2)],
    [(0, 74, 4), (4, 71, 4), (8, 75, 2), (10, 74, 2), (12, 67, 4)],
]

drums, bas, keys, mel, pads = Track(), Track(), Track(), Track(), Track()

for b in range(BARS):
    # bateria bem leve
    drums.add(t16(b, 0), kick(1.0))
    drums.add(t16(b, 10), kick(0.7))
    if b % 2 == 1:
        drums.add(t16(b, 7), kick(0.45))
    for p in (4, 12):
        drums.add(t16(b, p), brush(0.8), pan=0.1)
    for p in range(0, 16, 2):
        drums.add(t16(b, p), shaker(0.5 if p % 4 == 2 else 0.3), pan=0.4)

    # baixo calmo, com nota de passagem para o próximo acorde
    r, f5 = ROOTS[b], FIFTH[b]
    nxt = ROOTS[(b + 1) % BARS]
    for p, m, d, v in [
        (0, r, 6, 1.0),
        (6, r + f5, 2, 0.7),
        (8, r + 12 if r < 40 else r, 4, 0.8),
        (12, r + f5, 2, 0.7),
        (14, nxt + (1 if nxt < r else -1), 2, 0.75),
    ]:
        bas.add(t16(b, p), bass(m, d * S16 * 0.92, v))

    # piano elétrico: acorde longo e um toque de leve no contratempo
    for p, d, v in [(0, 7, 0.75), (7, 8, 0.45)] if b % 2 == 0 else [(0, 10, 0.75), (10, 6, 0.45)]:
        for i, m in enumerate(VOICE[b]):
            keys.add(t16(b, p) + i * 0.018, epiano(m, d * S16 * 0.95, v * 0.5),
                     pan=-0.35 + 0.22 * i)

    pads.add(t16(b, 0), pad(VOICE[b], 16 * S16))

    for p, m, d in MELODY[b]:
        mel.add(t16(b, p), vibes(m, d * S16 * 0.95, 0.9), pan=0.15)


# ------------------------------------------------------------------ mixagem
def norm(x):
    return x / (np.max(np.abs(x)) + 1e-9)


def reverb(x, secs=2.2, wet=0.32):
    n = int(secs * SR)
    t = np.arange(n) / SR
    out = np.empty_like(x)
    for ch in range(2):
        ir = rng.standard_normal(n) * np.exp(-t * 2.6)
        ir = lp(ir, 4000)
        ir[: int(0.02 * SR)] = 0  # pré-delay
        ir /= np.sqrt(np.sum(ir ** 2))
        irp = np.zeros(N)
        irp[:n] = ir
        out[ch] = np.real(np.fft.ifft(np.fft.fft(x[ch]) * np.fft.fft(irp)))
    return x + wet * out


mix = (
    0.55 * norm(drums.buf)
    + 0.8 * norm(bas.buf)
    + 0.6 * norm(keys.buf)
    + 0.12 * norm(pads.buf)
    + 0.75 * norm(mel.buf)
)
mix = reverb(mix)
# lo-fi: tira o brilho de cima e um chiadinho de disco bem baixo
mix = lp(hp(mix, 35), 7000)
crackle = np.zeros(N)
pops = rng.integers(0, N, size=int(N / SR * 6))
crackle[pops] = rng.uniform(-1, 1, size=len(pops))
crackle = bp(crackle, 1500, 6000) * 0.08 + lp(rng.standard_normal(N), 4000) * 0.004
mix += crackle * np.max(np.abs(mix)) * 0.5
mix = np.tanh(1.2 * mix / np.max(np.abs(mix))) / np.tanh(1.2)
mix *= 0.89  # ~ -1 dBFS

pcm = (np.clip(mix, -1, 1).T * 32767).astype('<i2')
with wave.open(sys.argv[1], 'wb') as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes(pcm.tobytes())
print(f'{N / SR:.2f} s')
