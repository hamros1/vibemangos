/// Prints this build's `Opcode` members with their values (`NAME 0xVALUE`), for `opcode_gaps.py` and `cmsg_gaps.py`
/// (docs/research/client-gaps.md): `dmd -version=Have_dmangos [-version=ClientTbc|ClientWotlk] -Isource
/// -i=dmangos.world.session.opcodes -i=dmangos.clientversion tools/ghidra/opcode_dump.d`.
import std.stdio : writefln;
import dmangos.world.session.opcodes : Opcode;

void main()
{
    foreach (m; __traits(allMembers, Opcode))
        writefln("%s 0x%03X", m, cast(uint) __traits(getMember, Opcode, m));
}
