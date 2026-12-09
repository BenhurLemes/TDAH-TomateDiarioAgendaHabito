"""Toque de alarme original do TDAH: groove acid-jazz/funk de 8 compassos.

Tudo sintetizado aqui (nenhuma amostra, nenhuma melodia de terceiros).
Gera um loop sem emenda: as caudas que passam do fim voltam para o começo e
o reverb é convolução circular.

Uso: python3 toque.py <saida.wav>
"""
import sys
import wave

import numpy as np
from scipy.signal import butter, sosfilt

SR = 44100
BPM = 124
S16 = 60 / BPM / 4  # duração de uma semicolcheia
SWING = 0.58  # semicolcheias do contratempo um pouco atrasadas
BARS = 8
N = int(round(BARS * 16 * S16 * SR))
rng = np.random.default_rng(7)


def t16(bar, pos):
    base = (bar * 16 + pos) * S16
    if int(pos) % 2 == 1:
        base += (SWING - 0.5) * 2 * S16
    return base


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


def env_adsr(n, a, d, s, r_n, hold_n):
    e = np.zeros(n)
    a_n = max(1, int(a * SR))
    d_n = max(1, int(d * SR))
    k = np.arange(n)
    e = np.where(k < a_n, k / a_n, 0.0)
    dec = (k >= a_n) & (k < hold_n)
    e[dec] = s + (1 - s) * np.exp(-(k[dec] - a_n) / d_n)
    rel = k >= hold_n
    last = s + (1 - s) * np.exp(-max(0, hold_n - a_n) / d_n)
    e[rel] = last * np.exp(-(k[rel] - hold_n) / max(1, r_n / 5))
    return e


# ---------------------------------------------------------------- instrumentos
def kick(vel=1.0):
    n = int(0.35 * SR)
    t = np.arange(n) / SR
    f = 48 + 110 * np.exp(-t * 28)
    ph = 2 * np.pi * np.cumsum(f) / SR
    body = np.sin(ph) * np.exp(-t * 9)
    click = lp(rng.standard_normal(n), 3000) * np.exp(-t * 300) * 0.25
    return (body + click) * vel


def snare(vel=1.0):
    n = int(0.25 * SR)
    t = np.arange(n) / SR
    tone = (np.sin(2 * np.pi * 185 * t) + 0.5 * np.sin(2 * np.pi * 330 * t)) * np.exp(-t * 30)
    noise = bp(rng.standard_normal(n), 1500, 9000) * np.exp(-t * 18)
    return (0.45 * tone + 0.8 * noise) * vel


def hat(vel=1.0, open_=False):
    n = int((0.32 if open_ else 0.06) * SR)
    t = np.arange(n) / SR
    noise = hp(rng.standard_normal(n), 7500, 4)
    # metálico: soma de quadradas desafinadas
    met = sum(np.sign(np.sin(2 * np.pi * f * t)) for f in (3200, 4710, 5380, 6800))
    met = hp(met, 7000, 2) * 0.12
    return (noise * 0.5 + met) * np.exp(-t * (9 if open_ else 70)) * vel


def bass(m, dur, vel=1.0):
    n = int((dur + 0.08) * SR)
    t = np.arange(n) / SR
    f = hz(m)
    saw = 2 * ((t * f) % 1) - 1
    sub = np.sin(2 * np.pi * f * t)
    hold = int(dur * SR)
    e = env_adsr(n, 0.004, 0.18, 0.55, int(0.06 * SR), hold)
    # filtro que abre no ataque (estalo de funk)
    bright = lp(saw, 420, 2) + lp(saw * np.exp(-t * 25), 2200, 2) * 0.6
    return (0.75 * sub + 0.6 * bright) * e * vel


def epiano(m, dur, vel=1.0):
    """Piano elétrico por FM (ataque brilhante que vira sino suave)."""
    n = int((dur + 0.5) * SR)
    t = np.arange(n) / SR
    f = hz(m)
    idx = 1.6 * np.exp(-t * 6) + 0.25
    mod = np.sin(2 * np.pi * f * t)
    car = np.sin(2 * np.pi * f * t + idx * mod)
    tine = np.sin(2 * np.pi * f * 14 * t) * np.exp(-t * 60) * 0.12
    hold = int(dur * SR)
    e = env_adsr(n, 0.002, 0.6, 0.35, int(0.25 * SR), hold)
    trem = 1 + 0.08 * np.sin(2 * np.pi * 5.2 * t)
    return (car + tine) * e * trem * vel


def lead(m, dur, vel=1.0):
    """Synth brass brilhante, com vibrato que chega devagar."""
    n = int((dur + 0.2) * SR)
    t = np.arange(n) / SR
    vib = 1 + 0.006 * np.sin(2 * np.pi * 5.5 * t) * np.clip(t / 0.25, 0, 1)
    out = np.zeros(n)
    for det in (-0.07, 0.0, 0.07):
        f = hz(m + det) * vib
        ph = np.cumsum(f) / SR
        out += 2 * (ph % 1) - 1
    out /= 3
    hold = int(dur * SR)
    e = env_adsr(n, 0.012, 0.25, 0.7, int(0.08 * SR), hold)
    # brilho que abre no ataque (sopro de metal)
    bright = lp(out * np.exp(-t * 7), 5200, 2)
    body = lp(out, 1800, 2)
    sq = np.sin(2 * np.pi * np.cumsum(hz(m + 12) * vib) / SR) * 0.15
    return (0.7 * body + 0.6 * bright + sq) * e * vel


def pad(notes, dur):
    n = int((dur + 0.6) * SR)
    t = np.arange(n) / SR
    out = np.zeros(n)
    for m in notes:
        for det in (-0.1, 0.1):
            ph = hz(m + det) * t
            out += 2 * (ph % 1) - 1
    out = lp(out / (2 * len(notes)), 1400, 2)
    e = env_adsr(n, 0.35, 1.0, 0.8, int(0.5 * SR), int(dur * SR))
    return out * e


# -------------------------------------------------------------------- partitura
# Fm9 | Bbm9 | Eb13 | Abmaj9 | Dbmaj9 | Gm7b5 | C7#9 | Fm9
ROOTS = [41, 34, 39, 32, 37, 31, 36, 41]
FIFTH = [7, 7, 7, 7, 7, 6, 7, 7]
SEV = [10, 10, 10, 11, 11, 10, 10, 10]
VOICE = [
    [56, 60, 63, 67],
    [56, 60, 61, 65],
    [55, 60, 61, 65],
    [60, 63, 67, 70],
    [60, 63, 65, 68],
    [53, 58, 61, 65],
    [52, 58, 63, 67],
    [56, 60, 63, 67],
]

# melodia original: (posição em semicolcheias, nota MIDI, duração)
MELODY = [
    [(0, 72, 2), (3, 75, 1), (4, 77, 2), (6, 80, 1), (7, 79, 3), (11, 75, 1), (12, 77, 4)],
    [(2, 77, 1), (3, 80, 1), (4, 84, 2), (6, 82, 1), (7, 80, 2), (10, 77, 2), (12, 75, 1), (13, 77, 3)],
    [(0, 79, 3), (3, 82, 1), (4, 84, 1), (5, 82, 1), (6, 79, 2), (9, 77, 1), (10, 75, 2), (12, 72, 4)],
    [(2, 75, 1), (3, 79, 1), (4, 80, 2), (6, 84, 2), (8, 82, 1), (9, 80, 1), (10, 79, 6)],
    [(0, 84, 2), (3, 80, 1), (4, 77, 2), (6, 80, 1), (7, 84, 1), (8, 85, 3), (11, 84, 1), (12, 80, 4)],
    [(0, 79, 2), (2, 82, 1), (3, 85, 3), (6, 84, 1), (7, 82, 1), (8, 79, 2), (10, 77, 2), (12, 73, 2), (14, 76, 2)],
    [(0, 79, 1), (1, 80, 1), (2, 79, 1), (3, 76, 1), (4, 72, 2), (6, 75, 1), (7, 76, 1), (8, 79, 2), (10, 82, 2), (12, 80, 1), (13, 79, 1), (14, 76, 2)],
    [(0, 77, 5), (8, 80, 1), (9, 79, 1), (10, 77, 2), (13, 68, 1), (14, 70, 2)],
]

COMP_A = [(0, 2, 1.0), (3, 1, 0.7), (6, 2, 0.85), (10, 1, 0.7), (11, 2, 0.8)]
COMP_B = [(2, 1, 0.8), (4, 3, 0.95), (8, 1, 0.7), (11, 1, 0.75), (14, 2, 0.85)]

drums, bas, keys, mel, pads = Track(), Track(), Track(), Track(), Track()

for b in range(BARS):
    # bateria
    for p in (0, 7, 10):
        drums.add(t16(b, p), kick(1.0 if p == 0 else 0.8))
    if b % 2 == 1:
        drums.add(t16(b, 15), kick(0.6))
    for p in (4, 12):
        drums.add(t16(b, p), snare(1.0), pan=0.05)
    for p in (9, 15) if b != BARS - 1 else (9,):
        drums.add(t16(b, p), snare(0.22), pan=0.05)
    if b == BARS - 1:  # virada que puxa o loop de volta
        for k, p in enumerate((13, 14, 15)):
            drums.add(t16(b, p), snare(0.45 + 0.2 * k), pan=0.05)
    for p in range(16):
        if p == 14:
            drums.add(t16(b, p), hat(0.55, open_=True), pan=0.35)
        elif p != 15:
            drums.add(t16(b, p), hat(0.7 if p % 4 == 2 else (0.5 if p % 2 == 0 else 0.3)), pan=0.35)

    # baixo sincopado com nota de passagem cromática para o próximo acorde
    r, f5, s7 = ROOTS[b], FIFTH[b], SEV[b]
    nxt = ROOTS[(b + 1) % BARS]
    pattern = [
        (0, r, 2, 1.0), (3, r + 12, 1, 0.8), (6, r + f5, 1, 0.75), (7, r + s7, 1, 0.7),
        (8, r, 1, 0.9), (10, r + 12, 1, 0.8), (11, r + s7, 1, 0.6), (12, r + f5, 2, 0.85),
        (14, nxt + (1 if nxt < r else -1), 2, 0.8),
    ]
    for p, m, d, v in pattern:
        bas.add(t16(b, p), bass(m, d * S16 * 0.9, v))

    # piano elétrico em ataques curtos
    comp = COMP_A if b % 2 == 0 else COMP_B
    for p, d, v in comp:
        for i, m in enumerate(VOICE[b]):
            # leve arpejo de dedo, notas não batem juntas
            keys.add(t16(b, p) + i * 0.006, epiano(m, d * S16 * 0.85, v * 0.55),
                     pan=-0.3 + 0.2 * i)

    pads.add(t16(b, 0), pad([m - 12 for m in VOICE[b][:3]] + [VOICE[b][3]], 16 * S16), pan=0.0)

    for p, m, d in MELODY[b]:
        mel.add(t16(b, p), lead(m, d * S16 * 0.92, 0.9), pan=0.1)
        # dobra uma oitava abaixo, mais baixinho (naipe de metais)
        mel.add(t16(b, p) + 0.004, lead(m - 12, d * S16 * 0.92, 0.35), pan=-0.2)


# ------------------------------------------------------------------ mixagem
def norm(x):
    return x / (np.max(np.abs(x)) + 1e-9)


def reverb(x, secs=1.4, wet=0.18):
    n = int(secs * SR)
    t = np.arange(n) / SR
    out = np.empty_like(x)
    for ch in range(2):
        ir = rng.standard_normal(n) * np.exp(-t * 4.2)
        ir = lp(ir, 5000)
        ir[: int(0.012 * SR)] = 0  # pré-delay
        ir /= np.sqrt(np.sum(ir ** 2))
        irp = np.zeros(N)
        irp[:n] = ir
        out[ch] = np.real(np.fft.ifft(np.fft.fft(x[ch]) * np.fft.fft(irp)))
    return x + wet * out


mix = (
    0.95 * norm(drums.buf)
    + 0.85 * norm(bas.buf)
    + 0.55 * norm(keys.buf)
    + 0.18 * norm(pads.buf)
    + 0.62 * norm(mel.buf)
)
mix = reverb(mix)
mix = hp(mix, 30)
mix = np.tanh(1.6 * mix / np.max(np.abs(mix))) / np.tanh(1.6)
mix *= 0.89  # ~ -1 dBFS

pcm = (np.clip(mix, -1, 1).T * 32767).astype('<i2')
with wave.open(sys.argv[1], 'wb') as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes(pcm.tobytes())
print(f'{N / SR:.2f} s')
