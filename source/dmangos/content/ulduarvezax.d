/// General Vezax's mana suppression, vapors and Saronite Animus.
module dmangos.content.ulduarvezax;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package enum uint vezaxEntry = 33_271;
    package enum Tag vezaxState = tag!"ulduar.vezax", vezaxHard = tag!"ulduar.vezax_hard";
    package enum Tag keepersFreed = tag!"ulduar.keepers_freed";
    private enum Tag vaporBroken = tag!"ulduar.vezax_vapor_broken", animusBroken = tag!"ulduar.vezax_animus_broken";
    private enum uint despair = 62_692, searing = 62_661, surge = 62_662, crash = 62_660, mark = 63_276;
    private enum uint vapor = 33_488, animusEntry = 33_524, fog = 63_096, fumes = 63_322, barrier = 63_364;
    private enum uint restoreMana = 63_337, vaporDamage = 63_338, profoundDarkness = 63_420;
    private enum uint markDrain = 63_278;

    immutable VoiceRule[] voiceRules = [
        VoiceRule(vezaxEntry, aggro: [34_053], kill: [34_050, 34_051], death: [34_054]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(searing, pulsesOnCreature: true), SpellRule(despair, effectRadius: [100, 100, 100]),
        SpellRule(surge, pulsesOnCreature: true), SpellRule(profoundDarkness, pulsesOnCreature: true),
        SpellRule(restoreMana, explicitTargetEffects: 1), SpellRule(vaporDamage, explicitTargetEffects: 1),
        SpellRule(markDrain, effectChances: [0, 100, 0], explicitTargetEffects: 0b10),
    ];

    @creature("boss_wrath_general_vezax")
    struct Vezax
    {
        enum Step : ubyte { searing, surge, crash, mark, vapor, combine, berserk }
        Schedule!Step steps;
        EntityRef[] vapors;
        EntityRef animus;
        bool ruptured, defeatedAnimus;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!me.askDungeon(keepersFreed))
            {
                me.evade();
                return;
            }
            me.signalDungeon(vezaxState, EncounterState.inProgress);
            me.zoneCombat();
            me.castSelf(despair, triggered: true);
            steps.every(Step.searing, 8.seconds, 12.seconds);
            steps.every(Step.surge, 62.seconds, 62.seconds);
            steps.every(Step.crash, 12.seconds, 11.seconds);
            steps.every(Step.mark, 24.seconds, 32.seconds);
            steps.every(Step.vapor, 30.seconds, 30.seconds);
            steps.after(Step.berserk, 600.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            import std.algorithm.searching : canFind;

            if (e.id == vaporBroken && vapors.canFind(e.from))
                ruptured = true;
            else if (e.id == animusBroken && e.from == animus)
            {
                defeatedAnimus = true;
                me.removeAura(me.self, barrier);
                steps.every(Step.searing, 4.seconds, 12.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.searing: me.castSelf(searing); break;
            case Step.surge:
                me.interrupt();
                me.sayText(33_471); // "General Vezax roars and surges with dark might!"
                me.sayText(34_055); // "The black blood of Yogg-Saron courses through me! I. AM. UNSTOPPABLE!"
                me.castSelf(surge); // three seconds' warning
                break;
            case Step.crash: attackRanged(me, crash); break;
            case Step.mark: attackRanged(me, mark); break;
            case Step.vapor: summonVapor(me); break;
            case Step.combine: summonAnimus(me); break;
            case Step.berserk:
                me.sayText(34_052); // "Your defeat was inevitable."
                me.castSelf(47_008, triggered: true);
                break;
            }
        }

        private void attackRanged(ref CreatureContext me, uint spell)
        {
            EntityRef[25] nearby, eligible;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(75, nearby[])])
                if (me.distanceTo(player) >= 15)
                    eligible[count++] = player;
            const player = count ? eligible[me.random(cast(uint)count)]
                : me.selectTarget(Pick.random, PickFilter.player);
            if (player)
                me.castSpell(spell, player);
        }

        private void summonVapor(ref CreatureContext me)
        {
            if (vapors.length == 6)
            {
                steps.cancel(Step.vapor);
                return;
            }
            auto at = me.location;
            at.x += cast(int)me.random(47) - 23;
            at.y += cast(int)me.random(47) - 23;
            if (const cloud = me.summon(vapor, at))
                vapors ~= cloud;
            if (vapors.length == 6)
            {
                steps.cancel(Step.vapor);
                steps.after(Step.combine, 4.seconds);
            }
        }

        private void summonAnimus(ref CreatureContext me)
        {
            if (ruptured || vapors.length != 6)
                return;
            foreach (cloud; vapors)
                if (!me.alive(cloud))
                    return;
            foreach (cloud; vapors)
                me.despawn(cloud);
            vapors = null;
            me.sayText(33_594); // "The saronite vapors mass and swirl violently, merging into a monstrous form!"
            animus = me.summon(animusEntry, me.location);
            if (animus)
            {
                me.sayText(34_056); // "Behold now: terror absolute!"
                me.sayText(33_646); // "A saronite barrier appears around General Vezax!"
                me.castSelf(barrier, triggered: true);
                steps.cancel(Step.searing);
                if (me.victim)
                    me.attack(animus, me.victim);
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clean(me);
            me.signalDungeon(vezaxState, EncounterState.notStarted);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.signalDungeon(vezaxHard, defeatedAnimus ? 1 : 0);
            me.signalDungeon(vezaxState, EncounterState.done);
            clean(me);
        }

        private void clean(ref CreatureContext me)
        {
            steps.clear();
            foreach (cloud; vapors)
                me.despawn(cloud);
            vapors = null;
            if (animus)
                me.despawn(animus);
            animus = EntityRef.init;
            ruptured = defeatedAnimus = false;
            me.removeAura(me.self, despair);
            me.removeAura(me.self, barrier);
        }
    }

    @creature("npc_wrath_saronite_vapors")
    struct SaroniteVapor
    {
        enum Step : ubyte { move, pool, expire }
        struct Drink { EntityRef player; ubyte stacks; }
        Schedule!Step steps;
        Drink[] drinks;
        bool spilled;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.deathPrevention(on: true);
            me.castSelf(fog, triggered: true);
            me.sayText(33_587); // "A cloud of saronite vapors coalesces nearby!"
            steps.every(Step.move, 1.seconds, 6.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (spilled || e.after != 0)
                return;
            spilled = true;
            me.unitFlags(UnitFlag.uninteractible);
            me.rooted(on: true);
            me.castSelf(fumes, triggered: true);
            if (const boss = me.creatureNearby(vezaxEntry, 110))
                me.signal(boss, vaporBroken);
            steps.clear();
            steps.every(Step.pool, 1.seconds);
            steps.after(Step.expire, 30.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.move:
                const boss = me.creatureNearby(vezaxEntry, 110);
                Location at;
                if (me.locationOf(boss, at))
                {
                    at.x += cast(int)me.random(41) - 20;
                    at.y += cast(int)me.random(41) - 20;
                    me.moveTo(at, 1);
                }
                break;
            case Step.pool: affectDrinkers(me); break;
            case Step.expire: me.despawn(); break;
            }
        }

        private void affectDrinkers(ref CreatureContext me)
        {
            import std.algorithm.searching : countUntil;

            EntityRef[25] nearby;
            Drink[] stillHere;
            foreach (player; nearby[0 .. me.playersNear(8, nearby[])])
            {
                const i = drinks.countUntil!(entry => entry.player == player);
                ubyte stacks = i < 0 ? 1 : drinks[i].stacks;
                if (i >= 0 && stacks < 8)
                    ++stacks;
                const gain = 50 << stacks;
                me.castCustom(me.self, restoreMana, player, [gain, 0, 0]);
                me.castCustom(me.self, vaporDamage, player, [gain * 2, 0, 0]);
                stillHere ~= Drink(player, stacks);
            }
            drinks = stillHere;
        }
    }

    @creature("boss_wrath_saronite_animus")
    struct SaroniteAnimus
    {
        enum Step : ubyte { darken }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.darken, 3.seconds);
        }
        void on(ref CreatureContext me, Step step) { me.castSelf(profoundDarkness, triggered: true); }
        void on(ref CreatureContext me, const ref Died e)
        {
            if (const boss = me.creatureNearby(vezaxEntry, 110))
                me.signal(boss, animusBroken);
        }
    }

    @spell("spell_ulduar_mark_of_the_faceless")
    @spellIds(mark)
    struct MarkOfTheFaceless
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            if (!e.target.isPlayer)
                return;
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. s.playersNear(e.target, 10, nearby[])])
                s.castCustom(e.caster, markDrain, player, [0, 5000, 0], 0b10);
        }
    }
}
