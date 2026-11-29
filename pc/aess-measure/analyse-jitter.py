#!/usr/bin/env python3
"""Sidebands and timing error of a tone recorded from the Pyra's jack.

    analyse-jitter.py <recording.wav> <source Hz> [beat Hz]

For the AESS's own 44.1 kHz conversion, which leaves sidebands at
f0 +/- n x 108.33 Hz ((48000 - 44100) / 36; pass another beat to look for a
different one). Prints the first eight sideband pairs and all residue, both
relative to the tone, then demodulates the tone's phase and folds it at the
beat period to give the timing error in microseconds. Sidebands that grow
with f0 while the timing error stays put are jitter; a fixed sideband level
across tones would be additive error.

Uses the recording from 3 s in (past the open pop and the line-in's settling)
to 0.3 s before the end. Record as in analyse-tone.py: 48 kHz, headroom.
"""
import sys, wave, numpy as np


def main(fn, f0, beat=(48000 - 44100) / 36.0):
    w = wave.open(fn)
    fs = w.getframerate()
    x = np.frombuffer(w.readframes(w.getnframes()),
                      dtype='<i2').reshape(-1, w.getnchannels())[:, 0] / 32768.0
    s = x[3 * fs:len(x) - int(0.3 * fs)]
    s = s - s.mean()

    # Spectrum: Blackman window, amplitude per bin
    N = 1 << int(np.log2(len(s)))
    win = np.blackman(N)
    sp = np.abs(np.fft.rfft(s[:N] * win)) / np.sum(win) * 2
    f = np.fft.rfftfreq(N, 1 / fs)

    def pk(fc, hw=6.0):
        m = (f > fc - hw) & (f < fc + hw)
        return np.max(sp[m]) if m.any() else 0.0

    ref = pk(f0)
    db = lambda v: 20 * np.log10(max(v, 1e-12) / ref)
    band = lambda lo, hi: np.sum(sp[(f >= lo) & (f < hi)] ** 2)
    tone = band(f0 - 15, f0 + 15)
    print("%s: tone %.1f dBFS, all residue %.1f dB"
          % (fn, 20 * np.log10(ref), 10 * np.log10((band(40, 20000) - tone) / tone)))
    for n in range(1, 9):
        lo, hi = f0 - n * beat, f0 + n * beat
        print("  n=%d  %8.1f Hz %6s dB   %8.1f Hz %6s dB" % (
            n, lo, '%.1f' % db(pk(lo)) if lo > 40 else '-',
            hi, '%.1f' % db(pk(hi)) if hi < fs / 2 - 200 else '-'))

    # Timing error: analytic signal of the band around f0, phase minus its
    # linear fit, folded at the beat period (beat scaled by the measured tone,
    # which absorbs the recorder's clock offset).
    X = np.fft.fft(s)
    ff = np.fft.fftfreq(len(s), 1 / fs)
    bw = min(1500.0, 0.8 * f0)
    X[(ff < f0 - bw) | (ff > f0 + bw)] = 0
    a = np.fft.ifft(X) * 2
    t = np.arange(len(s)) / fs
    ph = np.unwrap(np.angle(a))
    c = np.polyfit(t, ph, 1)
    r = (ph - np.polyval(c, t))[2000:-2000]
    amp = np.abs(a)[2000:-2000]
    t = t[2000:-2000]
    T = 1 / (beat * c[0] / (2 * np.pi) / f0)
    bins = 48
    idx = ((t % T) / T * bins).astype(int)
    tw = np.array([r[idx == i].mean() for i in range(bins)]) / (2 * np.pi * f0) * 1e6
    am = np.array([amp[idx == i].mean() for i in range(bins)])
    am = 20 * np.log10(am / am.mean())
    print("  period %.3f ms: timing error %.2f us p-p, %.2f us rms; amplitude %.3f dB p-p"
          % (T * 1e3, tw.max() - tw.min(), np.std(tw), am.max() - am.min()))
    print("  us:", ' '.join('%.1f' % v for v in tw))


if __name__ == "__main__":
    main(sys.argv[1], float(sys.argv[2]),
         *(float(v) for v in sys.argv[3:4]))
