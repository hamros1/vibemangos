/// The Frostmourne room, normal-mode rescue and heroic-mode survival.
module dmangos.content.icecrownfrostmourne;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.icecrownlichking : lichKing, platform;

    package enum Tag harvestTarget = tag!"icecrown.frostmourne_harvest";
    private enum Tag rescueFight = tag!"icecrown.frostmourne_warden";
    private enum uint spiritTerenas = 36_823, spiritWarden = 36_824, wickedSpirit = 39_190, spiritBomb = 39_189;
    private enum uint normalArrival = 72_546, heroicArrival = 73_655, returnVisual = 73_078;
    private enum uint harvestFailure = 72_679, soulRip = 69_397, ripDamage = 69_398, favor = 69_382;
    private enum uint bombVisual = 73_572, bombDamage = 73_576, destroySoul = 74_086;
    package immutable Location spiritRoom = Location(495.708f, -2523.76f, 1050.99f, 3.1765f);
    private immutable Location wardenAt = Location(483.45f, -2523.98f, 1050.99f, 0.036f);
    private enum uint[4] harvest = [68_980, 74_325, 74_326, 74_327];
    private enum uint[4] heroicHarvest = [73_654, 74_295, 74_296, 74_297];

    // The DBC's force-cast summons a transport. The encounter moves each victim directly after the normal aura
    // expires or after the heroic aura's first tick. The heroic aura has no expiry of its own.
    immutable SpellRule[] spellRules = [
        SpellRule(harvest[0], effectChances: [100, 100, 0]), SpellRule(harvest[1], effectChances: [100, 100, 0]),
        SpellRule(harvest[2], effectChances: [100, 100, 0]), SpellRule(harvest[3], effectChances: [100, 100, 0]),
        SpellRule(heroicHarvest[0], effectChances: [100, 100, 0], effectRadius: [100, 100, 0]),
        SpellRule(heroicHarvest[1], effectChances: [100, 100, 0], effectRadius: [100, 100, 0]),
        SpellRule(heroicHarvest[2], effectChances: [100, 100, 0], effectRadius: [100, 100, 0]),
        SpellRule(heroicHarvest[3], effectChances: [100, 100, 0], effectRadius: [100, 100, 0]),
    ];

    package struct Frostmourne
    {
        private struct Prisoner { EntityRef player; Location origin; }
        private Prisoner[] prisoners;
        private EntityRef ally, warden;
        private EntityRef[] hazards;
        private uint secondsInside;
        private bool heroic, rescued;

        /// Whether anyone is in there.
        @property bool occupied() const { return prisoners.length != 0; }

        /// Whether `player` is.
        bool holds(EntityRef player) const
        {
            import std.algorithm.searching : canFind;

            return prisoners.canFind!(prisoner => prisoner.player == player);
        }

        bool admit(ref CreatureContext king, EntityRef player, bool heroicMode)
        {
            import std.algorithm.searching : canFind;

            Location origin;
            if (!king.locationOf(player, origin) || origin.distanceSq(platform) > 85 * 85
                || prisoners.canFind!(prisoner => prisoner.player == player))
                return false;
            const first = !prisoners.length;
            prisoners ~= Prisoner(player, origin);
            heroic = heroicMode;
            king.castAs(player, heroic ? heroicArrival : normalArrival, player, triggered: true);
            if (first)
                prepare(king, player);
            return true;
        }

        private void prepare(ref CreatureContext king, EntityRef player)
        {
            secondsInside = 0;
            rescued = false;
            ally = king.summon(spiritTerenas, spiritRoom);
            if (ally)
            {
                king.sayAs(ally, 38_114, player);
                king.sayAs(ally, heroic ? 38_116 : 38_115, player);
                king.castAs(ally, favor, ally, triggered: true);
            }
            if (!heroic)
            {
                warden = king.summon(spiritWarden, wardenAt);
                if (warden)
                    king.signal(warden, rescueFight, cast(int) player.guid);
            }
        }

        void wardenDied(EntityRef who)
        {
            if (who == warden)
                rescued = true;
        }

        bool update(ref CreatureContext king)
        {
            if (!prisoners.length)
                return false;
            ++secondsInside;
            size_t remaining;
            foreach (prisoner; prisoners)
            {
                if (king.alive(prisoner.player))
                    prisoners[remaining++] = prisoner;
                else
                {
                    king.sayText(38_044);
                    king.castSelf(harvestFailure, triggered: true);
                    king.teleport(prisoner.player, prisoner.origin);
                }
            }
            prisoners = prisoners[0 .. remaining];
            if (!prisoners.length)
            {
                dismiss(king);
                return false;
            }
            if (heroic)
            {
                addHeroicHazards(king);
                if (secondsInside >= 40)
                    restoreEveryone(king);
            }
            else if (rescued || !king.alive(ally) || secondsInside >= 60)
            {
                king.sayText(38_043);
                if (!rescued && warden)
                    foreach (prisoner; prisoners)
                        king.castAs(warden, destroySoul, prisoner.player, triggered: true);
                restoreEveryone(king);
            }
            return prisoners.length != 0;
        }

        /// A bomb somewhere in the room each second (73581) and one over a prisoner every other (74299), and a
        /// wicked spirit every third.
        private void addHeroicHazards(ref CreatureContext king)
        {
            Location anywhere = spiritRoom;
            anywhere.x += cast(int) king.random(35) - 17;
            anywhere.y += cast(int) king.random(27) - 13;
            dropBomb(king, anywhere);
            if (secondsInside % 2 == 0)
            {
                Location above;
                if (king.locationOf(prisoners[king.random(cast(uint) prisoners.length)].player, above))
                {
                    above.z = spiritRoom.z;
                    dropBomb(king, above);
                }
            }
            if (secondsInside % 3 == 0)
                if (const spirit = king.summon(wickedSpirit, anywhere, 25_000))
                    hazards ~= spirit;
        }

        private void dropBomb(ref CreatureContext king, Location at)
        {
            at.z += 11;
            if (const bomb = king.summon(spiritBomb, at, 10_000))
                hazards ~= bomb;
        }

        void restoreEveryone(ref CreatureContext king)
        {
            foreach (prisoner; prisoners)
            {
                king.removeAura(prisoner.player, heroic ? heroicArrival : normalArrival);
                if (king.alive(prisoner.player))
                    king.castAs(prisoner.player, returnVisual, prisoner.player, triggered: true);
                king.teleport(prisoner.player, prisoner.origin);
            }
            prisoners = null;
            dismiss(king);
        }

        private void dismiss(ref CreatureContext king)
        {
            foreach (actor; hazards)
                king.despawn(actor);
            if (ally)
                king.despawn(ally);
            if (warden)
                king.despawn(warden);
            hazards = null;
            ally = warden = EntityRef.init;
            rescued = false;
        }
    }

    @spell("spell_icecrown_harvest_souls")
    @spellIds(harvest[0], harvest[1], harvest[2], harvest[3],
        heroicHarvest[0], heroicHarvest[1], heroicHarvest[2], heroicHarvest[3])
    struct HarvestSoul
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer)
                s.exclude();
        }

        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.effect != 1 || !e.target.isPlayer || e.caster.entry != lichKing || !s.inCombat(e.caster))
                return;
            if (!s.health(e.target))
                s.castSpell(e.caster, harvestFailure, e.caster);
            else if (e.expired)
                s.signal(e.caster, harvestTarget, cast(int) e.target.guid);
        }

        void on(ref SpellContext s, const ref AuraTickEnded e)
        {
            import std.algorithm.searching : canFind;

            if (e.effect == 0 && e.target.isPlayer && e.caster.entry == lichKing && s.health(e.target)
                && heroicHarvest[].canFind(s.spellId))
            {
                s.removeAura(e.target, s.spellId);
                s.signal(e.caster, harvestTarget, cast(int) e.target.guid);
            }
        }
    }

    @creature("npc_wrath_terenas_menethil")
    struct Terenas
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.self.entry == spiritTerenas)
                me.reactState(Reaction.defensive);
            else
                me.reactState(Reaction.passive);
        }
    }

    @creature("npc_wrath_spirit_warden")
    struct Warden
    {
        enum Step : ubyte { rip, ripTick }
        Schedule!Step steps;
        EntityRef prisoner;
        ubyte secondsRipped;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != rescueFight)
                return;
            auto target = me.creatureNearby(spiritTerenas, 55);
            if (!target)
                target = EntityRef(cast(uint) e.value);
            me.castSelf(69_383, triggered: true);
            me.attack(target);
            if (target.isCreature)
                me.attack(target, me.self);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.rip, 4.seconds, 12.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.rip)
            {
                prisoner = me.victim;
                secondsRipped = 0;
                if (prisoner && me.castSpell(soulRip, prisoner) == ActionResult.ok)
                    steps.after(Step.ripTick, 1.seconds);
            }
            else if (me.hasAura(prisoner, soulRip))
            {
                me.castCustom(me.self, ripDamage, prisoner, [++secondsRipped * 5000, 0, 0]);
                steps.after(Step.ripTick, 1.seconds);
            }
        }

    }

    @spell("spell_icecrown_destroy_soul")
    @spellIds(destroySoul)
    struct DestroySoul
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer || s.location(e.target).distanceSq(spiritRoom) > 60 * 60)
                s.exclude();
        }
    }

    @creature("boss_wrath_spirit_bomb")
    struct SpiritBomb
    {
        enum Step : ubyte { explode }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
            me.castSelf(bombVisual, triggered: true);
            auto lower = me.location;
            lower.z = spiritRoom.z;
            me.moveNow(lower, 1);
            steps.after(Step.explode, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(bombDamage, triggered: true);
            me.despawn(1000);
        }
    }
}
