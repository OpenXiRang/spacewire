package Spacewire;

import ConfigReg::*;
import RegIf::*;
import SpacewireRegs::*;

typedef struct {
  Bool timecode;
} SpacewireCfg;

interface SpacewireIfc#(numeric type aw, numeric type dw, numeric type fifoDepth);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
endinterface

module mkSpacewire#(SpacewireCfg cfg)(SpacewireIfc#(aw, dw, fifoDepth))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw), Add#(_w0, 32, dw));

  SpacewireRegsIfc#(aw, dw) r <- mkSpacewireRegs;

  Integer nDepth = valueOf(fifoDepth);
  // 0=ErrorReset, 1=ErrorWait, 2=Ready, 3=Started, 4=Connecting, 5=Run
  Reg#(Bit#(3))  fsmR    <- mkConfigReg(0);
  Reg#(Bit#(6))  credR   <- mkConfigReg(0);
  Reg#(Bit#(10)) rxChrR  <- mkConfigReg(0);
  Reg#(Bit#(8))  rxTcR   <- mkConfigReg(0);
  Reg#(Bool)     rxValR  <- mkConfigReg(False);

  Reg#(Bool)     txP[2]  <- mkCReg(2, False);
  Reg#(Bit#(10)) txV[2]  <- mkCReg(2, 0);
  Reg#(Bool)     tcP[2]  <- mkCReg(2, False);
  Reg#(Bit#(8))  tcV[2]  <- mkCReg(2, 0);

  Bool linkEn = (r.ctrl[0] == 1'b1) || (r.ctrl[1] == 1'b1);

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_regs;
    Bit#(16) nd16 = fromInteger(nDepth);
    r.arch_id_in(32'h0600_0076);
    r.cap_in({ 15'b0, pack(cfg.timecode), nd16 });
    r.version_in(32'h0001_0000);
    r.rx_data_in({ 21'b0, pack(rxValR), rxChrR });
    r.rx_tc_in(cfg.timecode ? zeroExtend(rxTcR) : 0);
    r.sts_in({ 16'b0, pack(rxValR), 1'b0, credR, 5'b0, fsmR });
  endrule

  rule step_spw;
    if (!linkEn) begin
      fsmR   <= 0;
      credR  <= 0;
      rxValR <= False;
    end else if (fsmR < 3'd5) begin
      fsmR <= fsmR + 1;
      if (fsmR == 3'd4) credR <= 6'd8; // initial FCT grants 8 credits
    end else begin
      if (txP[0]) begin
        txP[0] <= False;
        if (credR > 0 && r.ctrl[2] == 1'b1) begin
          rxChrR <= txV[0];
          rxValR <= True;
          Bit#(6) afterSpend = credR - 1;
          // Replenish bounded <= 56 upon loopback credit return
          credR  <= (afterSpend + 6'd1 <= 6'd56) ? (afterSpend + 6'd1) : 6'd56;
        end
      end
      if (cfg.timecode && tcP[0]) begin
        tcP[0] <= False;
        rxTcR  <= tcV[0];
      end
    end
  endrule

  interface RegIf regs;
    method ActionValue#(RegRsp#(dw)) access(RegReq#(aw, dw) req);
      Bit#(8) a = truncate(req.addr);
      if (req.write) begin
        Bit#(32) v = truncate(req.wdata);
        if (a == 8'h04) begin
          txP[1] <= True;
          txV[1] <= v[9:0];
        end else if (a == 8'h08 && cfg.timecode) begin
          tcP[1] <= True;
          tcV[1] <= v[7:0];
        end
      end
      let rsp <- r.regs.access(req);
      return rsp;
    endmethod
  endinterface

  method Bool irq = rxValR && (r.ctrl[3] == 1'b1);
endmodule

endpackage
