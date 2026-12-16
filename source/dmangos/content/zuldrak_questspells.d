/// Zul'Drak's quests: the lurkers fed with rats, the cocoons, Stefan Vadu's disguise and what wears it off, Nass, the
/// shackled wolvar, the charges under the scourgewagons, Malmortis's tour of Voltarus, and the bursting abomination.
module dmangos.content.zuldrak_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_questcasts : playerBehind;

    /// Gluttonous Lurkers: the fifth rat is one too many.
    @spell("spell_wrath_zuldrak_rat") @spellIds(50_894)
    struct ZuldrakRat
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint summonGorged = 50_928, enough = 5;

            if (e.effect != 1 || !e.target.isCreature)
                return;
            spell.consume();
            if (spell.auraStacks(e.target, spell.spellId) < enough)
                return;
            spell.castSpell(e.target, summonGorged, e.target);
            spell.despawn(e.target);
        }
    }

    /// Cocooned!: what the silk held. One on the quest finds a footman one time in three, anyone else only Drakkari.
    @creature("npc_wrath_nerubian_cocoon")
    struct NerubianCocoon
    {
        private enum uint cocooned = 12_606, drakkari = 28_414, footman = 28_415, suicide = 7, cheer = 333;
        private static immutable uint[4] dying = [27_890, 27_891, 27_892, 27_894];
        private static immutable uint[4] saved = [27_896, 27_897, 27_898, 27_899];

        void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

        void on(ref CreatureContext me, const ref Died e)
        {
            const player = e.killer.isPlayer ? e.killer : me.ownerOf(e.killer);
            if (!player.isPlayer)
                return;
            if (me.questStatus(player, cocooned) != QuestProgress.incomplete || me.random(3) != 0)
            {
                me.summon(drakkari, me.location, 60_000, player);
                return;
            }
            const freed = me.summon(footman, me.location, 20_000);
            if (!freed)
                return;
            me.killCredit(player, footman);
            if (me.random(2) == 0)
            {
                me.sayAs(freed, dying[me.random(dying.length)], player);
                me.castAs(freed, suicide, freed, triggered: true);
            }
            else
                me.sayAs(freed, saved[me.random(saved.length)], player);
        }
    }

    private enum uint disguise = 51_966, instability = 51_971, expiring = 52_010;

    /// The Ensorcelled Choker's disguise is never sure of itself.
    @spell("spell_wrath_scourge_disguise") @spellIds(disguise)
    struct ScourgeDisguise
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            if (e.effect == 0)
                spell.castSpell(e.target, instability, e.target);
        }

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.effect != 0)
                return;
            spell.removeAura(e.target, instability);
            spell.removeAura(e.target, expiring);
        }
    }

    /// It begins to fail after some time, 30 seconds to four minutes in TrinityCore; here at any five seconds with the
    /// chance that gives the same time on average.
    @spell("spell_wrath_scourge_disguise_instability") @spellIds(instability)
    struct ScourgeDisguiseInstability
    {
        void on(ref SpellContext spell, const ref AuraHeartbeat e)
        {
            enum uint beats = 27;

            if (e.effect == 0 && !spell.hasAura(e.target, expiring) && spell.random(beats) == 0)
                spell.castSpell(e.target, expiring, e.target);
        }
    }

    /// Ten seconds' warning, and the disguise is off.
    @spell("spell_wrath_scourge_disguise_expiring") @spellIds(expiring)
    struct ScourgeDisguiseExpiring
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            enum uint warning = 28_891;

            spell.whisper(e.target, warning, e.target);
        }

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.expired)
                spell.removeAura(e.target, disguise);
        }
    }

    /// Kickin' Nass and Takin' Manes: he follows, and fetches a lock of hair when kicked.
    @creature("npc_wrath_nass")
    struct Nass
    {
        private enum uint kick = 51_866, say = 51_867, periodicSay = 51_868, heartbeat = 61_438;
        private enum uint collect = 51_870, collected = 51_872, killCredit = 51_871, hairBunny = 28_523;
        private enum uint hurt = 34, atTheTroll = 1;
        private static immutable uint[3] grumbles = [28_463, 28_458, 28_457];

        enum Step : ubyte { follow }
        Schedule!Step schedule;
        private EntityRef hair;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(periodicSay, triggered: true);
            me.castSelf(heartbeat, triggered: true);
            schedule.after(Step.follow, 100.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            hair = EntityRef.init;
            if (me.owner)
                me.follow(me.owner);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == say)
                me.sayText(grumbles[me.random(grumbles.length)]);
            else if (e.spell == kick)
            {
                me.emote(hurt);
                hair = me.creatureNearby(hairBunny, 20);
                Location troll;
                if (!hair || !me.locationOf(hair, troll))
                    return;
                me.moveNow(troll, atTheTroll);
                schedule.after(Step.follow, 15.seconds);
            }
            else if (e.spell == collected)
            {
                if (me.owner)
                    me.castSpell(killCredit, me.owner, triggered: true);
                schedule.after(Step.follow, 1.seconds);
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == atTheTroll && hair)
                me.castSpell(collect, hair);
        }
    }

    /// Trolls Is Gone Crazy!: the shackle holds the wolvar on its chains until it is unlocked.
    @spell("spell_wrath_chains_of_the_scourge") @spellIds(54_990)
    struct ChainsOfTheScourge
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 1 || !e.target || e.value <= 0)
                return;
            spell.consume();
            spell.castSpell(e.target, e.value, e.caster);
        }
    }

    @creature("npc_wrath_captured_rageclaw")
    struct CapturedRageclaw
    {
        private enum uint chains = 54_990, unlock = 55_083, unshackled = 55_085, shackle = 29_700, holds = 55_009;
        private static immutable uint[7] thanks = [30_396, 30_397, 30_398, 30_399, 30_400, 30_401, 30_371];

        private bool free;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            free = false;
            me.castSelf(chains);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != unlock || free || !e.caster.isPlayer)
                return;
            free = true;
            me.interrupt();
            if (const held = me.creatureNearby(shackle, 10))
                me.interrupt(held);
            me.removeAura(me.self, holds);
            me.castSelf(unshackled, triggered: true);
            me.sayText(thanks[me.random(thanks.length)], e.caster);
            me.standState(StandState.stand);
            me.unitFlags(UnitFlag.immuneToNpc, set: false);
            me.wander(10);
            me.killCredit(e.caster, me.self.entry);
            me.despawn(10_000);
        }
    }

    /// Sabotage: the charges a player sets count down and blow up the scourgewagon beside them.
    @creature("npc_wrath_explosive_charges")
    struct ExplosiveCharges
    {
        private enum uint chargeCredit = 52_346, detonate = 52_322, fiveSecondsLeft = 28_816, fuse = 5;

        enum Step : ubyte { tick }
        Schedule!Step schedule;
        private uint ticks;

        void on(ref CreatureContext me, const ref Spawned e) { schedule.after(Step.tick, 100.msecs); }

        void on(ref CreatureContext me, Step step)
        {
            if (ticks == 0 && me.owner)
                me.castSpell(chargeCredit, me.owner, triggered: true);
            if (ticks == fuse)
            {
                me.castSelf(detonate, triggered: true);
                return me.despawn(500);
            }
            me.sayText(fiveSecondsLeft + ticks++);
            schedule.after(Step.tick, 1.seconds);
        }
    }

    @creature("npc_wrath_scourgewagon")
    struct Scourgewagon
    {
        private enum uint detonate = 52_322, explosion = 52_324, charges = 190_732, wagon = 190_731;

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != detonate)
                return;
            me.castSelf(explosion, triggered: true);
            foreach (entry; [charges, wagon])
                if (const object = me.objectNearby(entry, 15))
                    me.useUpObject(object);
            me.despawn(5000);
        }
    }

    /// Disclosure: a guide comes for the player, who wears his disguise the while.
    @spell("spell_wrath_summon_escort_aura") @spellIds(52_839)
    struct SummonEscortAura
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            enum uint summonMalmortis = 52_775, guidedDisguise = 52_842;

            if (e.effect != 0)
                return;
            spell.removeAura(e.target, disguise);
            spell.castSpell(e.target, summonMalmortis, e.target);
            spell.castSpell(e.target, guidedDisguise, e.target);
        }
    }

    /// Where Malmortis stops (`waypoint_path` `path` walked to its end) and what he says there.
    private struct Stop { uint path; immutable(Line)[] lines; }
    private struct Line { uint afterMs, text; }

    private immutable Stop[7] tour = [
        { 0, [{ 4000, 29_127 }, { 7000, 29_128 }, { 3000, 0 }] },
        { 123_158_401, [{ 1, 29_171 }, { 5000, 0 }] },
        { 123_158_409, [{ 1, 29_173 }, { 5000, 0 }] },
        { 123_158_417, [{ 1, 29_174 }, { 8000, 29_175 }, { 3000, 0 }] },
        { 123_158_425, [{ 1, 29_176 }, { 8000, 29_433 }, { 5000, 0 }] },
        { 123_158_433, [{ 1, 29_434 }, { 5000, 29_435 }, { 8000, 29_436 }, { 9000, 29_437 }, { 9000, 0 }] },
        { 123_158_441, [{ 1, 29_438 }, { 5000, 29_439 }, { 4000, 29_440 }, { 2000, 0 }] },
    ];

    @creature("npc_wrath_malmortis")
    struct Malmortis
    {
        private enum uint tourCredit = 53_101;

        enum Step : ubyte { speak }
        Schedule!Step schedule;
        private ubyte stop, line, point;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            schedule.after(Step.speak, tour[0].lines[0].afterMs.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            const here = &tour[stop];
            if (const text = here.lines[line].text)
            {
                if (me.owner)
                    me.face(me.owner);
                me.sayText(text, me.owner);
                schedule.after(Step.speak, here.lines[++line].afterMs.msecs);
                return;
            }
            line = 0;
            if (++stop < tour.length)
            {
                point = 0;
                return walkOn(me);
            }
            if (me.owner)
                me.castSpell(tourCredit, me.owner, triggered: true);
            me.despawn(1000);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != point)
                return;
            point++;
            walkOn(me);
        }

        private void walkOn(ref CreatureContext me)
        {
            Waypoint next;
            if (me.waypointOf(tour[stop].path, point, next))
                me.moveNow(next.at, point, run: false);
            else
                schedule.after(Step.speak, tour[stop].lines[0].afterMs.msecs);
        }
    }

    /// Fuel for the Fire: the bloated abomination bursts among the Drakkari skullcrushers. Each that dies of it counts,
    /// and one in twenty brings a chieftain (TrinityCore counts them: every twentieth).
    @spell("spell_wrath_bloated_abomination_bursts") @spellIds(52_510)
    struct BloatedAbominationBursts
    {
        private enum uint fuelForTheFire = 12_690, skullcrusher = 28_844, skullcrusherCredit = 52_590;
        private enum uint summonChieftain = 52_616, chieftainEvery = 20;
        private enum float burstRadius = 15;
        private static immutable uint[5] bursts = [52_516, 52_520, 52_523, 52_508, 59_580];

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0 || !e.caster.isCreature)
                return;
            spell.consume();
            spell.despawn(e.caster, 2000);
            const player = playerBehind(spell, e.caster);
            if (!player || spell.questStatus(player, fuelForTheFire) != QuestProgress.incomplete)
                return;
            EntityRef[20] near;
            foreach (troll; near[0 .. spell.creaturesNearby(e.caster, skullcrusher, burstRadius, near[])])
            {
                foreach (burst; bursts)
                    spell.castSpell(troll, burst, troll);
                spell.castSpell(player, skullcrusherCredit, player);
                if (spell.random(chieftainEvery) == 0)
                    spell.castSpell(player, summonChieftain, player);
            }
        }
    }
}
