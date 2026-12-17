"""Synthesises every sound in sfx/. Nothing is sampled, so there is nothing to license.

Run: uv run --no-project --with numpy python tools/make_sfx.py sfx
Needs ffmpeg. FLAC because MP3 pads the start, and a late key click feels broken.
"""
import subprocess
import sys
from pathlib import Path

import numpy as np

RATE = 44100
out = Path(sys.argv[1])
rng = np.random.default_rng(7)


def span(seconds):
    return np.arange(int(RATE * seconds)) / RATE


def decay(t, tau, attack=0.0008):
    return np.exp(-t / tau) * np.minimum(1, t / attack)


def sweep(t, start, end, tau):
    """Sine gliding from start to end Hz."""
    f = end + (start - end) * np.exp(-t / tau)
    return np.sin(2 * np.pi * np.cumsum(f) / RATE)


def noise(t, low, high):
    spectrum = np.fft.rfft(rng.standard_normal(len(t)))
    f = np.fft.rfftfreq(len(t), 1 / RATE)
    spectrum *= 1 / (1 + (low / np.maximum(f, 1)) ** 4) / (1 + (f / high) ** 4)
    wave = np.fft.irfft(spectrum, len(t))
    return wave / np.abs(wave).max()


def chime(t, f, tau, bright=1.0):
    """A glassy mallet: a pure tone with quick, slightly off partials."""
    return (
        np.sin(2 * np.pi * f * t) * decay(t, tau)
        + 0.30 * bright * np.sin(2 * np.pi * f * 2.0 * t) * decay(t, tau * 0.55)
        + 0.22 * bright * np.sin(2 * np.pi * f * 3.93 * t) * decay(t, tau * 0.22)
        + 0.10 * bright * np.sin(2 * np.pi * f * 6.8 * t) * decay(t, tau * 0.10)
    )


def shards(t, count, spread, low, high, tau):
    """Glass falling: many tiny pings, thinning out."""
    wave = np.zeros((len(t), 2))
    for _ in range(count):
        start = int(min(rng.exponential(spread), t[-1] * 0.8) * RATE)
        s = t[: len(t) - start]
        ping = np.sin(2 * np.pi * rng.uniform(low, high) * s) * decay(s, tau * rng.uniform(0.4, 1.3))
        pan = rng.uniform(0.15, 0.85)
        wave[start:, 0] += ping * rng.uniform(0.3, 1) * (1 - pan)
        wave[start:, 1] += ping * rng.uniform(0.3, 1) * pan
    return wave / np.abs(wave).max()


def at(wave, start, piece, gain=1.0, pan=0.5):
    i = int(start * RATE)
    piece = piece[: len(wave) - i]
    if piece.ndim == 1:
        piece = np.stack([piece * (1 - pan) * 2, piece * pan * 2], axis=1)
    wave[i : i + len(piece)] += piece * gain


def save(name, wave, peak):
    """peak is the loudness this sound gets in the mix."""
    wave = wave / np.abs(wave).max() * peak
    fade = min(len(wave), int(RATE * 0.012))
    ramp = np.linspace(1, 0, fade)
    wave[-fade:] *= ramp if wave.ndim == 1 else ramp[:, None]
    channels = 1 if wave.ndim == 1 else 2
    subprocess.run(
        ["ffmpeg", "-loglevel", "error", "-y", "-f", "s16le", "-ar", str(RATE), "-ac", str(channels), "-i", "-",
         "-compression_level", "12", str(out / f"{name}.flac")],
        input=(wave * 32767).astype("<i2").tobytes(), check=True)


NOTE = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def hz(name):
    return 261.63 * 2 ** (NOTE[name[0]] / 12 + int(name[1]) - 4)


def main():
    # A deep, soft mechanical switch. Three of them, so fast typing never rattles.
    for i, body in enumerate((168, 182, 155), 1):
        t = span(0.11)
        wave = sweep(t, body * 1.7, body, 0.008) * decay(t, 0.020)
        wave += 0.45 * noise(t, 1800, 6500) * decay(t, 0.0035, 0.0002)
        tail = t[: len(t) - int(0.038 * RATE)]
        wave[-len(tail):] += 0.16 * noise(tail, 1200, 5000) * decay(tail, 0.004, 0.0002)
        save(f"key{i}", wave, 0.34)

    # The ray leaving the key.
    t = span(0.10)
    wave = sweep(t, 620, 2900, 0.05) * np.sin(np.pi * np.minimum(1, t / 0.1)) ** 1.5
    save("zap", wave + 0.5 * noise(t, 3000, 9000) * np.sin(np.pi * t / 0.1) ** 2, 0.10)

    # A letter splitting.
    for i in range(1, 4):
        t = span(0.26)
        wave = np.zeros((len(t), 2))
        at(wave, 0, noise(t, 900, 7000) * decay(t, 0.010, 0.0002), 1.0)
        at(wave, 0.012 + 0.004 * i, noise(t, 1500, 9000) * decay(t, 0.006, 0.0002), 0.6, 0.35 + 0.1 * i)
        at(wave, 0, sweep(t, 210, 75, 0.02) * decay(t, 0.035), 0.9)
        at(wave, 0.005, shards(t, 14, 0.045, 2600, 7500, 0.022), 0.55)
        save(f"crack{i}", wave, 0.30)

    # Each letter climbs one step, so a word is a run and a streak starts it higher.
    scale = ["C4", "D4", "E4", "G4", "A4", "C5", "D5", "E5", "G5", "A5", "C6", "D6", "E6"]
    for i, name in enumerate(scale, 1):
        t = span(0.5)
        save(f"note{i}", chime(t, hz(name) * 2 ** (3 / 1200), 0.13, 0.9) + 0.35 * chime(t, hz(name) * 2, 0.07, 0.6),
             0.30 - 0.008 * i)

    # A word going down: boom, glass, and the chord the run was climbing to.
    chords = (
        ["C4", "G4", "E5", "C6"],
        ["C4", "G4", "E5", "G5", "D6", "E6"],
        ["C4", "G4", "C5", "E5", "G5", "B5", "D6", "G6"],
    )
    for i, chord in enumerate(chords, 1):
        t = span(0.75 + 0.2 * i)
        wave = np.zeros((len(t), 2))
        at(wave, 0, sweep(t, 190, 46, 0.035) * decay(t, 0.10 + 0.04 * i, 0.001), 1.3)
        at(wave, 0, noise(t, 500, 8000) * decay(t, 0.030, 0.0003), 0.7)
        at(wave, 0.01, shards(t, 34 + 16 * i, 0.11, 2200, 9000, 0.035), 0.55)
        for k, name in enumerate(chord):
            pan = 0.5 + 0.28 * (-1) ** k * k / len(chord)
            at(wave, 0.016 * k, chime(t, hz(name), 0.24 + 0.06 * i), 0.42, pan)
        save(f"word{i}", wave, 0.50 + 0.03 * i)

    # Every tenth hit: a charge, then a bright fifth on top of everything.
    t = span(0.95)
    wave = np.zeros((len(t), 2))
    rise = span(0.20)
    at(wave, 0, noise(rise, 700, 6000) * (rise / 0.20) ** 2.5, 0.35)
    at(wave, 0, sweep(rise, 300, 1500, 0.16) * (rise / 0.20) ** 2, 0.25)
    for k, name in enumerate(["G5", "C6", "E6", "G6"]):
        at(wave, 0.10 + 0.05 * k, chime(t, hz(name), 0.22, 1.2), 0.6, 0.3 + 0.13 * k)
    at(wave, 0.26, shards(t, 26, 0.16, 4000, 9500, 0.05), 0.35)
    save("combo", wave, 0.36)

    # Dull and short: it should register, not punish.
    t = span(0.22)
    buzz = np.sign(np.sin(2 * np.pi * 98 * t)) + np.sign(np.sin(2 * np.pi * 104 * t))
    spectrum = np.fft.rfft(buzz) / (1 + (np.fft.rfftfreq(len(t), 1 / RATE) / 520) ** 4)
    save("miss", np.fft.irfft(spectrum, len(t)) * decay(t, 0.06, 0.002) + 1.2 * sweep(t, 150, 60, 0.03) * decay(t, 0.05), 0.40)

    # Losing a real streak: the same thud, with the air going out of it.
    t = span(0.6)
    wave = np.zeros((len(t), 2))
    for k, name in enumerate(["G5", "E5", "C5", "G4"]):
        s = span(0.3)
        at(wave, 0.07 * k, np.sin(2 * np.pi * np.cumsum(hz(name) * (1 - 0.35 * s)) / RATE) * decay(s, 0.07), 0.5)
    at(wave, 0, shards(t, 18, 0.12, 1500, 4500, 0.03), 0.3)
    save("broken", wave, 0.26)

    # GO.
    t = span(1.1)
    wave = np.zeros((len(t), 2))
    at(wave, 0, sweep(t, 240, 41, 0.05) * decay(t, 0.22, 0.001), 1.5)
    at(wave, 0, noise(t, 400, 7000) * decay(t, 0.05, 0.0003), 0.8)
    at(wave, 0.01, shards(t, 70, 0.15, 2000, 9000, 0.04), 0.6)
    for k, name in enumerate(["C4", "G4", "C5", "G5"]):
        at(wave, 0.02 * k, chime(t, hz(name), 0.32), 0.45, 0.35 + 0.1 * k)
    save("start", wave, 0.58)

    # The last five seconds.
    t = span(0.09)
    save("tick", chime(t, 1318.5, 0.018, 1.4) + 0.4 * sweep(t, 400, 190, 0.01) * decay(t, 0.02), 0.26)

    # Time: DO-DON on a big drum.
    t = span(1.9)
    wave = np.zeros((len(t), 2))
    for start, gain in ((0, 0.7), (0.17, 1.2)):
        at(wave, start, sweep(t, 170, 52, 0.06) * decay(t, 0.34, 0.001), gain)
        at(wave, start, noise(t, 250, 2600) * decay(t, 0.035, 0.0004), gain * 0.45)
    at(wave, 0.18, shards(t, 80, 0.22, 1800, 8500, 0.05), 0.4)
    save("time", wave, 0.66)

    # New best: the run once more, all the way up, landing on the full chord.
    t = span(2.2)
    wave = np.zeros((len(t), 2))
    for k, name in enumerate(["C5", "E5", "G5", "C6", "E6"]):
        at(wave, 0.085 * k, chime(t, hz(name), 0.16, 1.1), 0.6, 0.3 + 0.1 * k)
    for k, name in enumerate(["C4", "G4", "C5", "E5", "G5", "B5", "D6", "G6"]):
        at(wave, 0.46 + 0.008 * k, chime(t, hz(name), 0.55), 0.42, 0.5 + 0.3 * (-1) ** k * k / 8)
    at(wave, 0.46, sweep(t, 130, 65, 0.05) * decay(t, 0.2), 0.8)
    at(wave, 0.48, shards(t, 60, 0.35, 4000, 10000, 0.06), 0.3)
    save("best", wave, 0.48)

    # A milestone: two quick runs up, the second higher, into an open chord.
    t = span(1.9)
    wave = np.zeros((len(t), 2))
    for k, name in enumerate(["G4", "C5", "E5", "G5", "C5", "E5", "G5", "C6"]):
        at(wave, 0.055 * k, chime(t, hz(name), 0.12, 1.2), 0.55, 0.3 + 0.055 * k)
    for k, name in enumerate(["C4", "G4", "E5", "G5", "C6", "E6", "G6"]):
        at(wave, 0.45 + 0.006 * k, chime(t, hz(name), 0.42), 0.42, 0.5 + 0.3 * (-1) ** k * k / 7)
    at(wave, 0, sweep(t, 220, 44, 0.05) * decay(t, 0.18, 0.001), 1.2)
    at(wave, 0.45, sweep(t, 150, 65, 0.05) * decay(t, 0.18, 0.001), 0.9)
    at(wave, 0.46, shards(t, 70, 0.28, 3500, 10000, 0.05), 0.4)
    save("milestone", wave, 0.50)

    # The splash: air drawn in while the letters stand up, ...
    t = span(1.25)
    x = t / t[-1]
    wave = np.zeros((len(t), 2))
    at(wave, 0, noise(t, 300, 2600) * x ** 2.2, 0.5, 0.35)
    at(wave, 0, noise(t, 1500, 8000) * x ** 3.5, 0.45, 0.65)
    at(wave, 0, sweep(t, 65, 196, 0.8) * x ** 2, 0.35)
    save("swell", wave, 0.26)

    # ... then the lights come on.
    t = span(2.8)
    wave = np.zeros((len(t), 2))
    at(wave, 0, sweep(t, 210, 38, 0.06) * decay(t, 0.42, 0.001), 1.5)
    at(wave, 0, noise(t, 300, 7000) * decay(t, 0.06, 0.0003), 0.8)
    at(wave, 0.01, shards(t, 90, 0.30, 2500, 10000, 0.05), 0.45)
    for k, name in enumerate(["C3", "G3", "E4", "B4", "D5", "G5", "C6"]):
        at(wave, 0.010 * k, chime(t, hz(name), 0.62), 0.42, 0.5 + 0.32 * (-1) ** k * k / 7)
    save("splash", wave, 0.60)

    lobby()


def low(wave, cut):
    f = np.fft.rfftfreq(len(wave), 1 / RATE)
    return np.fft.irfft(np.fft.rfft(wave) / (1 + (f / cut) ** 4), len(wave))


def lobby():
    """The title's music: 16 bars at 100 BPM, mallets over a soft pad, with the
    game's own key clicks for drums.

    The file runs past the loop so the last notes ring out over the next pass:
    sound.luau starts each pass LOOP_SECONDS after the one before.
    """
    beat = 0.6
    bar = beat * 4
    length = bar * 16
    wave = np.zeros((int(RATE * (length + 2.4)), 2))
    chords = [  # bass, pad, and the notes the mallets run over
        ("C2", ["E3", "G3", "B3", "D4"], ["C4", "G4", "B4", "D5", "E5", "G5"]),
        ("A1", ["E3", "G3", "C4", "E4"], ["A3", "E4", "G4", "C5", "D5", "E5"]),
        ("F1", ["E3", "A3", "C4", "G4"], ["F3", "C4", "E4", "A4", "C5", "G5"]),
        ("G1", ["D3", "G3", "B3", "E4"], ["G3", "D4", "E4", "B4", "D5", "G5"]),
    ]

    # Pad: a few soft partials a hair apart left and right, breathing in and out.
    s = span(bar + 1.6)
    swell = np.minimum(1, s / 0.9) * np.clip((bar + 1.6 - s) / 1.6, 0, 1)
    for b in range(16):
        _, pad, _ = chords[b % 4]
        for k, name in enumerate(pad):
            for side, off in ((0.2, 0.9975), (0.8, 1.0025)):
                f = hz(name) * off
                tone = sum(np.sin(2 * np.pi * f * h * s + k + h) / h ** 2.1 for h in (1, 2, 3, 4))
                at(wave, b * bar, tone * swell, 0.050, side)

    # Bass: round, a little off the beat.
    for b in range(16):
        f = hz(chords[b % 4][0])
        for when, long, gain in ((0, 1.1, 1.0), (1.5, 0.5, 0.65), (2.5, 0.9, 0.8)):
            s = span(long * beat + 0.15)
            tone = np.sin(2 * np.pi * f * s) + 0.35 * np.sin(4 * np.pi * f * s) + 0.10 * np.sin(6 * np.pi * f * s)
            shape = np.minimum(1, s / 0.012) * np.clip((s[-1] - s) / 0.12, 0, 1) * np.exp(-s / 0.9)
            at(wave, b * bar + when * beat, tone * shape, 0.17 * gain)

    # Mallets, each with two echoes that swap sides.
    def mallet(start, name, gain, pan, tau=0.22):
        s = span(tau * 6)
        for echo, fade in ((0, 1), (1, 0.34), (2, 0.14)):
            at(wave, start + echo * beat * 0.75, chime(s, hz(name), tau, 0.7), gain * fade, pan if echo % 2 == 0 else 1 - pan)

    run = [0, 2, 3, 1, 4, 2, 5, 3]
    for b in range(16):
        _, _, notes = chords[b % 4]
        for step, k in enumerate(run):
            if b < 2 and step % 2:  # sparse at first: it follows a boom
                continue
            if b >= 14 and step > 4:  # and thins out before it comes round
                continue
            mallet(b * bar + step * beat / 2, notes[(k + (b // 4) * 2 * (step % 2)) % 6], 0.13 if step % 4 else 0.17, 0.3 + 0.4 * (step % 2))

    # The tune, in bars 5-8 and answered higher in 9-12. Beats from bar 5.
    tune = [(0, "E5"), (1.5, "D5"), (2, "G5"), (4, "E5"), (5.5, "C5"), (6, "D5"),
            (8, "C5"), (9.5, "E5"), (10, "G5"), (11, "A5"), (12, "G5"), (14, "D5")]
    reply = [(16, "G5"), (17.5, "E5"), (18, "B5"), (20, "A5"), (21.5, "G5"), (22, "E5"),
             (24, "G5"), (25.5, "A5"), (26, "C6"), (28, "B5"), (30, "G5"), (31, "D5")]
    for when, name in tune + reply:
        mallet(4 * bar + when * beat, name, 0.27, 0.5, 0.36)

    # Drums made of keycaps: thock, click and a felt kick.
    s = span(0.35)
    kick = sweep(s, 120, 46, 0.03) * decay(s, 0.10, 0.002)
    s = span(0.12)
    thock = sweep(s, 330, 180, 0.008) * decay(s, 0.028) + 0.7 * noise(s, 900, 4200) * decay(s, 0.012, 0.0003)
    click = noise(s, 3500, 9500) * decay(s, 0.006, 0.0002)
    for b in range(2, 15):
        for when in (0, 2.5):
            at(wave, b * bar + when * beat, kick, 0.34 if when == 0 else 0.22)
        if b >= 4:
            for when in (1, 3):
                at(wave, b * bar + when * beat, thock, 0.22, 0.45)
        for step in range(8):
            late = 0.03 if step % 2 else 0  # a touch of swing
            at(wave, b * bar + step * beat / 2 + late, click, 0.05 if step % 2 == 0 else 0.09, 0.35 + 0.3 * (step % 2))

    wave = np.stack([low(wave[:, c], 9000) for c in (0, 1)], axis=1)
    wave = wave / np.abs(wave).max() * 0.40
    wave[-int(RATE * 0.5):] *= np.linspace(1, 0, int(RATE * 0.5))[:, None]
    subprocess.run(
        ["ffmpeg", "-loglevel", "error", "-y", "-f", "s16le", "-ar", str(RATE), "-ac", "2", "-i", "-",
         "-b:a", "128k", str(out / "lobby.mp3")],
        input=(wave * 32767).astype("<i2").tobytes(), check=True)


main()
