"""SpaceWire behavioral testbench: FSM progression ErrorReset->Run, bounded FCT credits, Time-Code."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
fd = int(k.get("fifoDepth", 16))
tc = bool(k.get("timecode", True))

(out / f"Spacewire{label}Tb.bsv").write_text(f'''package Spacewire{label}Tb;

import ConfigReg::*;
import RegIf::*;
import Spacewire::*;

(* synthesize *)
module mkSpacewire{label}Tb(Empty);
  SpacewireIfc#(8, 32, {fd}) dut <- mkSpacewire(SpacewireCfg {{ timecode: {str(tc).title()} }});
  Reg#(Bit#(8)) step <- mkConfigReg(0);
  Reg#(Bool) bad <- mkReg(False);
  Reg#(Bool) irqObs <- mkConfigReg(False);

  rule obs_irq;
    irqObs <= dut.irq;
  endrule

  rule run;
    Bool failNow = False;
    case (step)
      0: noAction;
      1: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'hD, wstrb: 4'hF }}); // link_start + lp + irq_en
      end
      8: begin
        let st <- dut.regs.access(RegReq {{ addr: 8'h14, write: False, wdata: 0, wstrb: 4'hF }});
        if (st.rdata[2:0] != 3'd5 || st.rdata[13:8] > 6'd56 || st.rdata[13:8] == 0) begin
          $display("FAIL fsm st=%08h", st.rdata);
          failNow = True;
        end
      end
      9: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'h1A5, wstrb: 4'hF }}); // N-Char+EOP
      end
      10: begin
        if ({str(tc).title()}) begin
          let _ <- dut.regs.access(RegReq {{ addr: 8'h08, write: True, wdata: 32'h2A, wstrb: 4'hF }});
        end
      end
      12: begin
        let rx <- dut.regs.access(RegReq {{ addr: 8'h0C, write: False, wdata: 0, wstrb: 4'hF }});
        let rxtc <- dut.regs.access(RegReq {{ addr: 8'h10, write: False, wdata: 0, wstrb: 4'hF }});
        if (!irqObs || rx.rdata[9:0] != 10'h1A5 || ({str(tc).title()} && rxtc.rdata != 32'h2A)) begin
          $display("FAIL spw rx=%08h tc=%08h irq=%b", rx.rdata, rxtc.rdata, irqObs);
          failNow = True;
        end
      end
      default: if (step >= 14) begin
        if (bad || failNow) $finish(1);
        else begin $display("PASS SpacewireTb"); $finish(0); end
      end
    endcase
    if (failNow) bad <= True;
    step <= step + 1;
  endrule
endmodule

endpackage
''', encoding="utf-8")
