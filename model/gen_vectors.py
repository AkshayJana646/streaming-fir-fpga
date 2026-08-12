# gen_vectors.py
# Generates FIR filter test vectors in Q1.15 fixed-point for the SystemVerilog testbench.
# Coefficients come from gen_coeffs.py, the single source of truth shared with the RTL.

import random
import sys
from gen_coeffs import COEFFS_8_Q15, COEFFS_32_Q15

Q = 15
SCALE = 2 ** Q
INT_MIN = -32768
INT_MAX = 32767


def to_q15(real_value):
    return int(round(real_value * SCALE))


def clamp16(v):
    return max(INT_MIN, min(INT_MAX, v))


def impulse(length=16):
    x = [to_q15(0.5)]
    for i in range(length - 1):
        x.append(0)
    return x


def step(length=16):
    x = []
    for i in range(length):
        x.append(to_q15(0.5))
    return x


def random_input(length=32, seed=1):
    random.seed(seed)
    x = []
    for i in range(length):
        x.append(clamp16(to_q15(random.uniform(-0.9, 0.9))))
    return x


def fir_fixed(x, coeffs):
    # Q1.15 * Q1.15 -> Q2.30, accumulate, shift back to Q1.15, saturate
    N = len(coeffs)
    y = []
    for i in range(len(x)):
        acc = 0
        for j in range(N):
            if i - j >= 0:
                acc += x[i - j] * coeffs[j]
        y.append(clamp16(acc >> Q))
    return y


def write_lines(path, values):
    with open(path, "w") as f:
        for i in range(len(values)):
            f.write(f"{values[i]}\n")


if __name__ == "__main__":
    taps = int(sys.argv[1]) if len(sys.argv) > 1 else 8

    if taps == 8:
        COEFFS = COEFFS_8_Q15
    elif taps == 32:
        COEFFS = COEFFS_32_Q15
    else:
        raise ValueError("taps must be 8 or 32")

    x = impulse()
    expected = fir_fixed(x, COEFFS)

    # Tagged record for this tap count, kept alongside the other one
    write_lines(f"../sim/input_{taps}.txt", x)
    write_lines(f"../sim/expected_{taps}.txt", expected)

    # Active vectors the default testbench reads
    write_lines("../sim/input.txt", x)
    write_lines("../sim/expected.txt", expected)

    print(f"{taps}-tap coefficients:", COEFFS)
    print("Input:      ", x)
    print("Expected:   ", expected)
