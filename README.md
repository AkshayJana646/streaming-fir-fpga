# Pipelined Fixed-Point FIR Filter (SystemVerilog, Zynq-7020)

A parameterized finite impulse response (FIR) filter implemented in SystemVerilog,
verified bit-exact against a Python reference model, and synthesized with timing
closure on a Xilinx Zynq-7020. Scaled from 8 to 32 taps to study how tap count
affects timing and resource usage.

## Overview

The filter computes a streaming weighted sum of recent input samples — one input
per clock, one output per clock — using Q1.15 fixed-point arithmetic. Coefficients
are a Hann-windowed low-pass design, generated in Python and loaded into hardware
via `$readmemh`, keeping the software model and the RTL in sync from a single source.

## Results

| Metric      | 8-tap        | 32-tap       |
|-------------|--------------|--------------|
| Simulation  | PASS         | PASS         |
| Fmax        | ~500 MHz     | ~500 MHz     |
| WNS @100MHz | +8.005 ns    | +8.005 ns    |
| DSP48E1     | 6 / 220      | 30 / 220     |
| Flip-flops  | 81           | 465          |
| LUTs        | 29           | 31           |
| BRAM        | 0            | 0            |

Target device: Xilinx xc7z020clg484-1 (Zynq-7020). Verified through behavioral
simulation and synthesis; board deployment is out of scope.

## Key Finding: Constant Fmax Across Tap Counts

Scaling from 8 to 32 taps did not reduce Fmax — both close timing at ~500 MHz.
Vivado maps the multiply-accumulate onto a systolic DSP48E1 cascade: each DSP
performs a multiply-add and passes the partial sum to the next through a dedicated
registered cascade path (`PCIN`). Because each stage is separately registered, the
critical path stays a single register-to-DSP hop regardless of tap count, rather
than a long combinational adder chain. The delay-line registers are absorbed into
the DSP input registers, tightening it further. This is why a naive "more taps =
slower" expectation does not hold: the tool pipelines the datapath automatically.

Confirmed by reading the synthesis log (`PCIN+A*B` cascade operations, "register
absorbed into DSP" messages) and the timing report, where the critical path was a
single 1.278 ns register-to-DSP hop — identical for both tap counts.

## Design

- **Format:** Q1.15 fixed-point (16-bit, 15 fractional bits)
- **Coefficients:** Hann-windowed low-pass, normalized to unity DC gain
- **Datapath:** delay line → per-tap multiply → accumulate → arithmetic
  right-shift by 15 (Q2.30 → Q1.15) → saturate to 16 bits
- **Bit growth:** products accumulate in a widened register
  (`DATA_W + COEFF_W + $clog2(N)`) to prevent overflow before rescaling
- **Interface:** streaming, one sample per clock, with input/output valid handshake

## Verification

A Python reference model (`fir_reference.py`) defines correct behavior. A vector
generator (`gen_vectors.py`) produces test inputs — impulse, step, and random —
and computes expected outputs in the same fixed-point arithmetic the hardware uses.
A self-checking SystemVerilog testbench feeds these vectors to the RTL and compares
every output bit-exact against expected. Both tap counts pass all vectors.

## Repository Structure

```
model/    fir_reference.py   float golden reference
          gen_coeffs.py      Hann-window coefficient design -> Q1.15 -> .mem files
          gen_vectors.py     test vector generation (imports coeffs from gen_coeffs.py)
rtl/      fir_filter.sv      parameterized FIR filter (N, COEFF_FILE)
          coeffs_8.mem       8-tap coefficients, Q1.15 hex
          coeffs_32.mem      32-tap coefficients, Q1.15 hex
tb/       fir_filter_tb.sv   self-checking testbench
sim/      generated input/expected vectors (per tap count and "active" copies)
reports/  synthesis and timing reports
```

`gen_coeffs.py` is the single source of truth for coefficients: it is the only
place that produces `.mem` files, and `gen_vectors.py` imports the same Q1.15
values it writes to hardware, so the Python model and the RTL cannot silently
diverge.

## Tools

- **Python (NumPy)** — reference model, coefficient design, test vector generation
- **SystemVerilog** — RTL and self-checking testbench
- **Vivado** — behavioral simulation, synthesis, implementation, timing/utilization reporting

No MATLAB.

## Simulation Setup After Cloning

`rtl/fir_filter.sv` (`COEFF_FILE`) and `tb/fir_filter_tb.sv` (`COEFF_FILE`,
`INPUT_FILE`, `EXPECTED_FILE`) reference the `.mem`/`.txt` data files as paths
relative to the project root (e.g. `"rtl/coeffs_32.mem"`, `"sim/input_32.txt"`).
`$readmemh` and `$fopen` resolve these against the simulator's **current
working directory at elaboration/runtime — not the location of the `.sv`
file that contains them.**

That distinction matters because Vivado's default project-mode behavioral
simulation does not run from the project root: it runs from a generated,
version-dependent directory several levels deep
(`vivado/fir_filter/fir_filter.sim/sim_1/behav/xsim/`). A relative path that
assumes the working directory *is* the project root will fail to resolve
there unless you either:

1. **Point Vivado's simulation working directory at the project root** —
   in the GUI: Simulation Settings → set the "Compiled library location" /
   launch directory, or run simulation via a Tcl/batch script that `cd`s to
   the project root before invoking `xvlog`/`xelab`/`xsim`. Relative paths
   then resolve exactly as written, with zero extra source management. The
   tradeoff is that it's environment configuration living outside the repo —
   easy to forget, and it can silently break again if a future Vivado version
   changes its default simulation directory layout.

2. **(Recommended for a shared repo) Add the `.mem`/`.txt` files as Vivado
   project sources and switch to bare filenames** (`"coeffs_32.mem"`,
   `"input_32.txt"`, `"expected_32.txt"`). In the GUI: Add Sources → Add or
   Create Simulation Sources (for the `.txt` vectors) and Add or Create
   Design Sources (for the `.mem` coefficient files, since `fir_filter.sv`
   needs them for synthesis too) → check "Copy sources into project". Vivado
   then places a copy of each file alongside the compiled design in whatever
   directory it actually runs from, for both simulation and synthesis, so
   the working directory never matters. This is the standard Xilinx-recommended
   pattern for `$readmemh` init files and is the most robust choice for a repo
   that will be cloned and opened by other people or newer Vivado versions.
   The cost is a one-time manual "Add Sources" step after cloning, and
   remembering to re-add/refresh a file if `gen_coeffs.py` or `gen_vectors.py`
   regenerates it with different content.

If you regenerate coefficients or vectors (step 1–2 below) after already
using option 2, re-run "Add Sources" (or Vivado's "Refresh Hierarchy") so the
project's copies pick up the new content — Vivado does not watch the
original files for changes.

## How to Reproduce

1. Generate coefficients and `.mem` files (writes `rtl/coeffs_8.mem`, `rtl/coeffs_32.mem`):
   ```
   cd model
   python gen_coeffs.py
   ```
2. Generate test vectors for the tap count you want to check:
   ```
   python gen_vectors.py 8
   ```
   (or `python gen_vectors.py 32`) — writes `sim/input_8.txt` / `sim/expected_8.txt`
   (or the `_32` pair) plus the "active" `sim/input.txt` / `sim/expected.txt`.
3. In `tb/fir_filter_tb.sv`, set `TAPS`, `COEFF_FILE`, `INPUT_FILE`, and
   `EXPECTED_FILE` to the matching 8-tap or 32-tap record. See
   "Simulation Setup After Cloning" above if this is a fresh clone —
   `$readmemh`/`$fopen` need Vivado's working directory (or its project
   sources) set up first.
4. In Vivado, run behavioral simulation and confirm the testbench prints
   `RESULT: PASS`.
5. Run synthesis and implementation.
6. In the Tcl console (or Reports menu), generate and save the reports used above:
   ```
   report_timing_summary -file reports/timing_<N>tap.rpt
   report_utilization    -file reports/utilization_<N>tap.rpt
   ```
7. Repeat steps 2–6 for the other tap count.
