/// Quests of the old world, Outland and Northrend's edge as 3.3.5a has them: the spells their items, objects and
/// creatures cast that only name what they do (`Spell.dbc`: a dummy, a script effect, an aura with nothing in it).
module dmangos.content.wrathworld_quests;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : seconds;
    import dmangos.content.northrend_questcasts : playerBehind;

    /// Whether `player` has `quest` in its log.
    private bool hasQuest(ref SpellContext spell, EntityRef player, uint quest)
    {
        const progress = spell.questStatus(player, quest);
        return progress == QuestProgress.incomplete || progress == QuestProgress.complete;
    }

    private enum uint collectingFallout = 12_709;

    /// (Its other effect is the failure, the script's to bring.)
    immutable SpellRule[] spellRules = [SpellRule(collectingFallout, effectChances: [25, 0, 100])];

    /// The Only Cure is More Green Glow: one time in four the phial fills; else it spills.
    @spell("spell_wrath_collecting_fallout") @spellIds(collectingFallout)
    struct CollectingFallout
    {
        private enum uint radiationPoisoning = 11_638;

        void on(ref SpellContext spell, const ref EffectFailed e)
        {
            if (e.effect == 0)
                spell.castSpell(e.caster, radiationPoisoning, e.caster);
        }
    }

    /// The choice between the Oracles and the Frenzyheart (Just Following Orders, A Hero's Burden): the first amount is
    /// the faction, the second the standing it gives; the other's falls by their spillover.
    @spell("spell_wrath_chosen_tribe") @spellIds(53_475, 53_487, 54_015)
    struct ChosenTribe
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            if (e.effect == 0)
                spell.raiseReputation(e.caster, e.value, spell.effectValue(1));
        }
    }

    /// The Cove Cannon in Theramore's harbour: its blast burns the gunner's mark.
    @spell("spell_wrath_cove_cannon") @spellIds(42_578)
    struct CoveCannon
    {
        private enum uint cannonBlast = 42_576;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.castCustom(e.target, cannonBlast, e.target, [e.value, 0, 0]);
        }
    }

    /// Runeforging: Preparation For Battle: any rune on the weapon will do.
    @spell("spell_wrath_runeforging_credit")
    @spellIds(53_323, 53_331, 53_341, 53_342, 53_343, 53_344, 54_446, 54_447)
    struct RuneforgingCredit
    {
        private enum uint preparation = 12_842, credit = 54_586;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 1)
                return;
            spell.consume();
            if (spell.questStatus(e.caster, preparation) == QuestProgress.incomplete)
                spell.castSpell(e.caster, credit, e.caster);
        }
    }

    /// Spells that make their target cast another on itself: the amount is that spell. (The Emblazoned Runeblade's
    /// sword takes the plain one with it, so the cast is no free one.)
    @spell("spell_wrath_casts_amount_on_itself") @spellIds(44_876, 51_770)
    struct CastsAmountOnItself
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            const who = e.target ? e.target : e.caster;
            if (e.effect != 0 || e.value <= 0)
                return;
            spell.consume();
            spell.castSpell(who, e.value, who, triggered: false);
        }
    }

    /// Portals for those on a quest: the first amount is the way through, the second the quest.
    @spell("spell_wrath_quest_portal")
    @spellIds(53_099, 57_896, 58_418, 58_420, 59_064, 59_065, 59_439, 60_900)
    struct QuestPortal
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            if (e.effect != 0 || e.value <= 0 || !e.target.isPlayer)
                return;
            if (hasQuest(spell, e.target, spell.effectValue(1)))
                spell.castSpell(e.target, e.value, e.target);
        }
    }

    /// Survey Alcaz Island: the flight's aura stays on as long as the flight does.
    @spell("spell_wrath_alcaz_survey") @spellIds(42_385)
    struct AlcazSurvey
    {
        private enum uint credit = 42_316;

        void on(ref SpellContext spell, const ref AuraEnded e) { spell.castSpell(e.target, credit, e.target); }
    }

    /// Recover the Cargo!: the wreckage holds a strongbox, or a murloc.
    @spell("spell_wrath_salvage_wreckage") @spellIds(42_287)
    struct SalvageWreckage
    {
        private enum uint lockbox = 42_288, mirefin = 42_289;

        void on(ref SpellContext spell, const ref SpellCast e)
        {
            spell.castSpell(e.caster, spell.random(2) == 0 ? lockbox : mirefin, e.caster);
        }
    }

    /// Corrosion Prevention: the zapper works only on one whom a power core has just charged.
    @spell("spell_wrath_ooze_zap") @spellIds(42_489)
    struct OozeZap
    {
        private enum uint energized = 42_490, channel = 42_483;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            spell.consume();
            if (e.target.isCreature && spell.hasAura(e.caster, energized))
                spell.castSpell(e.caster, channel, e.target, triggered: false);
        }
    }

    /// Channels at a creature that do their work as they end: each tick's spell goes from the player to the creature.
    private struct ChannelTick { uint channel, casts; }

    private immutable ChannelTick[] channelTicks = [
        { 42_483, 42_485 }, // Ooze Channel: its end, at which the ooze gives its credit
        { 48_712, 48_714 }, // the Rod of Compulsion: Compelled
    ];

    @spell("spell_wrath_quest_channel_tick") @spellIds(42_483, 48_712)
    struct QuestChannelTick
    {
        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            foreach (ref row; channelTicks)
                if (row.channel == spell.spellId && e.caster.isPlayer)
                    spell.castSpell(e.caster, row.casts, e.target);
        }
    }

    /// A Zeppelin Power Core: every two seconds it charges those near it who prevent corrosion.
    @creature("npc_wrath_zeppelin_power_core")
    struct ZeppelinPowerCore
    {
        private enum uint corrosion = 11_174, energized = 42_490;
        private enum float reach = 40;

        enum Step : ubyte { pulse }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.pulse, 2.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            EntityRef[40] near;
            foreach (player; near[0 .. me.playersNear(reach, near[])])
                if (me.questStatus(player, corrosion) == QuestProgress.incomplete && !me.hasAura(player, energized))
                    me.castAs(player, energized, player, triggered: true);
            steps.after(Step.pulse, 2.seconds);
        }
    }

    /// The Eyes of Grillok: the eye goes into the player who holds it for three seconds.
    @spell("spell_wrath_absorb_eye_of_grillok") @spellIds(38_554)
    struct AbsorbEyeOfGrillok
    {
        private enum uint eyeOfGrillok = 38_495;

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            if (!e.target.isCreature || spell.hasAura(e.caster, eyeOfGrillok))
                return;
            spell.castSpell(e.caster, eyeOfGrillok, e.caster); // (the eye, gone, could not have it tick)
            spell.despawn(e.target);
        }
    }

    /// The eye held: every five seconds it looks for the place it must be brought to.
    @spell("spell_wrath_eye_of_grillok") @spellIds(38_495)
    struct EyeOfGrillok
    {
        private enum uint creditMarker = 22_177, credit = 38_530, eyesOfGrillok = 10_813;
        private enum float reach = 10;

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            spell.consume();
            EntityRef[1] marker;
            if (spell.questStatus(e.target, eyesOfGrillok) != QuestProgress.incomplete
                || spell.creaturesNearby(e.target, creditMarker, reach, marker[]) == 0)
                return;
            spell.castSpell(e.target, credit, marker[0]); // (the quest counts the cast)
            spell.removeAura(e.target, spell.spellId);
        }
    }

    /// Disguises, by whom they are to fit: the spell that gives one, a man's and a woman's.
    private struct Disguise { uint spell, male, female; }

    private immutable Disguise[] disguises = [
        { 45_759, 45_760, 45_762 }, // It Was The Orcs, Honest!: a Warsong orc
        { 48_917, 32_756, 32_756 }, // Who Are They?: the shadowy disguise, again
        { 69_672, 70_974, 70_973 }, // A Meeting With The Magister: a Sunreaver
        { 69_673, 70_972, 70_971 }, // An Audience With The Arcanist: of the Silver Covenant
    ];

    @spell("spell_wrath_quest_disguise") @spellIds(45_759, 48_917, 69_672, 69_673)
    struct QuestDisguise
    {
        private enum ubyte female = 1;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            const who = e.target ? e.target : e.caster;
            if (e.effect != 0 || !who.isPlayer)
                return;
            spell.consume();
            foreach (ref row; disguises)
                if (row.spell == spell.spellId)
                    spell.castSpell(who, spell.genderOf(who) == female ? row.female : row.male, who);
        }
    }

    /// The Sunfury's three control units: each has an Arcano-Scorp of its own to drive.
    @spell("spell_wrath_arcano_scorp_control") @spellIds(37_867, 37_892, 37_894)
    struct ArcanoScorpControl
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.castSpell(e.target, spell.spellId + 1, e.target); // (37868, 37893, 37895)
        }
    }

    /// What a fumper may bring up.
    private enum : uint { sandGnome = 22_483, matureBoneSifter = 22_482, haiShulud = 22_038 }
    private enum uint fumpedStayMs = 120_000; // as Summon Hai'Shulud's (39248)

    private void surfaces(ref SpellContext spell, EntityRef player, uint entry)
    {
        spell.summon(entry, spell.location(player), fumpedStayMs, player);
    }

    /// Fumping: the thumping done, a sand gnome or a bone sifter comes up.
    @spell("spell_wrath_fumping") @spellIds(39_238)
    struct Fumping
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.expired)
                surfaces(spell, e.target, spell.random(2) == 0 ? sandGnome : matureBoneSifter);
        }
    }

    /// The Big Bone Worm: ditto at a dead clefthoof, which may bring up Hai'shulud; the carcass is gone.
    @spell("spell_wrath_fumping_for_hai_shulud") @spellIds(39_246)
    struct FumpingForHaiShulud
    {
        private static immutable uint[3] comes = [sandGnome, matureBoneSifter, haiShulud];
        private enum uint clefthoof = 22_105;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.target.entry == clefthoof)
                spell.despawn(e.target);
        }

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.expired)
                surfaces(spell, e.target, comes[spell.random(comes.length)]);
        }
    }

    /// The Motivate-a-Tron (A Few Good Gnomes) and Vol'jin's War Drums (Trollin' For Volunteers): the citizen goes, and
    /// a volunteer comes in its place, which follows; that is one for the quest.
    @spell("spell_wrath_recruits_citizen") @spellIds(74_035, 75_102)
    struct RecruitsCitizen
    {
        private static struct Recruit { uint quest, citizen, motivate; }
        private static immutable Recruit[4] recruits = [
            Recruit(25_229, 39_623, 73_943), Recruit(25_229, 39_253, 74_080),
            Recruit(25_461, 40_257, 75_086), Recruit(25_461, 40_256, 75_088)];

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            foreach (ref const r; recruits)
                if (e.target.entry == r.citizen && spell.questStatus(e.caster, r.quest) == QuestProgress.incomplete)
                {
                    spell.castSpell(e.caster, r.motivate, e.target);
                    spell.despawn(e.target);
                    return;
                }
        }
    }

    /// Socrethar's Stone: from the Invasion Point to Socrethar's Seat, and back.
    @spell("spell_wrath_socrethars_stone") @spellIds(35_745)
    struct SocretharsStone
    {
        private enum uint invasionPoint = 3900, socretharsSeat = 3742; // AreaTable.dbc
        private enum uint portalToSeat = 35_743, portalBack = 35_744;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const area = spell.zoneAndAreaOf(e.caster)[1];
            if (area == invasionPoint)
                spell.castSpell(e.caster, portalToSeat, e.caster);
            else if (area == socretharsSeat)
                spell.castSpell(e.caster, portalBack, e.caster);
        }
    }

    /// Teleport This!: the forgelord's charge goes off at a teleporter; its driver's work.
    @spell("spell_wrath_detonate_teleporter") @spellIds(38_920)
    struct DetonateTeleporter
    {
        private static immutable uint[3] teleporters = [22_348, 22_350, 22_351]; // west, central, east

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 2)
                return;
            spell.consume();
            foreach (entry; teleporters)
                if (e.target.entry == entry)
                    if (const player = playerBehind(spell, e.caster))
                        spell.killCredit(player, entry);
        }
    }

    /// Badlands Reagent Run II: the guardian's power drawn off, the empty vessel is a full one.
    @spell("spell_wrath_thaumaturgy_channel") @spellIds(9712)
    struct ThaumaturgyChannel
    {
        private enum uint fillsVessel = 21_029;

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            spell.interrupt(e.caster); // (its last tick: the channel is over)
            spell.castSpell(e.caster, fillsVessel, e.caster, triggered: false);
        }
    }

    /// Gordunni Cobalt: what the shovel uncovers, the ore or an old pile of rubbish.
    @spell("spell_wrath_gordunni_trap") @spellIds(19_395)
    struct GordunniTrap
    {
        private enum uint cobaltMound = 144_064, cobaltShimmer = 177_683, junkMound = 177_681, staySeconds = 120;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const at = spell.location(e.target);
            if (spell.random(2) != 0)
                return cast(void) spell.placeTrap(junkMound, at, staySeconds);
            spell.placeTrap(cobaltMound, at, staySeconds);
            spell.placeTrap(cobaltShimmer, at, staySeconds);
        }
    }

    /// Someone of the Scarlet Onslaught whom the Rod of Compulsion makes denounce it, and whose death then counts.
    private struct Denouncer { uint entry, credit, words; }

    private immutable Denouncer[] denouncers = [
        { 27_237, 27_426, 26_597 }, // Commander Jordan
        { 27_235, 27_427, 26_598 }, // Lead Cannoneer Zierhut
        { 27_234, 27_428, 26_596 }, // Blacksmith Goodman
        { 27_236, 27_429, 26_599 }, // Stable Master Mercer
    ];

    @creature("npc_wrath_denouncer")
    struct TheDenouncement
    {
        private enum uint compelled = 48_714;
        private bool denounces;

        void on(ref CreatureContext me, const ref Reset e) { end(me); }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == compelled)
                denounces = true;
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            const player = e.killer.isPlayer ? e.killer : me.ownerOf(e.killer);
            if (!denounces || !player.isPlayer)
                return;
            denounces = false;
            foreach (ref row; denouncers)
                if (row.entry == me.self.entry)
                {
                    me.sayText(row.words);
                    me.groupKillCredit(player, row.credit);
                }
        }

        private void end(ref CreatureContext me)
        {
            denounces = false;
            me.removeAura(me.self, compelled);
        }
    }

    /// Distortions in Time: the Chieftain's Totem closes the rift it stands by in five seconds.
    @creature("npc_wrath_chieftains_totem")
    struct ChieftainsTotem
    {
        private enum uint rift = 30_446, closeRift = 56_763, despawnRift = 61_665, credit = 30_444;
        private enum float reach = 20;

        enum Step : ubyte { channel, closed }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.channel, 1.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            const tear = me.creatureNearby(rift, reach);
            if (!tear)
                return;
            if (step == Step.channel)
            {
                me.castSpell(closeRift, tear);
                steps.after(Step.closed, 5.seconds);
                return;
            }
            me.castSpell(despawnRift, tear, triggered: true);
            me.despawn(tear);
            if (const owner = me.ownerOf(me.self))
                me.killCredit(owner, credit);
            me.despawn(1000);
        }
    }

    /// The Hunter and the Prince: Illidan, as Arthas met him before the Frozen Throne; the player is Arthas.
    @creature("npc_wrath_illidan_at_icecrown") @keepsDatabaseAi
    struct IllidanAtIcecrown
    {
        private enum uint prince = 32_326, credit = 32_797, prepareToDie = 32_912;
        private enum uint playerFaction = 1; // FactionTemplate.dbc: the humans'
        private enum float sight = 100;

        enum Step : ubyte { speaks, attacks }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            steps.after(Step.speaks, 6.seconds);
            steps.after(Step.attacks, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.speaks)
                return cast(void) me.sayText(prepareToDie);
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            const foe = me.creatureNearby(prince, sight);
            if (!foe)
                return;
            me.setFactionOf(foe, playerFaction); // (his own is everyone's friend)
            me.attack(foe);
            me.addThreat(foe, 1);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            const arthas = me.creatureNearby(prince, sight);
            const rider = me.passengerIn(arthas, 0);
            const player = rider.isPlayer ? rider : me.ownerOf(arthas);
            if (player.isPlayer)
                me.killCredit(player, credit);
        }
    }

    /// What is brought home: the shredder to its camp (Shredder Repair), the horse to Salanar (Grand
    /// Theft Palomino). The rider gets off, and it goes.
    @spell("spell_wrath_mount_delivered") @spellIds(48_610, 52_264)
    struct MountDelivered
    {
        private enum uint stolenHorse = 52_263, goneMs = 500;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0 || !e.caster.isCreature)
                return;
            spell.consume();
            if (const rider = playerBehind(spell, e.caster))
                spell.removeAura(rider, stolenHorse);
            spell.despawn(e.caster, goneMs);
        }
    }

    /// Vision Guide: in flight the player is the guide, a spirit of fire.
    @spell("spell_wrath_vision_guide") @spellIds(36_587)
    struct VisionGuide
    {
        private enum uint asGuide = 36_573;

        void on(ref SpellContext spell, const ref AuraApplied e) { spell.castSpell(e.target, asGuide, e.target); }
    }

    /// Spells that take an aura off whom they reach: their amount is the aura's.
    @spell("spell_wrath_cancels_amount") @spellIds(45_604, 55_693, 56_923, 60_654)
    struct CancelsAmount
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            const who = e.target ? e.target : e.caster;
            if (e.effect != 0 || e.value <= 0)
                return;
            spell.consume();
            spell.removeAura(who, e.value);
        }
    }

    /// Relic of the Earthen Ring: the four old totems become one.
    @spell("spell_wrath_totem_of_the_earthen_ring") @spellIds(66_744)
    struct TotemOfTheEarthenRing
    {
        private enum uint combines = 66_747;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.castSpell(e.target, combines, e.target, triggered: false);
        }
    }

    /// The crystals between the Violet Stand and Dalaran: the one below.
    @spell("spell_wrath_teleport_crystal") @spellIds(54_620)
    struct TeleportCrystal
    {
        private enum uint toDalaran = 53_360;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.castSpell(e.target, toDalaran, e.target);
        }
    }
}
