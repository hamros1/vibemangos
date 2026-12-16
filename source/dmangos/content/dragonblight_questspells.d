/// Dragonblight's quests: the branded torturer, the Moonrest Gardens, the Might of the Horde and the two fights for the
/// Hourglass of Eternity, and the Seventh Legion's chain guns.
module dmangos.content.dragonblight_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_questcasts : playerBehind;

    /// Torture the Torturer: each touch of the branding iron loosens Torturer LeCraft's tongue; the fifth gives what
    /// the High Executor wants. The client has no data of the credit's own spell (48607), so the credit is given here.
    @spell("spell_wrath_branding_iron") @spellIds(brandingIron)
    struct BrandingIron
    {
        private enum uint leCraft = 27_209, torturerCredit = 27_394, impact = 48_614, enoughTouches = 5;
        private enum float reach = 30;
        private static immutable uint[enoughTouches] confessions = [26_480, 26_481, 26_482, 26_483, 26_484];
        private static immutable uint[8] pleas = [26_496, 26_498, 26_499, 26_501, 26_504, 26_505, 26_506, 26_507];

        void on(ref SpellContext spell, const ref CastChecked e)
        {
            if (e.target.entry != leCraft)
                spell.refuse(CastRefusal.badTargets);
        }

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0 || e.target.entry != leCraft)
                return;
            spell.consume();
            spell.castSpell(e.target, impact, e.target);
            if (spell.auraStacks(e.caster, brandingIron) > enoughTouches)
                spell.whisper(e.target, pleas[spell.random(pleas.length)], e.caster);
        }

        // The touches are counted by the iron's own aura on whoever holds it.
        void on(ref SpellContext spell, const ref AuraApplied e) { confess(spell, e.target, 1); }
        void on(ref SpellContext spell, const ref AuraStacked e) { confess(spell, e.target, e.stacks); }

        private void confess(ref SpellContext spell, EntityRef player, uint touches)
        {
            EntityRef[1] torturer;
            if (touches > enoughTouches || !spell.creaturesNearby(player, leCraft, reach, torturer[]))
                return;
            spell.whisper(torturer[0], confessions[touches - 1], player);
            if (touches == enoughTouches)
                spell.killCredit(player, torturerCredit);
        }
    }

    private enum uint brandingIron = 48_603;

    /// Projections and Plans: from Moonrest Gardens up to the Surge Needle, and down again.
    @spell("spell_wrath_surge_needle_teleporter") @spellIds(47_097)
    struct SurgeNeedleTeleporter
    {
        private enum uint moonrestGardens = 4157, surgeNeedle = 4156, toNeedle = 47_325, toGardens = 47_324;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const area = spell.zoneAndAreaOf(e.caster)[1];
            if (area == moonrestGardens)
                spell.castSpell(e.caster, toNeedle, e.caster, triggered: false);
            else if (area == surgeNeedle)
                spell.castSpell(e.caster, toGardens, e.caster, triggered: false);
        }
    }

    /// Whoever plants the Warsong Battle Standard challenges the Anub'ar.
    @spell("spell_wrath_warsong_battle_standard") @spellIds(47_304)
    struct WarsongBattleStandard
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint firstChallenge = 25_888, challenges = 7;

            spell.consume();
            spell.say(e.caster, cast(int)(firstChallenge + spell.random(challenges)));
        }
    }

    /// Messy Business: only spit that still clings to the player can be scraped off, and it goes with it.
    @spell("spell_wrath_scrape_corrosive_spit") @spellIds(47_435)
    struct ScrapeCorrosiveSpit
    {
        void on(ref SpellContext spell, const ref CastChecked e)
        {
            if (!spell.hasAura(e.caster, corrosiveSpit))
                spell.refuse(CastRefusal.reagents);
        }

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.removeAura(e.caster, corrosiveSpit);
        }
    }

    /// The spit does not cling to one protected by Zort's elixir.
    @spell("spell_wrath_corrosive_spit") @spellIds(corrosiveSpit)
    struct CorrosiveSpit
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            enum uint undigestible = 47_430;

            if (spell.hasAura(e.target, undigestible))
                spell.removeAura(e.target, corrosiveSpit);
        }
    }

    private enum uint corrosiveSpit = 47_447;

    /// A Fall From Grace: the Raven Priest's image of the player's own sex.
    @spell("spell_wrath_scarlet_raven_priest") @spellIds(48_762)
    struct ScarletRavenPriest
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum ubyte female = 1;
            enum uint priestess = 48_761, priest = 48_763;

            spell.consume();
            const who = e.target ? e.target : e.caster;
            spell.castSpell(who, spell.genderOf(who) == female ? priestess : priest, who);
        }
    }

    /// What falls on a relic its summoner guards: `spell` by the relic itself `at` ms after it is set up.
    private struct Assault { uint at, spell; }

    /// A relic, the quest of guarding it, what comes for it, and when it is safe.
    private struct Relic { uint entry, quest, summonsSelf; immutable(Assault)[] assaults; uint safeAt, goneAt; }

    private enum uint anubarInvader = 47_303, assailant = 49_900, destroyer = 49_901, chronoMagus = 49_902;
    private enum uint timerender = 49_905, timerenderRedux = 60_887, seeNozdormu = 50_020;

    private immutable Relic[3] relics = [
        { 26_678, 12_053, 0, [{ 2000, anubarInvader }, { 17_000, anubarInvader }, { 32_000, anubarInvader },
            { 32_000, anubarInvader }, { 57_000, anubarInvader }, { 72_000, anubarInvader }, { 72_000, anubarInvader },
            { 72_000, anubarInvader }], 92_000, 92_000 },
        { 27_840, 12_470, 49_942, [{ 10_000, assailant }, { 10_000, destroyer }, { 40_000, assailant },
            { 40_000, destroyer }, { 70_000, chronoMagus }, { 70_000, chronoMagus }, { 70_000, destroyer },
            { 100_000, chronoMagus }, { 100_000, chronoMagus }, { 100_000, assailant }, { 140_000, timerender },
            { 170_000, seeNozdormu }], 170_000, 180_000 },
        { 32_327, 13_343, 60_790, [{ 10_000, assailant }, { 10_000, destroyer }, { 40_000, assailant },
            { 40_000, destroyer }, { 70_000, chronoMagus }, { 70_000, chronoMagus }, { 70_000, destroyer },
            { 100_000, chronoMagus }, { 100_000, chronoMagus }, { 100_000, assailant }, { 140_000, timerenderRedux }],
            170_000, 180_000 },
    ];

    /// The Might of the Horde's standard and Mystery of the Infinite's hourglass (twice): what comes for them goes for
    /// them, their quest is done if they stand at the end, and lost with them.
    @creature("npc_wrath_guarded_relic")
    struct GuardedRelic
    {
        private enum uint spawnVisual = 23_235, hourglassVisual = 50_057, hourglassNearby = 50_867;

        enum Step : ubyte { next }
        Schedule!Step schedule;
        private uint elapsed;
        private ubyte done;
        private EntityRef guard;
        private bool safe;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(spawnVisual, triggered: true);
            schedule.after(Step.next, 1.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            const relic = relicOf(me);
            if (relic is null)
                return;
            if (!guard)
            {
                guard = me.owner;
                if (relic.summonsSelf)
                {
                    me.castSelf(hourglassVisual, triggered: true);
                    me.castSelf(hourglassNearby, triggered: true);
                    if (guard)
                        me.castSpell(relic.summonsSelf, guard);
                }
            }
            for (; done < relic.assaults.length && relic.assaults[done].at <= elapsed; done++)
                me.castSelf(relic.assaults[done].spell, triggered: true);
            if (!safe && elapsed >= relic.safeAt)
            {
                safe = true;
                if (guard)
                    me.questEvent(guard, relic.quest);
            }
            if (elapsed >= relic.goneAt)
                return me.despawn();
            uint next = done < relic.assaults.length ? relic.assaults[done].at : safe ? relic.goneAt : relic.safeAt;
            schedule.after(Step.next, (next - elapsed).msecs);
            elapsed = next;
        }

        void on(ref CreatureContext me, const ref SpellSummoned e) { me.attack(e.summoned, me.self); }

        void on(ref CreatureContext me, const ref Died e)
        {
            enum uint standardLost = 25_899;

            const relic = relicOf(me);
            if (relic is null || safe)
                return;
            if (!relic.summonsSelf)
                me.sayText(standardLost);
            if (guard)
                me.failQuest(guard, relic.quest);
        }

        private static immutable(Relic)* relicOf(ref CreatureContext me)
        {
            foreach (ref relic; relics)
                if (relic.entry == me.self.entry)
                    return &relic;
            return null;
        }
    }

    /// The player's future self, and past self, who come to help: their words on the way.
    @creature("npc_wrath_infinite_self")
    struct InfiniteSelf
    {
        private enum uint futureYou = 27_899, nozdormu = 27_925, mirrorImage = 49_686;
        private enum uint pointing = 25, remarkEvery = 10_000;
        private static immutable uint[2][2] hello = [[27_239, 27_251], [32_764, 32_769]];
        private static immutable uint[2][2] farewell = [[27_275, 27_287], [32_781, 32_782]];
        private static immutable uint[8][2] remarks = [
            [27_301, 27_304, 27_305, 27_306, 27_307, 27_311, 27_312, 27_313],
            [32_770, 32_771, 32_772, 32_773, 32_774, 32_775, 32_776, 32_777]];

        enum Step : ubyte { greet, warn, remark, point, leave }
        Schedule!Step schedule;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            schedule.after(Step.greet, 1.seconds);
            schedule.after(Step.warn, 7.seconds);
            schedule.every(Step.remark, remarkEvery.msecs);
            schedule.after(Step.point, 167.seconds);
            schedule.after(Step.leave, 182.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            const player = me.owner;
            const size_t which = me.self.entry == futureYou ? 0 : 1;
            if (!player)
                return;
            final switch (step)
            {
            case Step.greet:
                me.castSpell(mirrorImage, player, triggered: true);
                me.face(player);
                me.sayText(hello[which][0], player);
                break;
            case Step.warn:
                me.face(player);
                me.sayText(hello[which][1], player);
                break;
            case Step.remark:
                me.whisperText(remarks[which][me.random(remarks[which].length)], player);
                break;
            case Step.point:
                schedule.cancel(Step.remark);
                me.whisperText(farewell[which][0], player);
                if (const dragon = me.creatureNearby(nozdormu, 100))
                    me.face(dragon);
                me.emote(pointing);
                break;
            case Step.leave:
                me.whisperText(farewell[which][1], player);
                me.despawn(2000);
                break;
            }
        }
    }

    /// ditto: their look is the player's.
    @spell("spell_wrath_infinite_self_image") @spellIds(49_686)
    struct InfiniteSelfImage
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint mirrorImage = 49_889;

            if (!e.target.isPlayer)
                return;
            spell.consume();
            spell.castSpell(e.target, mirrorImage, e.caster);
        }
    }

    /// The hourglass shows its guard what only it saw.
    @spell("spell_wrath_see_nozdormu") @spellIds(seeNozdormu)
    struct SeeNozdormu
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            const guard = spell.ownerOf(e.caster);
            if (!guard.isPlayer || e.value <= 0)
                return;
            spell.consume();
            spell.castSpell(guard, e.value, guard);
        }
    }

    /// The Chain Gun And You: whoever mans the gun calls the injured soldiers out.
    @spell("spell_wrath_call_out_injured_soldier") @spellIds(49_550)
    struct CallOutInjuredSoldier
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            static immutable int[2] calls = [27_083, 27_084];

            if (e.effect != 0)
                return;
            if (const gunner = playerBehind(spell, e.caster))
                spell.say(gunner, calls[spell.random(calls.length)]);
        }
    }

    /// ditto: they run from cover to cover to the gun.
    @creature("npc_wrath_injured_legion_soldier")
    struct InjuredLegionSoldier
    {
        private enum float seesCover = 150;
        private static immutable uint[4] stops = [27_792, 27_793, 27_794, 27_714]; // the covers, then the chain gun
        private static immutable uint[4] thanks = [27_095, 27_096, 27_097, 27_098];

        enum Step : ubyte { run }
        Schedule!Step schedule;
        private ubyte next;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            schedule.after(Step.run, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            for (; next < stops.length; next++)
            {
                Location at;
                if (const stop = me.creatureNearby(stops[next], seesCover))
                    if (me.locationOf(stop, at))
                        return me.moveNow(at, next);
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != next)
                return;
            if (++next < stops.length)
            {
                schedule.after(Step.run, 1.seconds);
                return;
            }
            me.sayText(thanks[me.random(thanks.length)], me.owner);
            if (me.owner)
                me.killCredit(me.owner, me.self.entry);
            me.despawn(4000);
        }
    }
}
