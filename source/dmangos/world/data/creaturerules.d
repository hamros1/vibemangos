/// The rules some of 3.3.5a's creatures live by (`creature_rule`, `creature_rule_condition`, `creature_rule_text`):
/// read once, then only looked up (`dmangos.scripting.rulebook`).
module dmangos.world.data.creaturerules;

import dmangos.mysql : MySqlConnection;
import dmangos.log;
import dmangos.scripting.api : Location;
import dmangos.scripting.rulebook;

/// See the module documentation.
final class CreatureRules : RuleBook
{
    private CreatureRule[][uint] ofCreature, ofSpawn, ofTrigger, ofObject, lists;
    private CreatureRule[][ulong] groups;
    private uint[][ulong] texts;

    private static ulong both(uint a, uint b) pure nothrow @nogc @safe { return ulong(a) << 32 | b; }

    const(CreatureRule)[] rulesOf(uint creature, uint spawn)
    {
        if (auto own = spawn in ofSpawn)
            return *own;
        return ofCreature.get(creature, null);
    }

    const(CreatureRule)[] trigger(uint id) { return ofTrigger.get(id, null); }
    const(CreatureRule)[] object(uint entry) { return ofObject.get(entry, null); }
    const(CreatureRule)[] list(uint id) { return lists.get(id, null); }
    const(CreatureRule)[] group(uint creature, uint group) { return groups.get(both(creature, group), null); }
    const(uint)[] lines(uint creature, uint group) { return texts.get(both(creature, group), null); }

    /// Reads them all; null if the database has none.
    static CreatureRules load(MySqlConnection world)
    {
        import std.conv : to;

        auto book = new CreatureRules;
        const terms = conditions(world);
        size_t count;
        foreach (row; world.query!("SELECT kind, owner, id, link, event, phases, chance, flags, when_1, when_2, when_3, "
                ~ "when_4, when_5, action, what_1, what_2, what_3, what_4, what_5, what_6, target, whom_1, whom_2, "
                ~ "whom_3, whom_4, x, y, z, orientation FROM creature_rule ORDER BY kind, owner, id")())
        {
            const kind = row.get!string(0);
            const owner = row.get!uint(1);
            CreatureRule r;
            r.id = row.get!uint(2);
            r.link = row.get!uint(3);
            const target = row.get!uint(20);
            if (target > RuleTarget.max)
            {
                warning!"creature_rule %s %s rule %s: no target %s"(kind, owner, r.id, target);
                continue;
            }
            r.event = cast(RuleEvent) row.get!ubyte(4);
            r.phases = row.get!uint(5);
            r.chance = row.get!ubyte(6);
            r.flags = row.get!uint(7);
            foreach (i, ref value; r.when)
                value = row.get!uint(8 + i);
            r.action = cast(RuleAction) row.get!ubyte(13);
            foreach (i, ref value; r.what)
                value = row.get!uint(14 + i);
            r.target = cast(RuleTarget) target;
            foreach (i, ref value; r.whom)
                value = row.get!uint(21 + i);
            r.at = Location(row.get!float(25), row.get!float(26), row.get!float(27), row.get!float(28));
            r.conditions = terms.get(kind ~ " " ~ owner.to!string ~ " " ~ r.id.to!string, null);
            ++count;
            switch (kind)
            {
            case "creature": book.ofCreature[owner] ~= r; break;
            case "spawn": book.ofSpawn[owner] ~= r; break;
            case "trigger": book.ofTrigger[owner] ~= r; break;
            case "object": book.ofObject[owner] ~= r; break;
            case "list": book.lists[owner] ~= r; break;
            case "group": book.groups[both(owner, r.link)] ~= r; break;
            default: warning!"creature_rule: no kind %s"(kind);
            }
        }
        if (!count)
            return null;
        foreach (row; world.query!("SELECT creature_def_id, text_group, broadcast_text_id FROM creature_rule_text "
                ~ "ORDER BY creature_def_id, text_group, position")())
            book.texts[both(row.get!uint(0), row.get!uint(1))] ~= row.get!uint(2);
        info!"loaded %s rules of %s creatures"(count, book.ofCreature.length + book.ofSpawn.length);
        return book;
    }

    private static RuleCondition[][string] conditions(MySqlConnection world)
    {
        import std.conv : to;

        RuleCondition[][string] terms;
        foreach (row; world.query!("SELECT kind, owner, rule, alternative, type, of_self, negative, value_1, value_2, "
                ~ "value_3 FROM creature_rule_condition ORDER BY kind, owner, rule, position")())
            terms[row.get!string(0) ~ " " ~ row.get!uint(1).to!string ~ " " ~ row.get!uint(2).to!string] ~= RuleCondition(
                row.get!ubyte(3), row.get!ubyte(4), row.get!ubyte(5) != 0, row.get!ubyte(6) != 0,
                [row.get!uint(7), row.get!uint(8), row.get!uint(9)]);
        return terms;
    }
}
