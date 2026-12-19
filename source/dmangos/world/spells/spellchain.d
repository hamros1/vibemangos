/// The walk from one chained spell target to the next.
module dmangos.world.spells.spellchain;

import dmangos.world.objects.movement : Position;

/// One jump of a chained spell: its target, where it stands, and the node it is on (0: this one).
struct SpellJump
{
    ulong target;
    Position position;
    ushort peer;
}

/// Choose up to `count` further targets from each previous jump's position, with each chosen target visited once.
package(dmangos.world) auto followSpellChain(alias recordJump, Next)(SpellJump first, uint count, scope Next nextTarget)
{
    auto chain = [recordJump(first)];
    bool[ulong] visited = [first.target: true];
    auto at = first.position;
    foreach (_; 0 .. count)
    {
        auto next = nextTarget(at, visited);
        if (!next.target)
            break;
        chain ~= recordJump(next);
        visited[next.target] = true;
        at = next.position;
    }
    return chain;
}
