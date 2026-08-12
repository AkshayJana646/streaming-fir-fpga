# gen_coeffs.py
# Single source of truth for FIR coefficients. Designs a Hann-windowed
# low-pass filter, quantizes to Q1.15, and writes .mem files for $readmemh.
# gen_vectors.py imports the Q1.15 lists from here so Python and hardware
# can never see different coefficients.

import math

Q = 15
SCALE = 2 ** Q
INT_MIN = -32768
INT_MAX = 32767


def hann_lowpass(n_taps, cutoff=0.25):
    # cutoff is normalized to the Nyquist rate (0 < cutoff < 1)
    fc = cutoff / 2.0
    center = (n_taps - 1) / 2.0
    taps = []
    for i in range(n_taps):
        m = i - center
        if m == 0:
            ideal = 2 * fc
        else:
            ideal = math.sin(2 * math.pi * fc * m) / (math.pi * m)
        window = 0.5 - 0.5 * math.cos(2 * math.pi * i / (n_taps - 1))
        taps.append(ideal * window)
    return taps


def normalize(taps):
    total = sum(taps)
    normalized = []
    for i in range(len(taps)):
        normalized.append(taps[i] / total)
    return normalized


def to_q15(real_taps):
    q15_taps = []
    for i in range(len(real_taps)):
        val = int(round(real_taps[i] * SCALE))
        val = max(INT_MIN, min(INT_MAX, val))
        q15_taps.append(val)
    return q15_taps


def generate(n_taps, cutoff=0.25):
    real_taps = normalize(hann_lowpass(n_taps, cutoff))
    q15_taps = to_q15(real_taps)
    return real_taps, q15_taps


def write_mem(path, q15_taps):
    with open(path, "w") as f:
        for i in range(len(q15_taps)):
            f.write(f"{q15_taps[i] & 0xFFFF:04x}\n")


COEFFS_8_REAL, COEFFS_8_Q15 = generate(8)
COEFFS_32_REAL, COEFFS_32_Q15 = generate(32)


if __name__ == "__main__":
    write_mem("../rtl/coeffs_8.mem", COEFFS_8_Q15)
    write_mem("../rtl/coeffs_32.mem", COEFFS_32_Q15)

    print("8-tap coefficients (Q1.15):", COEFFS_8_Q15)
    print("8-tap sum (should be ~32768):", sum(COEFFS_8_Q15))
    print("32-tap coefficients (Q1.15):", COEFFS_32_Q15)
    print("32-tap sum (should be ~32768):", sum(COEFFS_32_Q15))
