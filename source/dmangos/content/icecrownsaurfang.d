/// Deathbringer Saurfang and the spells that build and spend Blood Power.
module dmangos.content.icecrownsaurfang;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

static if (isWotlk)
{
    import dmangos.content.icecrownfeats : CitadelFeat;
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.icecrown : gunshipState, raidMode, saurfangIntroOffered, saurfangState, saurfangStart,
        saurfangPlayerDied;

    private enum uint zeroPower = 72_242, bloodPower = 72_371, gainBloodPower = 72_195, bloodBeast = 38_508;
    private enum uint beastLink = 72_176, beastLinkHit = 72_202, resistantSkin = 72_723, scent = 72_769;
    private enum uint boilingBlood = 72_385, bloodNova = 72_380, rune = 72_410, runeProc = 72_408;
    private enum uint mark = 72_293, markProc = 72_256, healOnMarkDeath = 72_260, frenzy = 72_737, berserk = 26_662;
    private enum uint immuneBeforeIntro = 0x300, cannotSelect = 0x0200_0000, scourge = 21;
    private enum Tag bloodHit = tag!"icecrown.saurfang_blood_hit", deathbringerFell = tag!"icecrown.saurfang_fell";
    private enum uint highOverlord = 37_187, envoyMuradin = 37_200;
    immutable SpellRule[] spellRules = [SpellRule(72_172, summonsWildCreature: true),
        SpellRule(72_173, summonsWildCreature: true), SpellRule(72_356, summonsWildCreature: true),
        SpellRule(72_357, summonsWildCreature: true), SpellRule(72_358, summonsWildCreature: true)];

    /// What father and son say before the fight, and Muradin in his stead.
    private static immutable Beat[] hordeMeeting = [
        { at: 5000, text: 37_635 },
        { at: 24_000, text: 37_638, by: highOverlord },
        { at: 30_500, text: 37_639 },
        { at: 39_500, text: 37_640, by: highOverlord },
        { at: 53_500, text: 37_641, by: highOverlord },
        { at: 67_800, text: 37_642, by: highOverlord },
        { at: 72_200, text: 37_644 },
        { at: 79_700, call: "rise" },
    ];
    private static immutable Beat[] allianceMeeting = [
        { at: 2500, text: 37_458 },
        { at: 20_000, text: 37_459 },
        { at: 34_500, text: 37_460, by: envoyMuradin },
        { at: 39_500, text: 37_461, by: envoyMuradin },
        { at: 41_500, text: 37_471 },
        { at: 42_500, call: "rise" },
    ];

    /// And over his body.
    private static immutable Beat[] overlordMourns = [
        { at: 1000, text: 37_646 },
        { at: 10_000, text: 37_647 },
        { at: 18_000, text: 37_648 },
        { at: 35_000, text: 37_649 },
    ];
    private static immutable Beat[] muradinMourns = [{ at: 1000, text: 37_502 }, { at: 6000, text: 37_503 }];

    @creature("boss_wrath_high_overlord_saurfang")
    struct HighOverlordAtTheRise { mixin RiseEnvoy!(15_218, 37_634, overlordMourns); }

    @creature("boss_wrath_muradin_bronzebeard")
    struct MuradinAtTheRise { mixin RiseEnvoy!(15_195, 37_457, muradinMourns); }

    private mixin template RiseEnvoy(uint text, uint approachLine, alias mourning)
    {
        Sequence!(mourning, "mourning") mourn;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == deathbringerFell)
                mourn.start();
        }

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.location.z >= 500)
                me.npcFlags(1);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            if (!me.askDungeon(saurfangIntroOffered))
                return;
            GossipMenu menu;
            menu.add(GossipIcon.chat, "We're ready to move on.", saurfangStart);
            me.sendGossip(e.player, text, menu);
            me.consume();
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action == saurfangStart && me.askDungeon(saurfangIntroOffered))
            {
                me.closeGossip(e.player);
                me.sayText(approachLine);
                me.signalDungeon(saurfangStart);
            }
        }
    }

    @creature("boss_wrath_deathbringer_saurfang")
    struct Deathbringer
    {
        enum Step : ubyte { boil, nova, rune, beasts, scent, mark, berserk }
        Schedule!Step steps;
        Sequence!(hordeMeeting, "horde_meeting") meetFather;
        Sequence!(allianceMeeting, "alliance_meeting") meetMuradin;
        EntityRef[25] marked;
        @transient EntityRef[] beasts;
        bool ready, fighting, frenzied;
        ubyte mode;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.unitFlags(immuneBeforeIntro | cannotSelect);
            me.reactState(Reaction.passive);
            me.castSelf(zeroPower, triggered: true);
            me.setPower(me.self, Power.energy, 0);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == saurfangStart && !ready && !meetFather.busy && !meetMuradin.busy
                && me.askDungeon(gunshipState) == EncounterState.done)
            {
                me.moveTo(Location(-496.35f, 2211.33f, 541.11f, 0), 1);
                if (e.value)
                    meetFather.start();
                else
                    meetMuradin.start();
            }
            else if (e.id == bloodHit && fighting && e.value > 0)
                gainPower(me, e.value);
            else if (e.id == saurfangPlayerDied && fighting && isMarked(EntityRef(cast(uint) e.value)))
                me.castCustom(me.self, healOnMarkDeath, me.self, [(mode & 2) ? 20 : 5, 0, 0]);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!ready || me.askDungeon(gunshipState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            fighting = true;
            mode = cast(ubyte) me.askDungeon(raidMode);
            me.signalDungeon(saurfangState, EncounterState.inProgress);
            me.sayText(38_464);
            me.zoneCombat();
            me.setPower(me.self, Power.energy, 0);
            me.castSelf(bloodPower, triggered: true);
            me.castSelf(markProc, triggered: true);
            me.castSelf(runeProc, triggered: true);
            steps.after(Step.boil, 15_500.msecs);
            steps.after(Step.nova, 17.seconds);
            steps.after(Step.rune, 20.seconds);
            steps.after(Step.beasts, 30.seconds);
            steps.after(Step.berserk, ((mode & 2) ? 360 : 480).seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (fighting && !frenzied && e.crossed(30))
            {
                frenzied = true;
                me.sayText(38_630);
                me.castSelf(frenzy, triggered: true);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.boil:
                if (me.castSelf(boilingBlood) == ActionResult.ok)
                    steps.after(step, between(me, 15_000, 20_000));
                else
                    steps.after(step, retry);
                break;
            case Step.nova:
                const target = novaTarget(me);
                if (target && me.castSpell(bloodNova, target) == ActionResult.ok)
                    steps.after(step, between(me, 20_000, 25_000));
                else
                    steps.after(step, retry);
                break;
            case Step.rune:
                if (me.castSpell(rune, me.victim) == ActionResult.ok)
                    steps.after(step, between(me, 20_000, 25_000));
                else
                    steps.after(step, retry);
                break;
            case Step.beasts:
                static immutable uint[5] spells = [72_172, 72_173, 72_356, 72_357, 72_358];
                foreach (spell; spells[0 .. ((mode & 1) ? 5 : 2)])
                    me.castSelf(spell, triggered: true);
                me.sayText(38_466);
                if (mode & 2)
                    steps.after(Step.scent, 10.seconds);
                steps.after(step, 40.seconds);
                break;
            case Step.scent:
                if (beasts.length)
                {
                    me.sayText(38_631);
                    me.castSelf(scent, triggered: true);
                }
                break;
            case Step.mark:
                if (!markSomeone(me))
                    steps.after(step, 1.seconds);
                break;
            case Step.berserk:
                me.sayText(37_994);
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        void rise(ref CreatureContext me)
        {
            ready = true;
            me.setFaction(scourge);
            me.unitFlags(immuneBeforeIntro | cannotSelect, set: false);
            me.reactState(Reaction.aggressive);
        }

        void on(ref CreatureContext me, const ref SpellSummoned e)
        {
            if (e.summoned.entry != bloodBeast)
                return;
            beasts ~= e.summoned;
            me.castAs(e.summoned, beastLink, e.summoned, triggered: true);
            me.castAs(e.summoned, resistantSkin, e.summoned, triggered: true);
            auto victim = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            if (!victim)
                victim = me.victim;
            if (victim)
                me.attack(e.summoned, victim);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            import std.algorithm.mutation : remove;

            beasts = beasts.remove!(beast => beast == e.summoned);
        }

        /// Blood Nova seeks out those at range only while enough of them stand there; a raid that stacks up shares it.
        private EntityRef novaTarget(ref CreatureContext me)
        {
            enum float close = 12;
            EntityRef[25] raid, distant;
            size_t far;
            foreach (player; raid[0 .. me.playersNear(100, raid[])])
                if (me.distanceTo(player) > close)
                    distant[far++] = player;
            if (far >= ((mode & 1) ? 10 : 4))
                return distant[me.random(cast(uint) far)];
            return me.selectTarget(Pick.random, PickFilter.player);
        }

        private bool isMarked(EntityRef player) const
        {
            import std.algorithm.searching : canFind;

            return player && marked[].canFind(player);
        }

        private void gainPower(ref CreatureContext me, int amount)
        {
            import std.algorithm.comparison : min;

            const before = me.power(me.self, Power.energy);
            const capacity = me.maxPower(me.self, Power.energy);
            const gain = min(amount, capacity - before);
            if (gain <= 0)
                return;
            me.castCustom(me.self, gainBloodPower, me.self, [gain, 0, 0]);
            const after = me.power(me.self, Power.energy);
            me.castCustom(me.self, bloodPower, me.self, [after, after, 0], 3);
            if (after >= capacity)
                steps.after(Step.mark, 1.msecs);
        }

        private bool markSomeone(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            EntityRef picked;
            uint eligible;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
                if (player != me.victim && !isMarked(player) && !me.random(++eligible))
                    picked = player;
            if (!picked || me.castSpell(mark, picked) != ActionResult.ok)
                return false;
            me.signalDungeon(featMark, CitadelFeat.championMarked);
            foreach (ref slot; marked)
                if (!slot)
                {
                    slot = picked;
                    break;
                }
            me.sayText(37_995);
            me.setPower(me.self, Power.energy, 0);
            me.castCustom(me.self, bloodPower, me.self, [0, 0, 0], 3);
            return true;
        }

        private void cleanUp(ref CreatureContext me)
        {
            fighting = frenzied = false;
            steps.clear();
            foreach (ref player; marked)
            {
                if (player)
                    me.removeAura(player, mark);
                player = EntityRef.init;
            }
            auto remaining = beasts;
            beasts = null;
            foreach (beast; remaining)
                me.despawn(beast);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            const fought = fighting;
            cleanUp(me);
            me.removeAura(me.self, frenzy);
            me.removeAura(me.self, berserk);
            me.setPower(me.self, Power.energy, 0);
            if (fought)
                me.signalDungeon(saurfangState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            cleanUp(me);
            me.sayText(37_477);
            foreach (entry; [highOverlord, envoyMuradin])
                if (auto envoy = me.creatureNearby(entry, 150))
                    me.signal(envoy, deathbringerFell);
            me.signalDungeon(saurfangState, EncounterState.done);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer)
                me.sayText(me.random(2) ? 37_991 : 37_992);
        }
    }

    @spell("spell_icecrown_saurfang_mark_damage")
    @spellIds(72_255, 72_444, 72_445, 72_446)
    struct MarkDamage
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!s.hasAura(e.target, mark))
                s.exclude();
        }

        void on(ref SpellContext s, const ref EffectDamage e) { s.signal(e.caster, bloodHit, 1); }
    }

    @spell("spell_icecrown_saurfang_boiling_blood")
    @spellIds(boilingBlood, 72_441, 72_442, 72_443)
    struct BoilingBlood
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer || e.target == s.victimOf(e.caster))
                s.exclude();
        }

        void on(ref SpellContext s, const ref AuraTicked e) { s.signal(e.caster, bloodHit, 1); }
    }

    @spell("spell_icecrown_saurfang_blood_nova")
    @spellIds(bloodNova, 72_438, 72_439, 72_440)
    struct BloodNova
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.target.isPlayer)
                s.signal(e.caster, bloodHit, 2);
        }
    }

    @spell("spell_icecrown_saurfang_rune_hit")
    @spellIds(72_409, 72_447, 72_448, 72_449)
    struct RuneHit
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!s.hasAura(e.target, rune))
                s.exclude();
        }

        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.target.isPlayer)
                s.signal(e.caster, bloodHit, 1);
        }
    }

    @spell("spell_icecrown_saurfang_beast_blood_link")
    @spellIds(beastLinkHit)
    struct BeastBloodLink
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.target == s.ownerOf(e.caster))
                s.signal(e.target, bloodHit, 3);
        }
    }
}
