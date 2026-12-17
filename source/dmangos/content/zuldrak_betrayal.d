/**
 * Betrayal (Zul'Drak): Overlord Drakuru shows his army at the top of Voltarus, sees through the disguise and is fought
 * with his own trolls, and the Lich King comes for him. The order and times of the scene, and where everyone stands,
 * are TrinityCore 3.3.5's (its `smart_scripts`); the lines `broadcast_text`'s.
 */
module dmangos.content.zuldrak_betrayal;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint betrayal = 12_713, betrayed = 28_998, troll = 28_931, lichKing = 28_498;
    private enum uint groundBunny = 28_960, cornerBunny = 29_100;
    private enum uint despawnTrolls = 61_492, scourgeDisguise = 51_966, disguiseExpiring = 52_010;
    private enum Tag awake = tag!"zuldrak.betrayal.awake", execute = tag!"zuldrak.betrayal.execute";
    private enum Tag plead = tag!"zuldrak.betrayal.plead";

    /// Overlord Drakuru below: whoever comes to betray him is taken up, where he waits (one of him for all).
    @creature("npc_wrath_overlord_drakuru")
    struct OverlordDrakuru
    {
        private enum uint menu = 9731, accompany = 0, toTheTop = 52_863, sceneMs = 600_000;
        private static immutable Location top = Location(6175.2, -2017.7, 590.96, 2.95);

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.menu != menu || e.option != accompany
                    || me.questStatus(e.player, betrayal) == QuestProgress.none)
                return;
            me.consume();
            me.closeGossip(e.player);
            me.castAs(e.player, toTheTop, e.player, triggered: true);
            if (!me.creatureNearby(betrayed, 300))
                me.summon(betrayed, top, sceneMs);
        }
    }

    /// "Drop Disguise": what the Scourge's keen eyes cast about them; a disguise near begins to fail.
    @spell("spell_wrath_drop_disguise") @spellIds(52_335, 54_089)
    struct DropDisguise
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            if (spell.hasAura(e.target, scourgeDisguise) && !spell.hasAura(e.target, disguiseExpiring))
                spell.castSpell(e.target, disguiseExpiring, e.target);
        }
    }

    @creature("npc_wrath_drakuru_betrayed")
    struct DrakuruBetrayed
    {
        private enum uint shadowBolt = 54_113, blightCrystal = 54_087, blightFog = 54_104, spotlight = 53_104;
        private enum uint teleportVisual = 51_347, dropDisguise = 54_089, death = 54_248, skullMissile = 54_250;
        private enum uint behold = 29_441, firstOfMany = 29_442, treachery = 29_885, scepterGlows = 29_886;
        private enum uint enough = 29_922, foolish = 29_923, pleads = 29_969;
        private enum uint lastWish = 202_357, trollMs = 600_000, beatenAt = 10, abandonedMs = 90_000;
        private static immutable uint[6] taunts = [29_916, 29_917, 29_918, 29_919, 29_920, 29_921];
        private static immutable Location[4] corners = [Location(6184.15, -1970.17, 586.842),
            Location(6222.85, -2026.63, 586.842), Location(6127.51, -2008.65, 586.842),
            Location(6166.28, -2065.31, 586.842)];
        private static immutable Location portal = Location(6141.84, -2011.34, 590.396, 6.04);
        private static immutable Location wish = Location(6185.99, -2029.7, 590.878);

        static immutable Ability[] abilities = [
            { label: "bolt", spell: shadowBolt, when: enemiesBeyond(10), first: span(3000), every: span(3000, 7000) },
            { label: "crystal", spell: blightCrystal, aim: Aim.random, first: span(5000, 7500),
                every: span(10_000, 20_000) },
            { label: "fog", spell: blightFog, aim: Aim.self, first: span(45_000), every: span(60_000) },
        ];
        Abilities!abilities casts;

        static immutable Beat[] showing = [
            { at: 5000, text: behold },
            { at: 9500, call: "cornersFlash" },
            { at: 10_000, call: "raiseTrolls" },
            { at: 15_000, text: firstOfMany },
            { at: 15_500, spell: dropDisguise },
            { at: 25_500, text: treachery, call: "turnOnThem" },
        ];
        static immutable Beat[] ending = [
            { at: 5000, text: foolish },
            { at: 8000, call: "callMaster" },
        ];
        Sequence!(showing, "showing") show;
        Sequence!(ending, "ending") end;

        enum Step : ubyte { taunt, clearFog, abandoned, fall }
        Schedule!Step timers;
        bool beaten;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.deathPrevention(on: true);
            me.combatMovement(on: false);
            show.start();
        }

        void cornersFlash(ref CreatureContext me) { corner(me, teleportVisual); }

        void raiseTrolls(ref CreatureContext me)
        {
            foreach (ref at; corners)
                me.summon(troll, at, trollMs);
        }

        void turnOnThem(ref CreatureContext me)
        {
            EntityRef[40] players;
            EntityRef[8] trolls;

            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.reactState(Reaction.aggressive);
            foreach (one; trolls[0 .. me.creaturesNearby(troll, 100, trolls[])])
                me.signal(one, awake);
            foreach (player; players[0 .. me.playersNearby(60, players[])])
            {
                me.whisperText(scepterGlows, player);
                me.attack(player);
            }
            timers.after(Step.abandoned, abandonedMs.msecs);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            timers.cancel(Step.abandoned);
            timers.after(Step.taunt, (15_000 + me.random(10_000)).msecs);
            corner(me, spotlight);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell == blightFog)
                timers.after(Step.clearFog, 15.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (beaten || !me.inCombat || e.after > beatenAt)
                return;
            beaten = true;
            me.evade();
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            timers.clear();
            me.removeAura(me.self, blightFog);
            if (!beaten)
            {
                timers.after(Step.abandoned, abandonedMs.msecs);
                return;
            }
            me.setHealthPercent(beatenAt);
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.sayText(enough);
            me.castSelf(despawnTrolls, triggered: true);
            if (const player = me.playerNearby(50))
                me.face(player);
            end.start();
        }

        void callMaster(ref CreatureContext me)
        {
            if (const master = me.summon(lichKing, portal, 120_000))
                me.face(master);
            else
                timers.after(Step.fall, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == plead)
                me.sayText(pleads);
            else if (e.id == execute)
            {
                me.castSelf(death, triggered: true);
                me.castSelf(skullMissile, triggered: true);
                me.summonObject(lastWish, wish, 120);
                timers.after(Step.fall, 1500.msecs);
            }
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            removeSpotlights(me);
            me.despawn(2000);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.taunt:
                me.sayText(taunts[me.random(taunts.length)]);
                timers.after(Step.taunt, (20_000 + me.random(15_000)).msecs);
                break;
            case Step.clearFog: me.removeAura(me.self, blightFog); break;
            case Step.abandoned:
                me.castSelf(despawnTrolls, triggered: true);
                removeSpotlights(me);
                me.despawn();
                break;
            case Step.fall:
                me.deathPrevention(on: false);
                me.die();
                break;
            }
        }

        private void corner(ref CreatureContext me, uint spell)
        {
            EntityRef[4] bunnies;
            foreach (bunny; bunnies[0 .. me.creaturesNearby(cornerBunny, 100, bunnies[])])
                me.castAs(bunny, spell, bunny, triggered: true);
        }

        private void removeSpotlights(ref CreatureContext me)
        {
            EntityRef[4] bunnies;
            foreach (bunny; bunnies[0 .. me.creaturesNearby(cornerBunny, 100, bunnies[])])
                me.removeAura(bunny, spotlight);
        }
    }

    /// Drakuru's skull, where it falls.
    @spell("spell_wrath_drakurus_skull") @spellIds(54_250)
    struct DrakurusSkull
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint spawnSkull = 54_253;

            spell.consume();
            if (e.target.entry == groundBunny)
                spell.castSpell(e.target, spawnSkull, e.target);
        }
    }

    /// His trolls stand in their corners until a Scepter of Domination takes one.
    @creature("npc_wrath_blightblood_troll")
    struct BlightbloodTroll
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.owner) // (others stand a floor below, and fight)
                me.reactState(Reaction.passive);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == awake)
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == despawnTrolls)
                me.despawn();
        }
    }

    /// The Lich King, come to Voltarus for Drakuru (the same creature visits Drak'Tharon, where this does nothing).
    @creature("npc_wrath_lich_king_voltarus")
    struct LichKingInVoltarus
    {
        private enum uint portalVisual = 51_807, touchOfDeath = 54_236;
        private static immutable Location[3] way = [Location(6145.52, -2012.26, 590.88),
            Location(6164.27, -2016.9, 590.878), Location(6142.25, -2011.58, 590.869)];
        private enum uint inside = 0, before = 1, back = 2;

        static immutable Beat[] judgement = [
            { at: 4000, text: 29_986 }, // "You have failed me, Drakuru!"
            { at: 14_000, text: 29_982, call: "touch" },
            { at: 17_000, call: "strike" },
            { at: 22_000, text: 29_983, call: "regard" }, // "As for you..."
            { at: 27_000, text: 29_984 },
            { at: 39_000, text: 29_989 },
            { at: 44_000, text: 29_985 },
            { at: 54_000, call: "leave" },
        ];
        Sequence!(judgement, "judgement") scene;
        EntityRef drakuru;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.owner.entry != betrayed)
                return;
            drakuru = me.owner;
            if (const bunny = me.creatureNearby(groundBunny, 15))
                me.castAs(bunny, portalVisual, bunny, triggered: true);
            me.moveNow(way[inside], inside, run: false);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (!drakuru)
                return;
            if (e.point == inside)
            {
                me.signal(drakuru, plead);
                me.moveNow(way[before], before, run: false);
            }
            else if (e.point == before)
                scene.start();
            else if (e.point == back)
            {
                if (const bunny = me.creatureNearby(groundBunny, 15))
                    me.removeAura(bunny, portalVisual);
                me.despawn();
            }
        }

        void touch(ref CreatureContext me) { me.castSpell(touchOfDeath, drakuru); }

        void strike(ref CreatureContext me) { me.signal(drakuru, execute); }

        void regard(ref CreatureContext me)
        {
            if (const player = me.playerNearby(100))
                me.face(player);
        }

        void leave(ref CreatureContext me) { me.moveNow(way[back], back, run: false); }
    }
}
