// Testbench for fir_filter. Reads decimal input/expected vectors,
// drives the filter, and checks each output bit-exact against expected.

`timescale 1ns / 1ps

module fir_filter_tb;

    localparam int DATA_W  = 16;
    localparam int MAX_LEN = 1024;

    // Change these three together to switch between the 8-tap and 32-tap records.
    // Paths are relative to the project root, resolved against the simulator's
    // current working directory -- see "Simulation Setup After Cloning" in the
    // README before running this from a fresh clone.
    localparam int    TAPS       = 32;
    localparam string COEFF_FILE = "rtl/coeffs_32.mem";
    localparam string INPUT_FILE    = "sim/input_32.txt";
    localparam string EXPECTED_FILE = "sim/expected_32.txt";

    // DUT connections
    logic                     clk;
    logic                     reset;
    logic                     in_valid;
    logic signed [DATA_W-1:0] in_sample;
    logic                     out_valid;
    logic signed [DATA_W-1:0] out_sample;

    // Instantiate the filter from fir_filter.sv
    fir_filter #(
        .N          (TAPS),
        .COEFF_FILE (COEFF_FILE)
    ) dut (
        .clk        (clk),
        .reset      (reset),
        .in_valid   (in_valid),
        .in_sample  (in_sample),
        .out_valid  (out_valid),
        .out_sample (out_sample)
    );

    // Clock: 10 ns period (100 MHz)
    initial clk = 0;
    always #5 clk = ~clk;

    // Storage for vectors read from files
    integer inputs   [MAX_LEN];
    integer expected [MAX_LEN];
    int     n_inputs;
    int     n_expected;

    // Read a decimal file into an array, return the count
   function int read_file(input string fname, output integer arr [MAX_LEN]);
        int fd, val, count;
        fd = $fopen(fname, "r");
        if (fd == 0) begin
            $display("ERROR: could not open %s", fname);
            $finish;
        end
        count = 0;
        while (!$feof(fd)) begin
            if ($fscanf(fd, "%d\n", val) == 1) begin
                arr[count] = val;
                count++;
            end
        end
        $fclose(fd);
        return count;
    endfunction

    int errors;
    int out_idx;

    initial begin
        // Load vectors
        n_inputs   = read_file(INPUT_FILE, inputs);
        n_expected = read_file(EXPECTED_FILE, expected);
        $display("Loaded %0d inputs, %0d expected outputs", n_inputs, n_expected);

        errors  = 0;
        out_idx = 0;

        // Reset
        reset     = 1;
        in_valid  = 0;
        in_sample = 0;
        @(posedge clk);
        @(posedge clk);
        reset = 0;

        // Drive all inputs, one per clock
        for (int i = 0; i < n_inputs; i++) begin
            @(posedge clk);
            in_valid  <= 1;
            in_sample <= inputs[i];
        end

        // Stop driving new samples
        @(posedge clk);
        in_valid <= 0;

        // Let the pipeline flush
        repeat (8) @(posedge clk);

        $display("Checked %0d outputs, %0d errors", out_idx, errors);
        if (errors == 0)
            $display("RESULT: PASS");
        else
            $display("RESULT: FAIL");

        $finish;
    end

    // Capture and check outputs whenever the filter says they're valid
    always @(posedge clk) begin
        if (out_valid) begin
            if (out_sample !== expected[out_idx]) begin
                $display("MISMATCH at %0d: got %0d, expected %0d",
                         out_idx, out_sample, expected[out_idx]);
                errors++;
            end
            out_idx++;
        end
    end

endmodule