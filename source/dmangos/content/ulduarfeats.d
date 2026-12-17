/// Ulduar's achievements: what their conditions ask, the credit spells, and the clocks their scripts start.
module dmangos.content.ulduarfeats;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.bitop : popcnt;
    import dmangos.content.raidfeats;
    import dmangos.content.ulduar : flameLeviathan, leviathanState;
    import dmangos.content.ulduaralgalon : algalonState;
    import dmangos.content.ulduarassembly : Assembly;
    import dmangos.content.ulduarauriaya : auriayaState;
    import dmangos.content.ulduardeconstructor : xtState;
    import dmangos.content.ulduardescent : InnerSanctum;
    import dmangos.content.ulduarfreya : elders, freyaState;
    import dmangos.content.ulduarhodir : hodirState;
    import dmangos.content.ulduarignis : ignisState;
    import dmangos.content.ulduarkeepers : KeeperWings;
    import dmangos.content.ulduarkologarn : kologarnState;
    import dmangos.content.ulduarmimiron : mimironState;
    import dmangos.content.ulduarrazorscale : razorscaleState;
    import dmangos.content.ulduarthorim : thorimState;
    import dmangos.content.ulduarvezax : vezaxState;
    import dmangos.content.ulduaryogg : yoggState;

    /// What spoils an achievement, or earns it.
    package(dmangos.content) enum UlduarFeat : ubyte
    {
        shutdown, repairedVehicle, flewAgain, twoShattered, repairedXT, gravityDeath, frozenRaider, helperDied, chilled,
        lightningStruck, attuned, mineHit, rocketHit, bombBotHit, crashHit, sentryDied, defenderDied, insane,
        // These are told of, not kept.
        constructShattered, boombotBurst, siffed, blackHoleClosed,
    }

    /// `from` (who the signal is from) was hit by what its death is to be laid to: a Gravity Bomb, Razorscale's
    /// breath, Mimiron's Rocket Strike.
    package(dmangos.content) enum Tag struckBy = tag!"ulduar.struck_by";
    package(dmangos.content) enum Blamed : ubyte { none, gravityBomb, flameBreath, rocketStrike }

    /// The fourteen fights, in the order of the place.
    private enum Fight : ubyte
    {
        leviathan, ignis, razorscale, xt, assembly, kologarn, auriaya, hodir, thorim, freya, mimiron, vezax, yogg, algalon
    }

    private immutable Tag[Fight.max + 1] fightStates = [leviathanState, ignisState, razorscaleState, xtState, Tag.init,
        kologarnState, auriayaState, hodirState, thorimState, freyaState, mimironState, vezaxState, yoggState,
        algalonState];

    /// The criteria of Champion and Conqueror of Ulduar, and "He Feeds On Your Tears": nobody died to the boss in the
    /// lockout. Ten and twenty-five players.
    private immutable uint[2][Fight.max + 1] deathless = [[10_042, 10_352], [10_342, 10_355], [10_340, 10_353],
        [10_341, 10_354], [10_598, 10_599], [10_348, 10_357], [10_351, 10_363], [10_439, 10_719], [10_403, 10_404],
        [10_582, 10_583], [10_347, 10_361], [10_349, 10_362], [10_350, 10_364], [10_568, 10_570]];

    private enum uint hodirTimer = 20_905, yoggTimer = 21_001, ignisTimer = 20_951, xtTimer = 21_027;
    private enum uint disarmTimer = 21_687, lumberTimer = 21_686, conservatoryTimer = 21_597, blackHoleTimer = 21_697;
    private enum uint siffedCredit = 64_980, lumberCredit = 65_296, deforestationCredit = 65_015;
    private enum uint scrapbotCredit = 65_037, assaultBotCredit = 65_040, defenderCredit = 65_387;
    private enum uint blackHoleCredit = 65_312, supermassiveFail = 65_311;
    private enum uint sentry = 34_014, feralDefender = 34_035, scrapbot = 33_343, assaultBot = 34_057;
    private enum uint steelforgedDefender = 33_236, runeGuardian = 33_388, leftArm = 32_933, rightArm = 32_934;
    private enum uint[3] elementals = [33_202, 32_919, 32_916];
    private enum uint toastyFire = 62_821, starlight = 62_807;
    private enum uint[2] stormPower = [63_711, 65_134];

    package struct UlduarFeats
    {
        private ushort felled;       // the fights someone died in, this lockout
        private bool triedLeviathan; // the raid has lost to it
        private bool conservatoryBegun;
        @transient private FeatMarks marks;
        @transient private ushort fighting;
        @transient private EntityRef struck;
        @transient private Blamed blamed;
        @transient private ubyte flights;
        @transient private long struckAt, shatteredAt, burstAt, firstArm;
        @transient private bool breathKilled;
        @transient private long[2][3] elementalDeaths; // the last two of each kind

        /// A fight begins, is lost or won: `state` as its boss told the copy.
        void signaled(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == featMark)
                return marked(copy, cast(UlduarFeat) e.value);
            if (e.id == struckBy)
            {
                struck = e.from;
                struckAt = copy.unixTime;
                blamed = cast(Blamed) e.value;
                return;
            }
            foreach (i, state; fightStates)
                if (state != Tag.init && e.id == state)
                    return fight(copy, cast(Fight) i, cast(EncounterState) e.value);
        }

        void assemblyFights(ref InstanceContext copy, bool under)
        {
            fight(copy, Fight.assembly, under ? EncounterState.inProgress : EncounterState.notStarted);
        }

        private void fight(ref InstanceContext copy, Fight which, EncounterState state)
        {
            const bit = cast(ushort)(1u << which);
            const was = (fighting & bit) != 0;
            if ((state == EncounterState.inProgress) == was)
                return;
            fighting ^= bit;
            if (!was)
                return pulled(copy, which);
            if (which == Fight.leviathan && state == EncounterState.notStarted && !triedLeviathan)
            {
                triedLeviathan = true;
                copy.checkpoint();
            }
        }

        private void pulled(ref InstanceContext copy, Fight which)
        {
            with (UlduarFeat)
                switch (which)
                {
                case Fight.leviathan: marks.clear(shutdown, repairedVehicle); break;
                case Fight.ignis:
                    marks.clear(twoShattered);
                    shatteredAt = 0;
                    copy.startTimedAchievements(ignisTimer);
                    break;
                case Fight.razorscale: flights = 0; break;
                case Fight.xt:
                    marks.clear(repairedXT, gravityDeath);
                    copy.startTimedAchievements(xtTimer);
                    break;
                case Fight.auriaya: marks.clear(sentryDied, defenderDied); break;
                case Fight.hodir:
                    marks.clear(frozenRaider, helperDied, chilled);
                    copy.startTimedAchievements(hodirTimer);
                    break;
                case Fight.thorim: marks.clear(lightningStruck); break;
                case Fight.freya: marks.clear(attuned); break;
                case Fight.mimiron: marks.clear(mineHit, rocketHit, bombBotHit); break;
                case Fight.vezax: marks.clear(crashHit); break;
                case Fight.yogg:
                    marks.clear(insane);
                    copy.startTimedAchievements(yoggTimer);
                    break;
                case Fight.algalon: copy.creditSpell(supermassiveFail); break; // (holes closed before do not count)
                default: break;
                }
        }

        private void marked(ref InstanceContext copy, UlduarFeat feat)
        {
            const now = copy.unixTime;
            switch (feat)
            {
            case UlduarFeat.constructShattered: // "after shattering 2 Iron Constructs within 5 seconds"
                if (shatteredAt && now - shatteredAt <= 5)
                    marks.mark(UlduarFeat.twoShattered);
                shatteredAt = now;
                break;
            case UlduarFeat.flewAgain:
                if (flights < ubyte.max)
                    ++flights;
                break;
            case UlduarFeat.boombotBurst: burstAt = now; break;
            case UlduarFeat.siffed: copy.creditSpell(siffedCredit); break;
            case UlduarFeat.blackHoleClosed:
                copy.startTimedAchievements(blackHoleTimer);
                copy.creditSpell(blackHoleCredit);
                break;
            default: marks.mark(feat); break;
            }
        }

        void playerDied(ref InstanceContext copy, EntityRef player)
        {
            if (player == struck && blamed == Blamed.gravityBomb && copy.unixTime - struckAt <= 1)
                marks.mark(UlduarFeat.gravityDeath);
            if ((felled | fighting) == felled)
                return;
            felled |= fighting;
            copy.checkpoint();
        }

        void creatureDied(ref InstanceContext copy, const ref CreatureDied e, ubyte eldersDead)
        {
            const now = copy.unixTime;
            const byStruck = e.creature == struck && now - struckAt <= 1 ? blamed : Blamed.none;
            switch (e.creature.entry)
            {
            case flameLeviathan: fighting &= ~(1 << Fight.leviathan); break;
            case runeGuardian: breathKilled = byStruck == Blamed.flameBreath; break;
            case scrapbot: // "with an XE-321 Boombot": its blast takes those around it
                if (now - burstAt <= 1)
                    copy.creditSpell(scrapbotCredit, e.creature);
                break;
            case assaultBot:
                if (byStruck == Blamed.rocketStrike)
                    copy.creditSpell(assaultBotCredit, e.creature);
                break;
            case steelforgedDefender: copy.creditSpell(defenderCredit, e.creature); break;
            case leftArm, rightArm: armDied(copy, now); break;
            case sentry: marks.mark(UlduarFeat.sentryDied); break;
            case feralDefender: marks.mark(UlduarFeat.defenderDied); break;
            case elders[0], elders[1], elders[2]:
                if (popcnt(eldersDead) == 1)
                    copy.startTimedAchievements(lumberTimer);
                else if (eldersDead == 7)
                    copy.creditSpell(lumberCredit);
                break;
            case elementals[0], elementals[1], elementals[2]: elementalDied(copy, e.creature.entry, now); break;
            // What grows in the Conservatory of Life; the first of them slain starts Con-speed-atory's clock.
            case 33_354, 33_355, 33_430, 33_431, 33_525, 33_526, 33_527, 33_528:
                if (conservatoryBegun)
                    break;
                conservatoryBegun = true;
                copy.startTimedAchievements(conservatoryTimer);
                copy.checkpoint();
                break;
            default: break;
            }
        }

        /// Both of Kologarn's arms gone within twelve seconds: as many for himself.
        private void armDied(ref InstanceContext copy, long now)
        {
            if (firstArm && now - firstArm <= 12)
            {
                copy.startTimedAchievements(disarmTimer);
                firstArm = 0;
            }
            else
                firstArm = now;
        }

        /// "2 Ancient Water Spirits, 2 Storm Lashers, and 2 Snaplashers within 10 seconds".
        private void elementalDied(ref InstanceContext copy, uint entry, long now)
        {
            import std.algorithm.searching : all;

            foreach (i, kind; elementals)
                if (kind == entry)
                    elementalDeaths[i] = [elementalDeaths[i][1], now];
            if (!elementalDeaths[].all!(pair => pair[0] && now - pair[0] <= 10))
                return;
            elementalDeaths = typeof(elementalDeaths).init;
            copy.creditSpell(deforestationCredit);
        }

        /// Whether criterion `e.id`'s condition holds; what only this struct knows, and nothing for another's.
        void judge(ref InstanceContext copy, const ref InstanceCondition e)
        {
            foreach (i, pair; deathless)
                if (e.id == pair[0] || e.id == pair[1])
                    return copy.answer(!(felled & (1u << i)));
            with (UlduarFeat)
                switch (e.id)
                {
                case 10_044, 10_045: copy.answer(!triedLeviathan && !marks.marked(repairedVehicle)); break;
                case 10_046, 10_049: copy.answer(rides(copy, e.player, 33_062)); break;
                case 10_047, 10_050: copy.answer(rides(copy, e.player, 33_060, 33_067)); break;
                case 10_048, 10_051: copy.answer(rides(copy, e.player, 33_109, 33_167)); break;
                case 10_054, 10_055: copy.answer(!marks.marked(shutdown)); break;
                case 10_062, 10_063: copy.answer(flights <= 1); break;
                case 10_066, 10_067: copy.answer(breathKilled); break;
                case 10_068, 10_069: copy.answer(marks.marked(twoShattered)); break;
                case 10_074, 10_075: copy.answer(!marks.marked(repairedXT)); break;
                case 10_077, 10_079: copy.answer(!marks.marked(gravityDeath)); break;
                case 10_259, 10_261: copy.answer(!marks.marked(frozenRaider)); break;
                case 10_258, 10_260: copy.answer(!marks.marked(helperDied)); break;
                case 10_247, 10_248: copy.answer(!marks.marked(chilled)); break;
                case 10_223, 10_240, 10_241, 10_229, 10_238, 10_239: copy.answer(buffed(copy, e.player)); break;
                case 10_305, 10_309: copy.answer(!marks.marked(lightningStruck)); break;
                case 10_287, 10_288, 10_311, 10_312: copy.answer(1); break; // (the two who guard Thorim's hall)
                case 10_445, 10_758: copy.answer(marks.marked(attuned)); break;
                case 10_543, 10_546: copy.answer(!marks.marked(mineHit)); break;
                case 10_544, 10_547: copy.answer(!marks.marked(rocketHit)); break;
                case 10_545, 10_548: copy.answer(!marks.marked(bombBotHit)); break;
                case 10_173, 10_306: copy.answer(!marks.marked(crashHit)); break;
                case 10_400, 10_184: copy.answer(!marks.marked(sentryDied)); break;
                case 10_399, 10_243: copy.answer(marks.marked(defenderDied)); break;
                case 10_185, 10_296: copy.answer(!marks.marked(insane)); break;
                default: break;
                }
        }

        private static bool rides(ref InstanceContext copy, EntityRef player, uint[] vehicles...)
        {
            import std.algorithm.searching : canFind;

            return vehicles.canFind(copy.vehicleOf(player).entry);
        }

        private static bool buffed(ref InstanceContext copy, EntityRef player)
        {
            return copy.hasAura(player, toastyFire) && copy.hasAura(player, starlight)
                && (copy.hasAura(player, stormPower[0]) || copy.hasAura(player, stormPower[1]));
        }
    }

    /// The conditions answered from what the copy keeps of its wings anyway: the towers, the council's last, the
    /// keepers' hard modes, the keepers at Yogg-Saron's side and the vision he shows.
    package bool judgeWings(ref InstanceContext copy, uint criterion, ubyte towers, const ref Assembly assembly,
        const ref KeeperWings keepers, const ref InnerSanctum inner)
    {
        const helping = inner.keepersHelping, eldersAlive = popcnt(keepers.reward[2]), up = popcnt(towers);
        switch (criterion)
        {
        case 10_056, 10_061: copy.answer(up >= 1); return true;
        case 10_057, 10_059: copy.answer(up >= 2); return true;
        case 10_058, 10_060: copy.answer(up >= 3); return true;
        case 10_218, 10_219: copy.answer(up == 4); return true;
        case 10_082, 10_085: copy.answer(assembly.lastStanding == 1); return true;
        case 10_083, 10_086: copy.answer(assembly.lastStanding == 2); return true;
        case 10_084, 10_087: copy.answer(assembly.lastStanding == 0); return true;
        case 10_452, 10_458: copy.answer(keepers.reward[0] != 0); return true;
        case 10_440, 10_457: copy.answer(keepers.reward[1] != 0); return true;
        case 10_447, 10_459: copy.answer(eldersAlive >= 1); return true;
        case 10_448, 10_460: copy.answer(eldersAlive >= 2); return true;
        case 10_449, 10_461: copy.answer(eldersAlive == 3); return true;
        case 10_450, 10_463: copy.answer(keepers.reward[3] != 0); return true;
        case 10_410, 10_414: copy.answer(helping <= 3); return true;
        case 10_388, 10_415: copy.answer(helping <= 2); return true;
        case 10_409, 10_416: copy.answer(helping <= 1); return true;
        case 10_412, 10_417, 10_279: copy.answer(helping == 0); return true;
        // The rooms of `visionPortal`: King Llane's, the Dragon Soul's chamber, Icecrown's.
        case 10_324, 10_321: copy.answer(inner.visionShown == 0); return true;
        case 10_325, 10_322: copy.answer(inner.visionShown == 1); return true;
        case 10_326, 10_323: copy.answer(inner.visionShown == 2); return true;
        default: return false;
        }
    }

    /// Who a blow hits, for the achievements that count it.
    @spell("spell_ulduar_feat_hits") @spellIds(63_025, 64_233, 62_466, 63_009, 63_041, 63_801, 62_659, 63_317, 64_021)
    struct FeatHits
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            UlduarFeat feat;
            switch (s.spellId)
            {
            case 63_025, 64_233: blame(s, e.target, Blamed.gravityBomb); return;
            case 63_317, 64_021: blame(s, e.target, Blamed.flameBreath); return;
            case 63_041:
                if (e.target.entry == assaultBot)
                    return blame(s, e.target, Blamed.rocketStrike);
                feat = UlduarFeat.rocketHit;
                break;
            case 62_466: feat = UlduarFeat.lightningStruck; break;
            case 63_009: feat = UlduarFeat.mineHit; break;
            case 63_801: feat = UlduarFeat.bombBotHit; break;
            case 62_659: feat = UlduarFeat.crashHit; break;
            default: return;
            }
            if (e.target.isPlayer)
                s.signalDungeon(e.caster, featMark, feat);
        }

        private static void blame(ref SpellContext s, EntityRef target, Blamed what)
        {
            s.signalDungeon(target, struckBy, what);
        }
    }

    /// Auto-repair mends a vehicle (Unbroken), and nobody goes mad unseen (Drive Me Crazy).
    @spell("spell_ulduar_feat_marks") @spellIds(62_705, 63_120)
    struct FeatEffects
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (s.spellId == 62_705 && e.target.isCreature)
                s.signalDungeon(e.target, featMark, UlduarFeat.repairedVehicle);
        }

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (s.spellId == 63_120 && e.target.isPlayer)
                s.signalDungeon(e.target, featMark, UlduarFeat.insane);
        }
    }
}
