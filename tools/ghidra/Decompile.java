// Decompiles the functions at the given addresses (and, with "callers:ADDR", every function calling ADDR) into a file.
// args: OUT ADDR...
import ghidra.app.script.GhidraScript;
import ghidra.app.decompiler.*;
import ghidra.program.model.listing.*;
import ghidra.program.model.symbol.*;
import ghidra.program.model.address.*;
import java.io.*;
import java.util.*;

public class Decompile extends GhidraScript {
    @Override
    public void run() throws Exception {
        String[] args = getScriptArgs();
        PrintWriter out = new PrintWriter(new FileWriter(args[0]));
        DecompInterface d = new DecompInterface();
        d.openProgram(currentProgram);
        FunctionManager fm = currentProgram.getFunctionManager();
        LinkedHashSet<Function> todo = new LinkedHashSet<>();
        for (int i = 1; i < args.length; i++) {
            if (args[i].startsWith("callers:")) {
                for (Reference r : getReferencesTo(toAddr(args[i].substring(8)))) {
                    Function f = fm.getFunctionContaining(r.getFromAddress());
                    if (f != null && r.getReferenceType().isCall())
                        todo.add(f);
                }
            } else {
                Function f = fm.getFunctionAt(toAddr(args[i]));
                if (f == null) {
                    disassemble(toAddr(args[i]));
                    f = createFunction(toAddr(args[i]), null);
                }
                if (f != null)
                    todo.add(f);
            }
        }
        for (Function f : todo) {
            DecompileResults r = d.decompileFunction(f, 60, monitor);
            out.println("// ==== " + f.getEntryPoint() + " " + f.getName());
            out.println(r.decompileCompleted() ? r.getDecompiledFunction().getC() : "// failed: " + r.getErrorMessage());
        }
        out.close();
    }
}
