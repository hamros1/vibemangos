/// What Halion's heroic meteors leave behind, and the guardian Baltharus kept from the tree's heart.
module dmangos.content.rubysanctuminfernos;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint blazingAura = 75_885, ember = 40_683;

    immutable SpellRule[] spellRules = [SpellRule(blazingAura, pulsesOnCreature: true)];

    /// Heroic with 25 players: the crater gives birth to an inferno; embers rise along the burning ground and grow
    /// near its heat.
    @creature("npc_wrath_living_inferno")
    struct LivingInferno
    {
        enum Step : ubyte { embers }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(blazingAura, triggered: true);
            me.zoneCombat();
            steps.after(Step.embers, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            import std.math : cos, PI, sin;

            // Their number and circle are estimates.
            enum count = 10;
            foreach (i; 0 .. count)
            {
                const angle = 2 * PI * i / count;
                Location at = me.location;
                at.x += 15 * cos(angle);
                at.y += 15 * sin(angle);
                me.summon(ember, at, 0, me.victim);
            }
        }

        // Nothing is left to fight: the fire goes out.
        void on(ref CreatureContext me, const ref Reset e) { me.despawn(1); }
    }

    @creature("npc_wrath_living_ember")
    struct LivingEmber
    {
        void on(ref CreatureContext me, const ref Spawned e) { me.zoneCombat(); }
        void on(ref CreatureContext me, const ref Reset e) { me.despawn(1); }
    }

    /// Xerestrasza steps out when Baltharus has fallen and tells what befell the Sanctum.
    @creature("npc_wrath_sanctum_guardian_xerestrasza")
    struct Xerestrasza
    {
        enum Step : ubyte { speak }
        // The pauses are estimates from the length of each line.
        private static immutable uint[8] lines = [40_599, 40_600, 40_601, 40_602, 40_603, 40_604, 40_605, 40_606];
        private static immutable ubyte[7] pauses = [8, 8, 8, 9, 9, 9, 8];
        Schedule!Step steps;
        ubyte line;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == wardenFell && !line && !steps.pending(Step.speak))
                steps.after(Step.speak, 6.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.sayText(lines[line]);
            if (line < pauses.length)
                steps.after(step, pauses[line].seconds);
            ++line;
        }
    }

    package enum Tag wardenFell = tag!"ruby.baltharus_fell";
    package enum uint xerestrasza = 40_429;
}
