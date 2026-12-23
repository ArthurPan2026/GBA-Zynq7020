module pause_boundary_formal(input clk, enabled, request, boundary, dma, maintenance,
                             issue, completion, retired);
  wire hold, acknowledged;
  gba_pause_boundary dut(.*);
  reg valid=0;
  always @(posedge clk) begin
    valid <= 1;
    assert(!acknowledged || hold);
    if (valid) begin
      if (!$past(enabled && request)) assert(!hold && !acknowledged);
      if (hold && !$past(hold)) assert($past(boundary && !dma && !maintenance));
      if ($past(enabled && request && acknowledged)) assert(acknowledged && hold);
      if (acknowledged && !$past(acknowledged))
        assert($past(hold && !dma && !issue && !retired));
    end
    cover(acknowledged);
  end
endmodule
