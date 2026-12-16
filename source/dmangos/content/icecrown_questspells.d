/// Icecrown's quests: the cannons, the abominations, the banners, the jumpbots' battle standards, the Prodigal Leader's
/// gift, the drums and the chum, the freed crusaders, and the Eye of the Lich King.
module dmangos.content.icecrown_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_questcasts : playerBehind;

    /// The argent cannons: the shot (the effect's amount) flies where it is aimed; the plain one powers up the core.
    @spell("spell_wrath_argent_cannon") @spellIds(argentCannon, 57_412)
    struct ArgentCannon
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint powersUpTheCore = 57_608;

            if (e.effect != 0 || !e.aimed || e.value <= 0)
                return;
            spell.consume();
            spell.castAt(e.caster, e.value, e.aim);
            if (spell.spellId == argentCannon)
                spell.castSpell(e.caster, powersUpTheCore, e.caster);
        }
    }

    private enum uint argentCannon = 57_385;

    /// That's Abominable!: the abomination plays dead as it bursts, and is gone when it would rise.
    @spell("spell_wrath_abomination_feigns_death") @spellIds(52_593)
    struct AbominationFeignsDeath
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.effect == 0 && e.target.isCreature)
                spell.despawn(e.target);
        }
    }

    /// ditto: the Scourge around it bursts too, a second later, to the credit of whoever holds the abomination.
    @spell("spell_wrath_scourge_bursts") @spellIds(59_579)
    struct ScourgeBursts
    {
        private struct Kind { uint entry, credit; }
        private static immutable Kind[3] kinds = [
            { 31_142, 59_590 }, // Icy Ghoul
            { 31_147, 60_041 }, // Vicious Geist
            { 31_205, 60_039 }, // Risen Alliance Soldier
        ];
        private static immutable uint[6] gore = [52_565, 52_520, 52_578, 52_578, 52_580, 52_516];

        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            foreach (ref kind; kinds) // (now: the abomination's master is gone with it a second later)
                if (kind.entry == e.target.entry)
                    spell.castSpell(e.target, kind.credit, e.caster);
            foreach (piece; gore)
                spell.castSpell(e.target, piece, e.target);
        }

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            enum uint burst = 59_580;

            spell.castSpell(e.target, burst, e.target);
        }
    }

    /// Leave Our Mark: the Ebon Blade's banner in a dead vrykul.
    @spell("spell_wrath_ebon_blade_banner") @spellIds(23_301)
    struct EbonBladeBanner
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint markCredit = 30_220;

            if (e.effect != 1 || !e.caster.isPlayer)
                return;
            spell.consume();
            spell.killCredit(e.caster, markCredit);
        }
    }

    /// King of the Mountain: the jumpbot plants its side's battle standard atop Ymirheim.
    @spell("spell_wrath_plant_battle_standard") @spellIds(4338, hordeStandard)
    struct PlantBattleStandard
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint mountainCredit = 31_766, allianceFlies = 4339, hordeFlies = 59_642;

            if (!e.target)
                return;
            spell.consume();
            const horde = spell.spellId == hordeStandard;
            if (const driver = playerBehind(spell, e.caster))
                spell.killCredit(driver, mountainCredit);
            spell.removeAura(e.target, horde ? allianceFlies : hordeFlies);
            spell.castSpell(e.target, horde ? hordeFlies : allianceFlies, e.target);
        }
    }

    private enum uint hordeStandard = 59_643;

    /// Army of the Damned: the Prodigal Leader raises a ghoul of each dead footman in reach.
    @spell("spell_wrath_gift_of_the_lich_king") @spellIds(58_916)
    struct GiftOfTheLichKing
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint raiseGhoul = 58_915, footsoldierCredit = 58_987;

            if (!e.target.isCreature || spell.usedBy(e.target, raiseGhoul))
                return;
            spell.consume();
            spell.markUsed(e.target, raiseGhoul);
            spell.castSpell(e.caster, raiseGhoul, e.target);
            if (const player = playerBehind(spell, e.caster))
                spell.castSpell(e.caster, footsoldierCredit, player);
            spell.despawn(e.target, 500);
        }
    }

    /// ditto: he eats them again.
    @spell("spell_wrath_consume_minions") @spellIds(58_917)
    struct ConsumeMinions
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint consumeOne = 58_919;

            if (!e.target)
                return;
            spell.consume();
            spell.castSpell(e.caster, consumeOne, e.target);
        }
    }

    /// The drum at a mysterious snow mound brings up a deep jormungar, or the Stormforged.
    @spell("spell_wrath_pound_drum") @spellIds(66_512)
    struct PoundDrum
    {
        void on(ref SpellContext spell, const ref SpellCast e)
        {
            enum uint deepJormungar = 66_510, moleMachine = 66_492;

            spell.castSpell(e.caster, spell.random(2) ? deepJormungar : moleMachine, e.caster);
        }
    }

    /// The chum spread in the Sea Reaver's Run, and what it brings.
    @spell("spell_wrath_chum_the_water") @spellIds(66_741)
    struct ChumTheWater
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            static immutable uint[4] comers = [66_737, 66_738, 66_739, 66_740]; // Kvaldir, mako, thresher, blue shark

            spell.consume();
            spell.castSpell(e.caster, comers[spell.random(comers.length)], e.caster);
        }
    }

    private enum Tag crusaderFreed = tag!"icecrown.crusader_freed", eyeOpened = tag!"icecrown.eye_opened";

    /// Scourge Tactics: cut out of the webs, a crusader blesses who freed him.
    @spell("spell_wrath_summon_freed_crusader") @spellIds(56_515)
    struct SummonFreedCrusader
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint freedCrusader = 30_274, staysMs = 60_000;

            if (!e.target.isPlayer)
                return;
            spell.consume();
            if (const freed = spell.summon(freedCrusader, spell.location(e.caster), staysMs))
            {
                spell.killCredit(e.target, freedCrusader);
                spell.signal(freed, crusaderFreed, cast(int) e.target.guid);
            }
        }
    }

    @creature("npc_wrath_freed_crusader")
    struct FreedCrusader
    {
        private enum uint blessing = 56_525, holyLight = 56_539, thankYou = 30_980;
        private static immutable uint[3] praises = [30_976, 30_977, 30_978];

        enum Step : ubyte { thank }
        Schedule!Step schedule;
        private EntityRef rescuer;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != crusaderFreed)
                return;
            rescuer = EntityRef(cast(uint) e.value); // (a player's guid is its number)
            me.face(rescuer);
            me.sayText(praises[me.random(praises.length)], rescuer);
            me.castSpell(blessing, rescuer, triggered: true);
            schedule.after(Step.thank, 4.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.sayText(thankYou, rescuer);
            me.castSpell(holyLight, rescuer);
            me.despawn(7000);
        }
    }

    private enum uint vardmadra = 30_836, cultist = 30_835;

    /// Through the Eye: what the Eye shows is of no interest, and then Vardmadra and her cultist.
    @spell("spell_wrath_eye_of_the_lich_king") @spellIds(25_732)
    struct EyeOfTheLichKing
    {
        private enum uint insignificant = 31_493, staysMs = 120_000;
        private static immutable Location vardmadraAt = Location(6816.33, 3801.11, 621.153, 0.802851);
        private static immutable Location cultistAt = Location(6831.23, 3817.08, 621.153, 4.18879);

        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            if (e.effect == 0)
                spell.whisper(e.target, insignificant, e.target);
        }

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.effect != 0)
                return;
            spell.summon(vardmadra, vardmadraAt, staysMs);
            if (const image = spell.summon(cultist, cultistAt, staysMs))
                spell.signal(image, eyeOpened, cast(int) e.target.guid);
        }
    }

    /// ditto: the cultist's report.
    @creature("npc_wrath_image_of_shadow_cultist")
    struct ImageOfShadowCultist
    {
        private static immutable Location before = Location(6829.18, 3814.89, 621.07, 0);
        private static immutable Location away = Location(6817.69, 3802.57, 621.07, 0);
        private static immutable Beat[12] report = [
            { 2000, text: 31_446 }, { 3500, text: 31_481, by: vardmadra }, { 5000, text: 31_476 },
            { 11_500, text: 31_482, by: vardmadra }, { 12_000, text: 31_477 }, { 15_500, text: 31_478 },
            { 21_500, text: 31_483, by: vardmadra }, { 25_500, text: 31_479 }, { 29_500, text: 31_484, by: vardmadra },
            { 37_500, text: 31_485, by: vardmadra }, { 43_500, text: 31_480 }, { 45_500, call: "leave" }];

        private enum uint arrived = 1, gone = 2, throughTheEyeCredit = 30_750, eyeSeen = 57_889;

        Sequence!report talk;
        private EntityRef watcher;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != eyeOpened)
                return;
            watcher = EntityRef(cast(uint) e.value); // (a player's guid is its number)
            me.moveTo(before, arrived);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            const lady = me.creatureNearby(vardmadra, 40);
            if (e.point == arrived)
            {
                if (lady)
                    me.face(lady);
                me.standState(StandState.kneel);
                talk.start();
            }
            else if (e.point == gone)
            {
                me.killCredit(watcher, throughTheEyeCredit);
                me.removeAura(watcher, eyeSeen);
                if (lady)
                    me.despawn(lady, 1000);
                me.despawn();
            }
        }

        void leave(ref CreatureContext me)
        {
            me.standState(StandState.stand);
            me.moveTo(away, gone);
        }
    }

    /// The Boon of A'dal: Crusader Bridenbrad's ascension, shown to whoever brought it.
    @spell("spell_wrath_bridenbrad_ascension") @spellIds(57_787)
    struct BridenbradAscension
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint seeHim = 57_745;
            static immutable uint[5] summons = [57_747, 57_746, 57_782, 57_786, 57_773]; // spirit, A'dal, naaru, light

            const who = e.target ? e.target : e.caster;
            if (!who.isPlayer)
                return;
            spell.consume();
            spell.removeAura(who, seeHim);
            foreach (summon; summons)
                spell.castSpell(who, summon, who);
        }
    }
}
