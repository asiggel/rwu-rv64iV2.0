// cc_rst_sync.sv
`timescale 1ns/1ps

// Reset synchronizer: asserts asynchronously with rst_i, releases rst_o two
// clk_i edges after rst_i is released. rst_i comes from a pad and is released
// at any time; fed directly to the flip-flops, a release close to a clock edge
// violated recovery on some of them while others left reset a cycle earlier
// (post-route GLS, max SDF: ~400 recovery violations, CPU did not start).
module cc_rst_sync ( input  logic clk_i,
                     input  logic rst_i,   // asynchronous, active high
                     output logic rst_o    // released synchronously to clk_i
                   );

  // sync_r[1] is the asynchronous reset of the design while sync_r is
  // clocked synchronously: that is the purpose of a reset synchronizer.
  /* verilator lint_off SYNCASYNCNET */
  logic [1:0] sync_r;
  /* verilator lint_on SYNCASYNCNET */

  assign rst_o = sync_r[1];

  always_ff @(posedge clk_i, posedge rst_i)
  begin
    if (rst_i)
      sync_r <= 2'b11;
    else
      sync_r <= {sync_r[0], 1'b0};
  end

endmodule : cc_rst_sync
