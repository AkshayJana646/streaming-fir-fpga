# Design Notes

Technical detail behind the design decisions in this project, beyond what the
top-level [README](../README.md) covers.

## 1. Fixed-Point Format: Q1.15

Samples and coefficients are represented in Q1.15: a 16-bit signed integer
with 1 integer bit (the sign) and 15 fractional bits. The represented value
is `raw / 32768`, giving:

- **Range:** `[-1.0, 1.0)` — exactly `-32768/32768` to `32767/32768`
- **Resolution:** `1/32768 ≈ 3.05e-5`

16 bits was chosen because it's a natural width for DSP48E1 multiplier inputs
(the DSP48E1's A/B ports are 25x18-bit, so a 16x16 multiply maps cleanly with
headroom) and because Q1.15 covers a normalized signal range without needing
a separate scaling step.

Fixed-point was chosen over floating-point because the target is FPGA fabric
with dedicated fixed-point multiply-accumulate hardware (DSP48E1 slices).
Floating-point arithmetic on an FPGA either burns significant LUT/FF resources
implementing an FP ALU, or requires a hardened FP unit the target device
doesn't have. For a signal chain where the dynamic range is known and bounded
in advance, fixed-point gets bit-exact, reproducible results at a fraction of
the area and with fully static timing.

## 2. Bit Growth and the Accumulator

Each tap computes `sample × coefficient`, both Q1.15. Multiplying two Q1.15
values produces a Q2.30 result: 32 bits, of which the top bit is a sign-extended
guard bit from the multiplication. Summing `N` such products can grow the
magnitude by up to a factor of `N`, which needs `log2(N)` additional guard
bits to represent without overflow.

The accumulator is therefore sized as:

```
ACC_W = DATA_W + COEFF_W + $clog2(N)
      = 16 + 16 + $clog2(N)
```

All `N` products are summed into this widened accumulator, so no intermediate
sum can overflow regardless of tap count or coefficient values.

To bring the result back to Q1.15 for output, the accumulator is:

1. **Arithmetic right-shifted by 15** (`>>> 15`) — undoes the Q2.30 scaling
   from the multiply, preserving sign.
2. **Saturated to 16 bits** — clamped to `[-32768, 32767]` rather than
   wrapping, so a transient overflow (e.g. from an adversarial input sequence)
   degrades gracefully instead of producing a wildly wrong sample.

## 3. Coefficient Design

Coefficients are a Hann-windowed low-pass FIR design, not a flat moving
average: a windowed-sinc low-pass response is multiplied by a Hann window
to control stopband ripple, then the tap values are normalized so they sum
to 1.0 (unity DC gain — a constant input passes through unattenuated).

This gives asymmetric-looking but deliberately shaped tap weights (e.g. the
8-tap set is `[0, 971, 5256, 10156, 10156, 5256, 971, 0]` in Q1.15), in
contrast to a moving average where every tap has the same weight.

Coefficients are generated once, in Python (`model/gen_coeffs.py`), and
written to `.mem` files (`rtl/coeffs_8.mem`, `rtl/coeffs_32.mem`) as Q1.15 hex,
one value per line. The RTL loads the same file at elaboration time via
`$readmemh`, and the vector generator (`model/gen_vectors.py`) imports the
same Q1.15 values directly from `gen_coeffs.py`. There is exactly one place
coefficients are computed — the Python model and the hardware cannot drift
out of sync, because they're never independently authored.

## 4. Key Finding: Constant Fmax Across Tap Counts

The central result of scaling this design from 8 to 32 taps: **Fmax did not
drop**. Both configurations close timing at ~500 MHz, with an identical
1.278 ns critical path (`shift_reg` register → DSP48E1 input).

The naive expectation is that a wider multiply-accumulate means a longer
combinational path — more products to sum before the result is valid — and
therefore a lower Fmax as `N` grows. That's true for a MAC built as a single
combinational adder tree with no pipelining. It is not what Vivado builds
here.

Instead, Vivado maps the multiply-accumulate onto a **systolic DSP48E1
cascade**. Each DSP48E1 slice performs one tap's multiply-add and forwards
its partial sum to the next slice over the dedicated `PCIN`/`PCOUT` cascade
path, which is itself registered inside the DSP fabric. Because every stage
of the cascade is separately registered, the timing-critical path is a single
register-to-DSP hop, not a chain spanning all `N` taps. Adding more taps adds
more pipeline stages, not more combinational depth — latency increases
slightly, but the clock-limiting path stays the same length.

A second effect compounds this: the delay-line registers (`shift_reg`) are
absorbed directly into the DSP48E1's own input registers rather than
implemented as separate slice flip-flops feeding a DSP. This removes a
register-to-register hop between the shift register and the multiplier that
would otherwise sit on the critical path.

This was confirmed two ways:

- **Synthesis log** — cascade multiply-accumulate operations reported as
  `PCIN+A*B`, and explicit "register absorbed into DSP" messages for the
  delay-line flip-flops.
- **Timing report** — the reported critical path is `shift_reg` register →
  DSP48E1 with a 1.278 ns data path delay, identical for both the 8-tap and
  32-tap builds (see `reports/timing_8tap.txt` and `reports/timing_32tap.txt`).

The practical takeaway: for a fully-parallel FIR on a device with DSP
cascade support, tap count primarily costs DSP slices and pipeline latency,
not maximum clock frequency, up to the point where the design either runs
out of DSP columns to cascade through or hits routing/fanout limits elsewhere
in the design.

## 5. Verification Approach

Correctness is defined by a floating-point Python reference model
(`model/fir_reference.py`), which computes the FIR sum directly with no
fixed-point effects. This is the specification the hardware is checked
against, not the other way around.

Test vectors are generated in three stages of increasing complexity:

1. **Impulse response** — a single nonzero sample followed by zeros. Because
   convolving an impulse with the filter reproduces the coefficients
   themselves at the output, this is the most direct check: if the impulse
   response doesn't exactly match the coefficient set, the tap ordering,
   indexing, or loading is wrong, and it's isolated to a single cause before
   moving on to less diagnostic inputs.
2. **Step response** — a constant input, exercising accumulator settling
   behavior and confirming unity DC gain (steady-state output should
   converge to the input level).
3. **Random input** — pseudo-random samples across the valid input range,
   exercising general-case behavior, including saturation paths.

For each vector set, `model/gen_vectors.py` computes expected outputs using
the same fixed-point arithmetic the hardware uses (Q1.15 multiply, widened
accumulate, arithmetic shift, saturate) — not the floating-point reference —
so a match confirms bit-exact fixed-point equivalence, not just approximate
agreement.

A self-checking SystemVerilog testbench (`tb/fir_filter_tb.sv`) drives each
input vector into the DUT one sample per clock and compares every output
sample against the expected value with `!==` (exact bit comparison,
`x`/`z`-sensitive). Both the 8-tap and 32-tap configurations pass all vector
sets with zero mismatches.
