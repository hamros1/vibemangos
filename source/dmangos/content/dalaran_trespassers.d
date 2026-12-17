/// Guards who turn away the other side's players (Dalaran, the Argent Tournament), and Minigob Manabonk.
module dmangos.content.dalaran_trespassers;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package bool isAlliance(ubyte race) pure nothrow @nogc @safe
    {
        // human, dwarf, night elf, gnome, draenei
        enum uint allianceRaces = 1 << 1 | 1 << 3 | 1 << 4 | 1 << 7 | 1 << 11;
        return (allianceRaces >> race) & 1;
    }

    unittest { assert(isAlliance(1) && isAlliance(11) && !isAlliance(2) && !isAlliance(10)); }

    // Whether `who` is within `range` yards and behind the creature: a guard faces those who have not passed yet.
    private bool passed(ref CreatureContext me, EntityRef who, float range)
    {
        import std.math : cos, sin;

        Location at;
        if (me.distanceTo(who) > range || !me.locationOf(who, at))
            return false;
        const here = me.location;
        return (at.x - here.x) * cos(here.orientation) + (at.y - here.y) * sin(here.orientation) < 0;
    }

    /// The Silver Enclave's and the Sunreaver's Sanctuary's mages teleport the other side's players out. The disguises
    /// of A Meeting With The Magister and An Audience With The Arcanist pass.
    @creature("npc_wrath_dalaran_sanctuary_mages")
    struct SanctuaryMage
    {
        enum uint silverCovenantMage = 29_254, applebough = 29_547, sweetberry = 29_715;
        enum uint leaveEnclave = 54_028, leaveSanctuary = 54_029;
        enum float sight = 65, doorway = 32, reach = 12;
        static immutable uint[6] excused = [70_971, 70_972, 70_973, 70_974, leaveEnclave, leaveSanctuary];

        void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

        // own sight: pets bring their owners out too
        void on(ref CreatureContext me, const ref UnitInSight e)
        {
            const player = e.unit.isPlayer ? e.unit : me.ownerOf(e.unit);
            if (!player.isPlayer || me.distanceTo(player) > sight || !me.alive(player))
                return;
            const enclave = me.self.entry == silverCovenantMage;
            if (isAlliance(me.raceOf(player)) == enclave)
                return;
            foreach (aura; excused)
                if (me.hasAura(player, aura))
                    return;
            // Those outdoors, by the fruit vendors, let the street go by.
            if (me.creatureNearby(enclave ? applebough : sweetberry, doorway) && !passed(me, player, reach))
                return;
            me.castSpell(enclave ? leaveEnclave : leaveSanctuary, player);
        }
    }

    /// The tournament pavilions' guards, the same at their doors.
    @creature("npc_wrath_argent_tournament_pavilion_guards")
    struct PavilionGuard
    {
        enum uint sunreaverPavilion = 4676, silverCovenantPavilion = 4677;
        enum uint sunreaverGuardian = 33_543, leaveCovenant = 63_986, leaveSunreavers = 63_987;

        void on(ref CreatureContext me, const ref Spawned e) { me.combatMovement(on: false); }

        // own sight: five yards behind it alone
        void on(ref CreatureContext me, const ref UnitInSight e)
        {
            if (!e.unit.isPlayer || !me.alive(e.unit) || !passed(me, e.unit, 5))
                return;
            const sunreavers = me.self.entry == sunreaverGuardian;
            const area = me.areaId;
            if ((area != sunreaverPavilion && area != silverCovenantPavilion)
                    || isAlliance(me.raceOf(e.unit)) != sunreavers
                    || me.hasAura(e.unit, leaveCovenant) || me.hasAura(e.unit, leaveSunreavers))
                return;
            me.castAs(e.unit, sunreavers ? leaveSunreavers : leaveCovenant, e.unit, triggered: true);
        }
    }

    /// Minigob Manabonk comes (game event 2033) as often as Dalaran is busy, turns a player into a sheep and writes
    /// to him.
    @creature("npc_wrath_minigob_manabonk")
    struct MinigobManabonk
    {
        enum uint unseenModel = 11_686, teleportVisual = 51_347, manabonk = 61_839, improvedBlink = 61_995;
        enum uint laughEmote = 153, mountedAura = 78, apology = 264;
        enum float cityRadius = 450, cityFloor = 550; // Dalaran floats over the Crystalsong Forest
        enum Step : ubyte { arrive, laugh, wander, stand, bonk, laughAgain, blink, leave }
        Schedule!Step sequence;
        EntityRef victim;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.display(unseenModel);
            sequence.after(Step.arrive, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.arrive:
                arrive(me);
                break;
            case Step.laugh:
                me.emote(laughEmote);
                sequence.after(Step.wander, 3.seconds);
                break;
            case Step.wander:
                me.wander(8);
                sequence.after(Step.stand, 60.seconds);
                break;
            case Step.stand:
                me.follow(EntityRef.init);
                sequence.after(Step.bonk, 2.seconds);
                break;
            case Step.bonk:
                if (!me.alive(victim))
                {
                    me.despawn();
                    return;
                }
                me.castSpell(manabonk, victim, triggered: true);
                me.templateLetter(victim, apology, 300 + me.random(601));
                sequence.after(Step.laughAgain, 8.seconds);
                break;
            case Step.laughAgain:
                me.emote(laughEmote);
                sequence.after(Step.blink, 3.seconds);
                break;
            case Step.blink:
                me.castSelf(improvedBlink, triggered: true);
                sequence.after(Step.leave, 4.seconds);
                break;
            case Step.leave:
                me.despawn();
                break;
            }
        }

        // One chance in a hundred for each player about: with a hundred he always comes. He appears where his victim
        // stands.
        private void arrive(ref CreatureContext me)
        {
            EntityRef[100] about;
            size_t count;
            foreach (player; about[0 .. me.playersNearby(cityRadius, about[])])
            {
                Location at;
                if (me.locationOf(player, at) && at.z > cityFloor && !me.hasAuraType(player, mountedAura))
                    about[count++] = player;
            }
            if (!count || me.random(100) >= count)
            {
                me.despawn();
                return;
            }
            victim = about[me.random(cast(uint) count)];
            Location at;
            me.locationOf(victim, at);
            me.teleport(at);
            me.display(0);
            me.castSelf(teleportVisual, triggered: true);
            sequence.after(Step.laugh, 2.seconds);
        }
    }
}
