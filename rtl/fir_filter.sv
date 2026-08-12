// 8-tap fixed-point FIR filter (Q1.15), combinational multiply-accumulate.
// One input sample per clock, one output sample per clock.

module fir_filter #(
    parameter int    N          = 32,    // number of taps
    parameter int    DATA_W     = 16,   // input/output width
    parameter int    COEFF_W    = 16,   // coefficient width
    parameter int    Q          = 15,   // fraction bits (Q1.15)
    parameter string COEFF_FILE = "rtl/coeffs_32.mem"
)(
    input  logic                     clk,
    input  logic                     reset,
    input  logic                     in_valid,
    input  logic signed [DATA_W-1:0] in_sample,
    output logic                     out_valid,
    output logic signed [DATA_W-1:0] out_sample
);

    // Coefficients loaded from COEFF_FILE (Q1.15 hex, one per line, generated
    // by model/gen_coeffs.py). Swap COEFF_FILE + N together to switch taps.
    //
    // COEFF_FILE is relative to the project root, which $readmemh resolves
    // against the simulator/synthesizer's current working directory -- NOT
    // this file's location. See "Simulation Setup After Cloning" in the
    // README for how to point Vivado's working directory at the project
    // root, or the more robust alternative of adding the .mem files as
    // Vivado project sources and using bare filenames instead.
    logic signed [COEFF_W-1:0] coeffs [N];
    initial $readmemh(COEFF_FILE, coeffs);

    // Delay line: holds the last N samples
    logic signed [DATA_W-1:0] shift_reg [N];

    // Sequential: shift new sample in on each valid clock
    always_ff @(posedge clk) begin
        if (reset) begin
            for (int k = 0; k < N; k++)
                shift_reg[k] <= '0;
            out_valid <= 1'b0;
        end else begin
            if (in_valid) begin
                shift_reg[0] <= in_sample;
                for (int k = 1; k < N; k++)
                    shift_reg[k] <= shift_reg[k-1];
            end
            out_valid <= in_valid;
        end
    end

    // Combinational: multiply-accumulate the full delay line
    // Accumulator is wide enough to hold N products with no overflow:
    //   product = DATA_W + COEFF_W bits; sum of N needs +log2(N) bits
    localparam int ACC_W = DATA_W + COEFF_W + $clog2(N);
    logic signed [ACC_W-1:0] acc;

    always_comb begin
        acc = '0;
        for (int k = 0; k < N; k++)
            acc = acc + shift_reg[k] * coeffs[k];
    end

    // Rescale and saturate to output width
    logic signed [ACC_W-1:0] acc_shifted;
    always_comb begin
        acc_shifted = acc >>> Q;   // arithmetic right shift, keeps sign

        if (acc_shifted > 32767)
            out_sample = 16'sd32767;
        else if (acc_shifted < -32768)
            out_sample = -16'sd32768;
        else
            out_sample = acc_shifted[DATA_W-1:0];
    end

endmodule