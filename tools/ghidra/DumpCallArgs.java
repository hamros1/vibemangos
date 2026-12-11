// For each CALL: its target, and the operands of the up to 8 instructions before it in its block that put a value
// (push, mov to a register or to [esp+n]): small constants (possible opcodes) and addresses of functions.
// Writes one line per call with at least one small constant: caller, call address, target, then kind:value pairs.
import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.*;
import ghidra.program.model.address.*;
import ghidra.program.model.scalar.Scalar;
import java.io.*;

public class DumpCallArgs extends GhidraScript {
    @Override
    public void run() throws Exception {
        String[] args = getScriptArgs();
        PrintWriter out = new PrintWriter(new FileWriter(args[0]));
        Listing listing = currentProgram.getListing();
        FunctionManager fm = currentProgram.getFunctionManager();
        InstructionIterator it = listing.getInstructions(true);
        while (it.hasNext() && !monitor.isCancelled()) {
            Instruction call = it.next();
            if (!call.getFlowType().isCall())
                continue;
            Address[] flows = call.getFlows();
            String target = flows.length > 0 ? flows[0].toString() : "indirect";
            StringBuilder sb = new StringBuilder();
            boolean small = false;
            Instruction prev = call.getPrevious();
            for (int n = 0; n < 8 && prev != null; n++, prev = prev.getPrevious()) {
                if (prev.getFlowType().isCall() || prev.getFlowType().isJump() || prev.getFlowType().isTerminal())
                    break;
                String m = prev.getMnemonicString().toLowerCase();
                if (!m.equals("push") && !m.equals("mov"))
                    continue;
                int op = m.equals("push") ? 0 : 1;
                if (prev.getNumOperands() <= op)
                    continue;
                String dest = m.equals("push") ? "push" : prev.getDefaultOperandRepresentation(0).toLowerCase();
                Object[] objs = prev.getOpObjects(op);
                if (objs.length != 1)
                    continue;
                if (objs[0] instanceof Scalar) {
                    long v = ((Scalar) objs[0]).getUnsignedValue();
                    Function f = v > 0x400000 ? fm.getFunctionAt(toAddr(v)) : null;
                    if (f != null)
                        sb.append(" ").append(n).append(":").append(dest).append(":F").append(Long.toHexString(v));
                    else if (v < 0x800) {
                        sb.append(" ").append(n).append(":").append(dest).append(":I").append(Long.toHexString(v));
                        small = true;
                    }
                } else if (objs[0] instanceof Address) {
                    Function f = fm.getFunctionAt((Address) objs[0]);
                    if (f != null)
                        sb.append(" ").append(n).append(":").append(dest).append(":F").append(objs[0].toString());
                }
            }
            if (!small)
                continue;
            Function caller = fm.getFunctionContaining(call.getAddress());
            out.println((caller == null ? "none" : caller.getEntryPoint().toString()) + " " + call.getAddress() + " "
                + target + sb);
        }
        out.close();
    }
}
