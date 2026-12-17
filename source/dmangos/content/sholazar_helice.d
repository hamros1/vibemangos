/// Engineering a Disaster (Sholazar Basin): Engineer Helice blows her way out of Swindlegrin's Dig. Her path, stops and
/// lines are TrinityCore 3.3.5's.
module dmangos.content.sholazar_helice;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint cosmeticExplosion = 46_419;

    @creature("npc_wrath_engineer_helice")
    struct EngineerHelice
    {
        private enum uint engineeringADisaster = 12_688, homePath = 12_268_800;
        private enum uint setsOff = 28_856, safe = 28_865;
        private enum uint firstStop = 1, secondStop = 14, campGate = 24; // the points of her path she speaks at

        static immutable Beat[] firstBlast = [
            { at: 0, text: 28_857 },
            { at: 4000, text: 28_859 },
            { at: 5000, spell: 52_369 }, // Detonate Explosives
            { at: 7000, text: 28_860 },
        ];
        static immutable Beat[] secondBlast = [
            { at: 0, text: 28_862 },
            { at: 3000, text: 28_864 },
            { at: 4000, spell: 52_371 },
        ];

        enum Step : ubyte { runHome }
        // own timers: an escort's end
        Schedule!Step timers;
        Escort escort = { despawnAfterMs: 2000, maxDistance: 65 };
        Sequence!(firstBlast, "firstBlast") first;
        Sequence!(secondBlast, "secondBlast") second;

        void on(ref CreatureContext me, const ref QuestAccepted e)
        {
            if (e.quest != engineeringADisaster || escort.active)
                return;
            me.setFaction(EscortFaction.neutralNeutralPassive);
            me.sayText(setsOff, e.player);
            escort.start(me, e.player, e.quest);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            switch (escort.reached(me, e))
            {
            case firstStop: first.start(); break;
            case secondStop: second.start(); break;
            case campGate:
                me.sayText(safe, escort.player);
                me.groupQuestEvent(escort.player, engineeringADisaster);
                me.unitFlags(UnitFlag.immuneToNpc);
                escort.active = false;
                timers.after(Step.runHome, 5.seconds);
                break;
            default: break;
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            me.walkTablePath(homePath, run: true);
            me.despawn(8000);
        }

        void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
    }

    /// Detonate Explosives: the cart beside her goes up.
    @spell("spell_wrath_detonate_explosives") @spellIds(52_369, 52_371)
    struct DetonateExplosives
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            if (e.target.isCreature)
                spell.castSpell(e.target, cosmeticExplosion, e.target);
        }
    }
}
