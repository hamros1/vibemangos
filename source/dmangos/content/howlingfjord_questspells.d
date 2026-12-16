/**
 * The creatures and events of Howling Fjord's quests: the cannons and towers marked with flares, the plague mixed at
 * New Agamand, the abomination of Halgrind, Rivenwood's cocoons, the scourging crystals, the Frostblade Shrine's
 * turmoil and the reef bull in love. Timing and lines as TrinityCore has them.
 */
module dmangos.content.howlingfjord_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    // -------------------------------------------------------------------
    // Guide Our Sights
    // -------------------------------------------------------------------

    /// The marker at each of Westguard's two cannons on the Derelict Strand.
    @creature("npc_wrath_westguard_cannon_mark")
    struct CannonMark
    {
        enum uint markCannon = 43_076, controller = 23_805, easternMark = 23_957;
        enum uint fireAtEast = 43_078, fireAtWest = 43_079, cannonfireLine = 22_784, cannonfire = 43_080;
        enum Step : ubyte { fire }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == fireAtEast || e.spell == fireAtWest)
                me.castSelf(cannonfire, triggered: true);
            if (e.spell != markCannon || !e.caster.isPlayer)
                return;
            me.sayText(cannonfireLine, e.caster);
            me.killCredit(e.caster, me.self.entry);
            if (!steps.pending(Step.fire))
                steps.after(Step.fire, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (const gun = me.creatureNearby(controller, 80))
                me.castAs(gun, me.self.entry == easternMark ? fireAtEast : fireAtWest, me.self, triggered: true);
        }
    }

    // -------------------------------------------------------------------
    // Towers of Certain Doom
    // -------------------------------------------------------------------

    private enum uint bravesFlare = 49_625, sergeantsFlare = 49_634;
    private enum Tag marked = tag!"skorn.marked", markedForCannons = tag!"skorn.marked_for_cannons";
    /// Skorn's towers' markers, and the spell that counts each for a player.
    private immutable uint[2][4] towers = [[24_087, 43_067], [24_092, 43_077], [24_093, 43_086], [24_094, 43_087]];

    /// The flare is seen, and marks every tower within its ninety yards.
    @spell("spell_wrath_skorn_flare") @spellIds(bravesFlare, sergeantsFlare)
    struct SkornFlare
    {
        enum uint hordeSmoke = 43_106, allianceSmoke = 43_068;
        enum float reach = 90;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            const alliance = it.spellId == sergeantsFlare;
            it.castSpell(e.caster, alliance ? allianceSmoke : hordeSmoke, e.caster);
            foreach (const ref tower; towers)
            {
                EntityRef[4] near;
                foreach (marker; near[0 .. it.creaturesNearby(e.caster, tower[0], reach, near)])
                    it.signal(marker, alliance ? markedForCannons : marked, cast(int) e.caster.guid);
            }
        }
    }

    @creature("npc_wrath_skorn_tower")
    struct SkornTower
    {
        enum uint smoke = 56_511, cannonfire = 43_069, killCasters = 43_072, towerSmoke = 186_457, towerFire = 186_459;
        enum Step : ubyte { smoke, fire }
        Schedule!Step steps;
        bool cannons;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != marked && e.id != markedForCannons)
                return;
            foreach (const ref tower; towers)
                if (tower[0] == me.self.entry)
                    me.castSpell(tower[1], EntityRef(cast(uint) e.value), triggered: true);
            if (steps.busy)
                return;
            cannons = e.id == markedForCannons;
            steps.after(Step.smoke, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.smoke)
            {
                me.castSelf(smoke, triggered: true);
                steps.after(Step.fire, 15.seconds);
                return;
            }
            if (cannons)
                me.castSelf(cannonfire, triggered: true);
            me.castSelf(killCasters, triggered: true);
            me.respawnObjectsNear(towerSmoke, 35, 30);
            me.respawnObjectsNear(towerFire, 35, 30);
        }
    }

    // -------------------------------------------------------------------
    // Apply Heat and Stir
    // -------------------------------------------------------------------

    /// The vrykul's blood mixed with Harris's samples: mostly one of three failures, one time in ten the right thing.
    @spell("spell_wrath_mixing_vrykul_blood") @spellIds(43_375)
    struct MixingVrykulBlood
    {
        static immutable uint[3] failures = [43_376, 43_378, 43_970];
        enum uint balanced = 43_377;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (e.effect != 1)
                return;
            const roll = it.random(10);
            it.castSpell(e.caster, roll == 9 ? balanced : failures[roll / 3], e.caster);
        }
    }

    /// What is seen at the laboratory's table as something is mixed there.
    @scriptedEvent("event_wrath_new_agamand_laboratory")
    struct NewAgamandLaboratory
    {
        enum uint mixed = 16_128, ruined = 16_133, alive = 15_826;
        enum uint table = 24_042, spurtsAndSmoke = 38_594;
        enum uint ruinedLine = 23_540, comesToLife = 23_071;

        void on(ref EventContext here, const ref EventStarted e)
        {
            Location at;
            if (!here.locationOf(e.source, at))
                return;
            const spot = here.creatureNear(table, at, 100);
            if (!spot)
                return;
            if (e.event == mixed)
                here.castSpell(spot, spurtsAndSmoke, spot);
            else
                here.say(spot, e.event == ruined ? ruinedLine : comesToLife, e.source);
        }
    }

    // -------------------------------------------------------------------
    // Some Assembly Required
    // -------------------------------------------------------------------

    /// The abomination a player assembled: steered by him until he lets go, or blows it up.
    @creature("npc_wrath_mindless_abomination")
    struct MindlessAbomination
    {
        enum uint ping = 43_393, control = 42_168, explosion = 42_166;
        enum Step : ubyte { offer }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.offer, 500.msecs); }

        void on(ref CreatureContext me, Step step) { me.castSpell(ping, me.owner, triggered: true); }

        void on(ref CreatureContext me, const ref AuraRemoved e)
        {
            if (e.spell == control)
                me.despawn(1000);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell == explosion)
                me.despawn(4000); // (the explosion's first pulse)
        }
    }

    // -------------------------------------------------------------------
    // Rivenwood Captives
    // -------------------------------------------------------------------

    private enum uint rivenwoodCaptives = 11_296, freedScout = 24_211;

    @creature("npc_wrath_riven_widow_cocoon")
    struct RivenWidowCocoon
    {
        enum uint summonScout = 43_289;
        static immutable uint[11] others = [43_275, 43_276, 43_277, 43_278, 43_279, 43_280, 43_281, 43_282, 43_283,
            43_284, 43_285]; // widows, a bat, a worg, an undead or a vrykul
        EntityRef opener;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            opener = EntityRef.init;
            me.reactState(Reaction.passive);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!e.after)
                opener = e.attacker.isPlayer ? e.attacker : me.ownerOf(e.attacker);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (!opener.isPlayer)
                return;
            const scout = me.questStatus(opener, rivenwoodCaptives) == QuestProgress.incomplete && me.random(5) == 0;
            me.castAs(opener, scout ? summonScout : others[me.random(others.length)], me.self, triggered: true);
        }
    }

    @creature("npc_wrath_freed_rivenwood_captive")
    struct FreedRivenwoodCaptive
    {
        enum uint firstLine = 22_945, lines = 8;
        enum Step : ubyte { credit, follow, speak }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.credit, 1.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            const rescuer = me.owner;
            final switch (step)
            {
            case Step.credit:
                me.killCredit(rescuer, freedScout);
                me.face(rescuer);
                steps.after(Step.follow, 2.seconds);
                break;
            case Step.follow:
                me.follow(rescuer);
                steps.after(Step.speak, 6.seconds);
                break;
            case Step.speak:
                me.follow(EntityRef.init);
                me.sayText(firstLine + me.random(lines), rescuer);
                me.despawn(6000);
                break;
            }
        }
    }

    // -------------------------------------------------------------------
    // Bring Down Those Shields
    // -------------------------------------------------------------------

    private enum uint crystalShield = 43_874, controllerChannel = 43_878, controllerDone = 43_882;

    @spell("spell_wrath_scourging_crystal_controller") @spellIds(50_133)
    struct CrystalController
    {
        enum uint scourgingCrystal = 24_464;
        enum float reach = 10; // the spell's radius (its scripted area effect hits the caster alone)

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            EntityRef[4] near;
            foreach (crystal; near[0 .. it.creaturesNearby(e.caster, scourgingCrystal, reach, near)])
                if (it.hasAura(crystal, crystalShield) && !it.hasAura(crystal, controllerChannel))
                {
                    it.castSpell(e.caster, controllerChannel, crystal, triggered: false);
                    return;
                }
        }
    }

    /// The crystal, its shield gone, can be broken.
    @creature("npc_wrath_scourging_crystal")
    struct ScourgingCrystal
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer, set: true);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != controllerDone)
                return;
            me.removeAura(me.self, crystalShield);
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        }
    }

    // -------------------------------------------------------------------
    // The Cleansing
    // -------------------------------------------------------------------

    @creature("npc_wrath_inner_turmoil")
    struct InnerTurmoil
    {
        enum uint looks = 50_217, shadowform = 41_408, slowFallForMaster = 50_238;
        enum uint comesOut = 27_368, provokes = 27_369, halfBeaten = 27_370, beaten = 27_371;
        enum Step : ubyte { appear, speak, provoke, fight }
        Schedule!Step steps;
        bool halfSaid;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer, set: true);
            steps.after(Step.appear, 200.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            const player = me.owner;
            final switch (step)
            {
            case Step.appear:
                me.castSpell(looks, player, triggered: true);
                me.castSelf(shadowform, triggered: true);
                steps.after(Step.speak, 1.seconds);
                break;
            case Step.speak:
                me.face(player);
                me.whisperText(comesOut, player);
                me.emote(1);
                steps.after(Step.provoke, 6.seconds);
                break;
            case Step.provoke:
                me.face(player);
                me.whisperText(provokes, player);
                me.emote(25);
                steps.after(Step.fight, 6.seconds);
                break;
            case Step.fight:
                me.castSpell(looks, player, triggered: true);
                me.unitFlags(UnitFlag.immuneToPlayer, set: false);
                me.reactState(Reaction.aggressive);
                me.attack(player);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after > 50 || !e.after || halfSaid)
                return;
            halfSaid = true;
            me.whisperText(halfBeaten, me.owner);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.whisperText(beaten, me.owner);
            me.castSelf(slowFallForMaster, triggered: true);
        }
    }

    // -------------------------------------------------------------------
    // The Way to His Heart...
    // -------------------------------------------------------------------

    private enum uint reefFish = 34_127, thrownFish = 44_454, trueLove = 44_460, reefCow = 24_797;
    private enum uint bellow = 3403, cowsAnswer = 3405;
    private enum Tag lovers = tag!"fjord.reef_lovers";

    /// Anuniaq's Net: three catches in four are fish, the fourth a shark.
    @spell("spell_wrath_anuniaqs_net") @spellIds(21_014)
    struct AnuniaqsNet
    {
        enum uint shark = 24_637;

        void on(ref SpellContext it, const ref SpellCast e)
        {
            if (it.random(4))
                it.giveItem(e.caster, reefFish, 3 + it.random(3));
            else
                it.summon(shark, Location.init, 120_000, e.caster);
        }
    }

    /// The bull that follows the fish, until it meets a cow.
    @creature("npc_wrath_attracted_reef_bull")
    struct AttractedReefBull
    {
        enum uint questComplete = 44_462;
        enum float charm = 10; // how near a cow draws it
        enum Step : ubyte { look }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.playSound(bellow);
            steps.every(Step.look, 500.msecs, 2.seconds);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != thrownFish || !steps.busy)
                return;
            me.emote(35);
            me.playSound(bellow);
            me.follow(e.caster);
        }

        void on(ref CreatureContext me, Step step)
        {
            const cow = me.creatureNearby(reefCow, charm);
            if (!cow || me.hasAura(cow, trueLove))
            {
                if (!me.moving)
                    me.follow(me.owner);
                return;
            }
            steps.clear();
            me.castSelf(questComplete, triggered: true);
            me.castSelf(trueLove, triggered: true);
            me.playSound(bellow);
            Location at;
            if (me.locationOf(cow, at))
            {
                at.x += 2;
                me.moveNow(at, 1);
            }
            me.signal(cow, lovers);
            me.despawn(12_000);
        }
    }

    @creature("npc_wrath_reef_cow")
    struct ReefCow
    {
        enum uint findLove = 23_859;
        enum Step : ubyte { call, answer }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.call, 30.seconds, 60.seconds); }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != lovers || me.hasAura(me.self, trueLove))
                return;
            me.face(e.from);
            me.castSelf(trueLove, triggered: true);
            me.sayText(findLove);
            me.unitFlags(UnitFlag.immuneToPlayer, set: true);
            steps.clear();
            steps.after(Step.answer, 3.seconds);
            me.despawn(12_000);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.playSound(step == Step.call ? bellow : cowsAnswer);
        }
    }
}
