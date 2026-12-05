// SPDX-License-Identifier: Apache-2.0
// Simulation only: checks the assumption of sram_fpga.v that the core never reads and writes in the same cycle.
`ifdef SIM
module tb_check;
    always @(posedge tb.user_project.chip.u.m_mem.u_mem.A_CLK)
        if (tb.user_project.chip.u.m_mem.u_mem.A_MEN & tb.user_project.chip.u.m_mem.u_mem.A_WEN & tb.user_project.chip.u.m_mem.u_mem.A_REN) begin
            $display("tb_check: SRAM read and write in the same cycle at %0t", $time);
            $fatal(1);
        end
endmodule
`endif
