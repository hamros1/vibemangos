/// The Soul Prison initiation and the race-specific prisoners of A Special Surprise.
module dmangos.content.acherus_prison;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint hunger = 12_848, anchorEntry = 29_521, chains = 54_612;
    private enum Tag unseal = tag!"acherus.unseal_prison", releaseInitiate = tag!"acherus.release_initiate";
    private immutable uint[5] candidates = [29_519, 29_520, 29_565, 29_566, 29_567];

    @gameObject("go_wrath_acherus_soul_prison")
    struct SoulPrison
    {
        enum Step : ubyte { close }
        Schedule!Step sequence;

        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            if (sequence.pending(Step.close) || me.questStatus(e.player, hunger) != QuestProgress.incomplete)
                return;
            if (const anchor = me.creatureNearby(anchorEntry, 2))
                if (me.signal(anchor, unseal, cast(int)e.player.guid) == ActionResult.ok)
                {
                    me.open(open: true);
                    sequence.after(Step.close, 20.seconds);
                }
        }

        void on(ref GameObjectContext me, Step step) { me.open(open: false); }
    }

    @creature("npc_wrath_unworthy_initiate_anchor")
    struct PrisonAnchor
    {
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != unseal || !e.from.isGameObject || !e.value)
                return;
            EntityRef nearest;
            float distance = 10;
            EntityRef[5] nearby;
            foreach (entry; candidates)
                foreach (captive; nearby[0 .. me.creaturesNearby(entry, distance, nearby[])])
                {
                    const separation = me.distanceTo(captive);
                    if (separation < distance)
                    {
                        nearest = captive;
                        distance = separation;
                    }
                }
            if (nearest)
                me.signal(nearest, releaseInitiate, e.value);
        }
    }

    @creature("npc_wrath_unworthy_initiate")
    struct UnworthyInitiate
    {
        enum Step : ubyte { chain, equip, duel, frost, plague, strike, coil }
        Schedule!Step sequence;
        EntityRef opponent;

        void on(ref CreatureContext me, const ref Spawned e) { bind(me); }
        void on(ref CreatureContext me, const ref Reset e) { bind(me); }

        private void bind(ref CreatureContext me)
        {
            sequence.clear();
            opponent = EntityRef.init;
            me.setFaction(0);
            me.unitFlags(UnitFlag.immuneToPlayer);
            me.reactState(Reaction.passive);
            me.standState(StandState.kneel);
            me.sheath(Sheath.unarmed);
            sequence.after(Step.chain, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != releaseInitiate || e.from.entry != anchorEntry || opponent)
                return;
            const player = EntityRef(cast(uint)e.value);
            if (!player.isPlayer || me.questStatus(player, hunger) != QuestProgress.incomplete)
                return;
            opponent = player;
            me.removeAura(me.self, chains);
            me.standState(StandState.stand);
            me.sayText(30_204, player);
            sequence.cancel(Step.chain);
            sequence.after(Step.equip, 3.seconds);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            sequence.every(Step.frost, 1.seconds, 6.seconds);
            sequence.every(Step.plague, 3.seconds, 7.seconds);
            sequence.every(Step.strike, 5.seconds, 7.seconds);
            sequence.every(Step.coil, 7.seconds, 9.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.chain:
                if (const anchor = me.creatureNearby(anchorEntry, 10))
                    me.castAs(anchor, chains, me.self, triggered: true);
                break;
            case Step.equip:
                me.restoreEquipment();
                me.castSelf(51_519, triggered: true);
                me.sayText(30_205, opponent);
                sequence.after(Step.duel, 4.seconds);
                break;
            case Step.duel:
                if (!me.alive(opponent) || me.distanceTo(opponent) > 30)
                {
                    bind(me);
                    break;
                }
                me.setFaction(Faction.monster);
                me.unitFlags(UnitFlag.immuneToPlayer, set: false);
                me.reactState(Reaction.aggressive);
                me.attack(opponent);
                break;
            case Step.frost: me.castSpell(52_372); break;
            case Step.plague: me.castSpell(52_373); break;
            case Step.strike: me.castSpell(52_374); break;
            case Step.coil: me.castSpell(52_375); break;
            }
        }

        void on(ref CreatureContext me, const ref Died e) { sequence.clear(); }
    }

    private struct PrisonerSpeech
    {
        uint captive, quest;
        uint[5] words;
    }

    private immutable PrisonerSpeech[10] prisoners = [
        PrisonerSpeech(29_032, 12_739, [29_286, 29_287, 29_289, 29_301, 29_302]),
        PrisonerSpeech(29_061, 12_742, [29_310, 29_311, 29_313, 29_317, 29_318]),
        PrisonerSpeech(29_065, 12_743, [29_322, 29_323, 29_325, 29_330, 29_331]),
        PrisonerSpeech(29_067, 12_744, [29_335, 29_336, 29_338, 29_342, 29_343]),
        PrisonerSpeech(29_068, 12_745, [29_347, 29_348, 29_350, 29_354, 29_355]),
        PrisonerSpeech(29_070, 12_746, [29_357, 29_358, 29_360, 29_364, 29_365]),
        PrisonerSpeech(29_074, 12_747, [29_368, 29_369, 29_370, 29_376, 29_377]),
        PrisonerSpeech(29_072, 12_748, [29_383, 29_384, 29_386, 29_390, 29_391]),
        PrisonerSpeech(29_073, 12_749, [29_403, 29_404, 29_406, 29_410, 29_411]),
        PrisonerSpeech(29_071, 12_750, [29_393, 29_394, 29_396, 29_400, 29_401])];

    @creature("npc_wrath_acherus_prisoner")
    struct AcherusPrisoner
    {
        enum Step : ubyte { look, speak, reset }
        Schedule!Step sequence;
        EntityRef visitor;
        ubyte role, line;

        void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
        void on(ref CreatureContext me, const ref Reset e) { reset(me); }

        private void reset(ref CreatureContext me)
        {
            sequence.clear();
            visitor = EntityRef.init;
            line = 0;
            me.setFaction(0);
            me.unitFlags(UnitFlag.immuneToPlayer);
            me.reactState(Reaction.passive);
            me.standState(StandState.kneel);
            foreach (i, ref captive; prisoners)
                if (captive.captive == me.self.entry)
                    role = cast(ubyte)i;
            sequence.every(Step.look, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.look)
            {
                lookForVisitor(me);
                return;
            }
            if (step == Step.reset || !me.alive(visitor) || me.distanceTo(visitor) > 35)
            {
                reset(me);
                return;
            }
            const words = prisoners[role].words;
            if (line == 1)
                me.standState(StandState.stand);
            if (line == 3)
            {
                if (const executor = me.creatureNearby(29_053, 85))
                    me.sayAs(executor, 29_382, visitor);
                me.standState(StandState.kneel);
                me.setFaction(Faction.monster);
                me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            }
            me.sayText(words[line++], visitor);
            if (line == words.length)
                sequence.after(Step.reset, 25.seconds);
            else
                sequence.after(Step.speak, line == 4 ? 12.seconds : 6.seconds);
        }

        private void lookForVisitor(ref CreatureContext me)
        {
            EntityRef[6] nearby;
            foreach (player; nearby[0 .. me.playersNearby(6, nearby[])])
                if (me.questStatus(player, prisoners[role].quest) == QuestProgress.incomplete)
                {
                    visitor = player;
                    me.face(visitor);
                    sequence.cancel(Step.look);
                    sequence.after(Step.speak, 200.msecs);
                    return;
                }
        }

        void on(ref CreatureContext me, const ref Died e) { sequence.clear(); }
    }
}
