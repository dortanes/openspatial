# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy", "scipy", "sofar"]
# ///
"""Pick heads from the ARI HRTF database that differ the most, and export each as response tables for the app.

Usage: uv run room/heads.py

Downloads every listener's "hrtf b" set into sofa/ari, measures two things that shape how a head hears direction,
the largest interaural time difference (head width) and the first pinna notch straight ahead (the main cue for
elevation), and keeps COUNT heads spread as far apart as possible on both. Each head gets two rings of 360
azimuths like room/export.py writes: <head> at ear level and <head>_height at the height speakers' elevation, both
equalized and leveled by the head's own ear-level pair at ±30°, as the bundled "free" ring is. The measured grid is
5° or coarser, so each degree is interpolated between its two neighbours with their delays aligned. Each head goes
to out/heads/<head>.zip, with its SHA-256, width and notch printed for app/Sources/Rendering/Head.swift.
"""

import hashlib
import shutil
import urllib.request

import numpy as np
import sofar

import export
import render

SOURCE = "https://sofacoustics.org/data/database/ari/"
FOLDER = render.ROOT / "sofa" / "ari"
OUT = render.ROOT / "out" / "heads"
COUNT = 8
# A response is upsampled this many times to find its onset to a fraction of a sample.
UPSAMPLE = 8
# Pinna notches that place sound above or below lie in this band, in hertz.
NOTCH_BAND = (5000, 12000)


def listeners():
    index = urllib.request.urlopen(SOURCE).read().decode()
    names = sorted({part.split('"')[0] for part in index.split('href="')[1:] if part.startswith("hrtf%20b_nh")})
    return [name.replace("%20", " ") for name in names]


def load(name):
    path = FOLDER / name
    if not path.exists():
        FOLDER.mkdir(parents=True, exist_ok=True)
        print("downloading", name)
        urllib.request.urlretrieve(SOURCE + name.replace(" ", "%20"), path)
    sofa = sofar.read_sofa(str(path), verbose=False)
    assert int(np.asarray(sofa.Data_SamplingRate).ravel()[0]) == render.FS
    positions = np.asarray(sofa.SourcePosition, dtype=float)
    # SOFA azimuths run counterclockwise; the rings run clockwise.
    return (-positions[:, 0]) % 360, positions[:, 1], np.asarray(sofa.Data_IR, dtype=float)


def onsets(irs):
    """Sample of each response's first arrival, to a fraction of a sample: where it first reaches a fifth of its peak."""
    n = irs.shape[-1]
    spectrum = np.fft.rfft(irs, axis=-1)
    fine = np.abs(np.fft.irfft(spectrum, n * UPSAMPLE, axis=-1))
    peak = fine.max(axis=-1, keepdims=True)
    return np.argmax(fine >= 0.2 * peak, axis=-1) / UPSAMPLE


def shift(irs, samples):
    """Delays each response by its number of samples, fractions included, through the phase of its spectrum."""
    n = irs.shape[-1]
    frequencies = np.fft.rfftfreq(2 * n)
    spectrum = np.fft.rfft(irs, 2 * n, axis=-1) * np.exp(-2j * np.pi * frequencies * samples[..., None])
    return np.fft.irfft(spectrum, 2 * n, axis=-1)[..., :n]


def nearest_row(elevations, target):
    return elevations[np.argmin(np.abs(elevations - target))]


def ring(azimuths, elevations, irs, elevation):
    """Responses at every degree on the measured elevation nearest `elevation`, interpolated between neighbours
    after aligning their delays, then delayed by the interpolated delay."""
    row = np.flatnonzero(np.isclose(elevations, nearest_row(elevations, elevation)))
    order = row[np.argsort(azimuths[row])]
    measured = azimuths[order]
    delays = onsets(irs[order])
    lead = delays.min()
    aligned = shift(irs[order], lead - delays)
    out = np.empty((export.RING_SIZE, 2, irs.shape[-1]))
    for a in range(export.RING_SIZE):
        after = np.searchsorted(measured, a) % measured.size
        before = (after - 1) % measured.size
        span = (measured[after] - measured[before]) % 360 or 360
        weight = ((a - measured[before]) % 360) / span
        response = (1 - weight) * aligned[before] + weight * aligned[after]
        delay = (1 - weight) * delays[before] + weight * delays[after] - lead
        out[a] = shift(response, delay)
    return out


def features(azimuths, elevations, irs):
    """Largest interaural time difference in microseconds and the first pinna notch ahead in hertz."""
    level = np.isclose(elevations, nearest_row(elevations, 0))
    side = np.flatnonzero(level)[np.argmin(np.abs(azimuths[level] - 90))]
    itd = abs(np.diff(onsets(irs[side]))[0]) / render.FS * 1e6
    front = np.flatnonzero(level)[np.argmin(np.abs((azimuths[level] + 180) % 360 - 180))]
    n = 1 << 12
    frequencies = np.fft.rfftfreq(n, 1 / render.FS)
    average = np.mean(np.abs(np.fft.rfft(irs, n, axis=-1)) ** 2, axis=(0, 1))
    ahead = np.mean(np.abs(np.fft.rfft(irs[front], n, axis=-1)) ** 2, axis=0) / average
    band = (frequencies >= NOTCH_BAND[0]) & (frequencies <= NOTCH_BAND[1])
    notch = frequencies[band][np.argmin(ahead[band])]
    return itd, notch


def spread(points, count):
    """Indices of `count` points as far apart as possible, starting from the one nearest the middle."""
    scaled = (points - points.mean(axis=0)) / points.std(axis=0)
    chosen = [int(np.argmin(np.linalg.norm(scaled, axis=1)))]
    while len(chosen) < count:
        distance = np.min(np.linalg.norm(scaled[:, None] - scaled[chosen][None], axis=-1), axis=1)
        chosen.append(int(np.argmax(distance)))
    return chosen


def main():
    names = listeners()
    measured = {}
    for name in names:
        measured[name] = features(*load(name))
    points = np.array(list(measured.values()))
    picks = sorted((names[i] for i in spread(points, COUNT)), key=lambda name: measured[name][0])
    shutil.rmtree(OUT, ignore_errors=True)
    for name in picks:
        head = name.removeprefix("hrtf b_").removesuffix(".sofa")
        azimuths, elevations, irs = load(name)
        ear, height = ring(azimuths, elevations, irs, 0), ring(azimuths, elevations, irs, export.HEIGHT_ELEVATION)
        pair = np.stack([ear[export.RING_SIZE - 30], ear[30]])
        # Both rings in one table, so they lose the same silence before the direct sound and keep their delays.
        both = export.equalize(np.concatenate([ear, height]), pair, None)
        staging = OUT / head
        export.write(head, both[: export.RING_SIZE], staging)
        export.write(f"{head}_height", both[export.RING_SIZE :], staging)
        archive = shutil.make_archive(str(OUT / head), "zip", staging)
        digest = hashlib.sha256(open(archive, "rb").read()).hexdigest()
        itd, notch = measured[name]
        print(f"{head}: width {itd:.0f} µs, notch {notch / 1000:.1f} kHz, sha256 {digest}")


if __name__ == "__main__":
    main()
