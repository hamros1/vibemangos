/// The Coliseum's opposing factions and their class tactics.
module dmangos.content.trialchampions;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.trialofcrusader : championFell, championKilled, championWon, trialMode, trialState, trialTeam;

    private enum uint controllerEntry = 34_781;
    private enum uint felhunter = 35_465, cat = 35_610;
    private enum uint bloodlust = 65_980, heroism = 65_983;
    private enum uint[4] lifebloom = [66_093, 67_957, 67_958, 67_959];
    private enum Tag rosterDeath = tag!"trial.champion_fallen", enlist = tag!"trial.champion_enlist";
    private enum Tag dismiss = tag!"trial.champion_dismiss";
    private immutable Location arena = Location(563.67f, 139.57f, 393.84f, 4.71f);

    private enum Class : ubyte
    {
        restorationDruid, restorationShaman, holyPaladin, disciplinePriest,
        shadowPriest, warlock, mage, hunter, balanceDruid,
        warrior, deathKnight, rogue, enhancementShaman, retributionPaladin,
    }

    private struct ChampionClass
    {
        uint horde, alliance;
        uint attack, alternate, control, aid, emergency;
    }

    // Healers choose a wounded teammate, ranged fighters stay behind them, and melee fighters chase their priority.
    private immutable ChampionClass[] roles = [
        ChampionClass(34_459, 34_469, 65_862, 66_066, 66_071, 66_065, 65_860),
        ChampionClass(34_444, 34_470, 65_973, 66_055, 66_054, 66_053, 66_063),
        ChampionClass(34_445, 34_465, 66_005, 66_112, 66_613, 66_113, 66_010),
        ChampionClass(34_447, 34_466, 66_100, 66_104, 65_543, 66_177, 66_099),
        ChampionClass(34_441, 34_473, 65_492, 65_490, 65_542, 65_541, 65_544),
        ChampionClass(34_450, 34_474, 65_821, 65_812, 65_809, 65_810, 65_816),
        ChampionClass(34_449, 34_468, 65_807, 65_791, 65_801, 65_790, 65_802),
        ChampionClass(34_448, 34_467, 65_867, 65_883, 65_877, 65_866, 65_871),
        ChampionClass(34_451, 34_460, 65_862, 65_854, 65_859, 65_857, 65_860),
        ChampionClass(34_453, 34_475, 65_926, 65_924, 65_935, 65_947, 65_932),
        ChampionClass(34_458, 34_461, 66_047, 66_021, 66_018, 66_017, 66_023),
        ChampionClass(34_454, 34_472, 65_954, 65_957, 65_960, 65_962, 65_961),
        ChampionClass(34_455, 34_463, 65_970, 65_974, 66_054, 65_973, 66_063),
        ChampionClass(34_456, 34_471, 66_003, 66_005, 66_008, 66_006, 66_011),
    ];

    /// Whom a champion's further spell is for.
    private enum Aim : ubyte { self, victim, raider, hurtAlly, /** himself, with an enemy at his side */ crowded }

    private struct Extra
    {
        Class role;
        uint spell;
        Aim aim;
        ubyte least, most; /// seconds between two
    }

    /// The rest of each class's spells, each in its own time.
    private immutable Extra[] extras = [
        Extra(Class.restorationDruid, 66_067, Aim.hurtAlly, 8, 15),  // Regrowth
        Extra(Class.restorationDruid, 66_086, Aim.self, 60, 120),    // Tranquility
        Extra(Class.restorationDruid, 66_068, Aim.hurtAlly, 25, 35), // Thorns
        Extra(Class.restorationShaman, 66_056, Aim.hurtAlly, 15, 35), // Cleanse Spirit
        Extra(Class.holyPaladin, 66_115, Aim.hurtAlly, 15, 35),      // Hand of Freedom
        Extra(Class.holyPaladin, 66_116, Aim.hurtAlly, 10, 30),      // Cleanse
        Extra(Class.holyPaladin, 66_114, Aim.hurtAlly, 10, 15),      // Holy Shock
        Extra(Class.disciplinePriest, 65_546, Aim.raider, 10, 20),   // Dispel Magic
        Extra(Class.disciplinePriest, 66_097, Aim.hurtAlly, 10, 20), // Penance
        Extra(Class.shadowPriest, 65_488, Aim.victim, 8, 14),        // Mind Flay
        Extra(Class.shadowPriest, 65_545, Aim.victim, 120, 130),     // Psychic Horror
        Extra(Class.shadowPriest, 65_543, Aim.crowded, 30, 40),      // Psychic Scream
        Extra(Class.shadowPriest, 65_546, Aim.raider, 10, 20),       // Dispel Magic
        Extra(Class.warlock, 65_814, Aim.raider, 20, 35),            // Curse of Agony
        Extra(Class.warlock, 65_815, Aim.raider, 20, 35),            // Curse of Exhaustion
        Extra(Class.warlock, 65_819, Aim.victim, 10, 25),            // Searing Pain
        Extra(Class.mage, 65_799, Aim.victim, 5, 7),                 // Arcane Barrage
        Extra(Class.mage, 65_800, Aim.crowded, 10, 30),              // Arcane Explosion
        Extra(Class.mage, 65_792, Aim.crowded, 25, 30),              // Frost Nova
        Extra(Class.mage, 65_793, Aim.crowded, 15, 30),              // Blink
        Extra(Class.hunter, 65_869, Aim.crowded, 30, 35),            // Disengage
        Extra(Class.hunter, 65_880, Aim.crowded, 30, 35),            // Frost Trap
        Extra(Class.balanceDruid, 65_856, Aim.victim, 15, 30),       // Moonfire
        Extra(Class.balanceDruid, 65_855, Aim.victim, 15, 25),       // Insect Swarm
        Extra(Class.balanceDruid, 65_863, Aim.victim, 30, 40),       // Faerie Fire
        Extra(Class.balanceDruid, 65_861, Aim.victim, 180, 190),     // Force of Nature
        Extra(Class.warrior, 65_936, Aim.victim, 5, 8),              // Sunder Armor
        Extra(Class.warrior, 68_764, Aim.victim, 10, 20),            // Charge
        Extra(Class.warrior, 65_930, Aim.victim, 120, 130),          // Intimidating Shout
        Extra(Class.deathKnight, 66_020, Aim.victim, 15, 25),        // Chains of Ice
        Extra(Class.deathKnight, 66_019, Aim.victim, 8, 15),         // Death Coil
        Extra(Class.rogue, 65_955, Aim.crowded, 10, 20),             // Fan of Knives
        Extra(Class.rogue, 66_178, Aim.raider, 30, 40),              // Shadowstep
        Extra(Class.rogue, 65_956, Aim.self, 120, 130),              // Blade Flurry
        Extra(Class.enhancementShaman, 65_976, Aim.victim, 20, 60),  // Windfury
        Extra(Class.retributionPaladin, 66_007, Aim.victim, 40, 50), // Hammer of Justice
    ];

    private immutable(Extra)* extraOf(Class role, size_t nth)
    {
        foreach (ref one; extras)
            if (one.role == role && nth-- == 0)
                return &one;
        return null;
    }

    unittest
    {
        // The champion's step list has room for four of them.
        foreach (role; 0 .. roles.length)
            assert(extraOf(cast(Class) role, 0) !is null && extraOf(cast(Class) role, 4) is null);
    }

    @creature("npc_wrath_champions_controller")
    struct ChampionController
    {
        enum Step : ubyte { lineup, watch }
        Schedule!Step steps;
        EntityRef[] team;
        ubyte remaining;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            steps.after(Step.lineup, 1.msecs);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != rosterDeath)
                return;
            foreach (ref member; team)
                if (member == e.from)
                {
                    member = EntityRef.init;
                    me.signalDungeon(championFell);
                    if (--remaining == 0)
                    {
                        me.signalDungeon(championWon);
                        me.despawn(1000);
                    }
                    return;
                }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.lineup: assemble(me); break;
            case Step.watch:
                if (me.askDungeon(trialState) != EncounterState.inProgress)
                {
                    clean(me);
                    me.despawn(1);
                }
                break;
            }
        }

        private void assemble(ref CreatureContext me)
        {
            const large = (me.askDungeon(trialMode) & 1) != 0;
            const opposingAlliance = me.askDungeon(trialTeam) != 0;
            choose(me, Class.restorationDruid, Class.shadowPriest, large ? 3 : 2, opposingAlliance, 18);
            choose(me, Class.shadowPriest, Class.warrior, large ? 4 : 2, opposingAlliance, 9);
            choose(me, Class.warrior, cast(Class)roles.length, large ? 3 : 2, opposingAlliance, 1);
            remaining = cast(ubyte)team.length;
            foreach (actor; team)
                me.signal(actor, enlist);
            steps.every(Step.watch, 2.seconds);
        }

        private void choose(ref CreatureContext me, Class first, Class last, size_t count, bool alliance, float back)
        {
            uint[5] candidates;
            size_t choices;
            foreach (role; roles[first .. last])
                candidates[choices++] = alliance ? role.alliance : role.horde;
            foreach (j; 0 .. count)
            {
                const i = me.random(cast(uint)choices);
                Location at = arena;
                at.x += (cast(float)j - cast(float)(count - 1) / 2) * 7;
                at.y += back;
                if (const actor = me.summon(candidates[i], at))
                    team ~= actor;
                candidates[i] = candidates[--choices];
            }
        }

        private void clean(ref CreatureContext me)
        {
            foreach (member; team)
                if (member)
                    me.signal(member, dismiss);
        }
        void on(ref CreatureContext me, const ref Unsummoned e) { clean(me); }
    }

    @creature("boss_wrath_trial_champion_restoration_druid", "boss_wrath_trial_champion_restoration_shaman",
        "boss_wrath_trial_champion_holy_paladin", "boss_wrath_trial_champion_discipline_priest",
        "boss_wrath_trial_champion_shadow_priest", "boss_wrath_trial_champion_warlock",
            "boss_wrath_trial_champion_mage",
        "boss_wrath_trial_champion_hunter", "boss_wrath_trial_champion_balance_druid",
            "boss_wrath_trial_champion_warrior",
        "boss_wrath_trial_champion_death_knight", "boss_wrath_trial_champion_rogue",
        "boss_wrath_trial_champion_enhancement_shaman", "boss_wrath_trial_champion_retribution_paladin")
    struct Champion
    {
        enum Step : ubyte { primary, alternate, control, aid, focus, trinket, frenzy, extra0, extra1, extra2, extra3 }
        Schedule!Step steps;
        Class role;
        EntityRef captain, pet;
        bool usedDefense;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            foreach (i, spells; roles)
                if (spells.horde == me.self.entry || spells.alliance == me.self.entry)
                    role = cast(Class)i;
            me.reactState(Reaction.defensive);
            me.castSelf(68_595, triggered: true);
            me.combatMovement(on: role >= Class.warrior);
            me.melee(on: role >= Class.warrior);
            if (role == Class.shadowPriest)
                me.castSelf(16_592, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.from.entry != controllerEntry)
                return;
            if (e.id == dismiss)
                me.despawn(1);
            else if (e.id == enlist)
            {
                captain = e.from;
                me.zoneCombat();
                focus(me);
            }
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (role == Class.warlock || role == Class.hunter)
                pet = me.summon(role == Class.warlock ? felhunter : cat, me.location, 0, me.victim);
            steps.every(Step.primary, 2.seconds, 3.seconds);
            steps.every(Step.alternate, 4.seconds, 9.seconds);
            steps.every(Step.aid, 6.seconds, 11.seconds);
            steps.every(Step.control, 7.seconds + me.random(8).seconds, 20.seconds);
            steps.every(Step.focus, 6.seconds, 7.seconds);
            if (role == Class.restorationShaman || role == Class.enhancementShaman)
                steps.after(Step.frenzy, 25.seconds + me.random(11).seconds);
            static foreach (nth; 0 .. 4)
                if (const extra = extraOf(role, nth))
                    steps.after(cast(Step)(Step.extra0 + nth), (4 + me.random(extra.least)).seconds);
            if (me.askDungeon(trialMode) & 2)
            {
                me.tauntImmunity(on: true);
                steps.every(Step.trinket, 25.seconds, 120.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            const row = roles[role];
            const healer = role < Class.shadowPriest;
            final switch (step)
            {
            case Step.primary:
                const injured = healer ? injuredAlly(me) : EntityRef.init;
                if (injured)
                    me.castSpell(row.alternate, injured);
                else
                    me.castSpell(row.attack);
                break;
            case Step.alternate:
                if (healer)
                    healAlly(me, role == Class.restorationDruid ? lifebloom[0] : row.aid);
                else
                    me.castSpell(row.alternate);
                break;
            case Step.control:
                if (const raider = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(row.control, raider);
                break;
            case Step.aid:
                if (healer)
                    healAlly(me, row.aid);
                else
                    me.castSpell(row.aid);
                break;
            case Step.focus: focus(me); break;
            case Step.trinket: me.castSelf(65_547, triggered: true); break;
            case Step.frenzy: me.castSelf(row.alliance == me.self.entry ? heroism : bloodlust); break;
            case Step.extra0, Step.extra1, Step.extra2, Step.extra3:
                if (const extra = extraOf(role, step - Step.extra0))
                {
                    const cast_ = castExtra(me, *extra);
                    steps.after(step, cast_ ? (extra.least + me.random(extra.most - extra.least + 1)).seconds
                        : 2.seconds);
                }
                break;
            }
        }

        private bool castExtra(ref CreatureContext me, const ref Extra extra)
        {
            if (me.casting)
                return false;
            EntityRef target;
            final switch (extra.aim)
            {
            case Aim.self: target = me.self; break;
            case Aim.victim: target = me.victim; break;
            case Aim.raider: target = me.selectTarget(Pick.random, PickFilter.player); break;
            case Aim.hurtAlly: target = injuredAlly(me); break;
            case Aim.crowded:
                EntityRef[1] close;
                if (me.playersNear(8, close[]))
                    target = me.self;
                break;
            }
            return target && me.castSpell(extra.spell, target) == ActionResult.ok;
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer)
                me.signalDungeon(championKilled);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!usedDefense && e.after <= 40)
            {
                usedDefense = true;
                me.castSelf(roles[role].emergency, triggered: true);
            }
        }

        private void focus(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            EntityRef preferred;
            float best = float.max;
            foreach (player; nearby[0 .. me.playersNear(75, nearby[])])
            {
                const hp = me.healthPercentOf(player);
                const score = hp + me.distanceTo(player) / 5 + me.random(12);
                if (score < best)
                {
                    preferred = player;
                    best = score;
                }
            }
            if (preferred)
            {
                me.resetThreat();
                me.attack(preferred);
            }
        }

        private EntityRef injuredAlly(ref CreatureContext me)
        {
            EntityRef lowest;
            uint health = 95;
            EntityRef[2] pair;
            foreach (row; roles)
                foreach (entry; [row.alliance, row.horde])
                    foreach (champ; pair[0 .. me.creaturesNearby(entry, 55, pair[])])
                    {
                        const current = me.healthPercentOf(champ);
                        if (current < health)
                        {
                            lowest = champ;
                            health = current;
                        }
                    }
            return lowest;
        }

        private void healAlly(ref CreatureContext me, uint spell)
        {
            if (const ally = injuredAlly(me))
                me.castSpell(spell, ally);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (pet)
                me.despawn(pet);
            if (captain)
                me.signal(captain, rosterDeath);
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            if (pet)
                me.despawn(pet);
            pet = EntityRef.init;
        }
        void on(ref CreatureContext me, const ref Unsummoned e)
        {
            if (pet)
                me.despawn(pet);
        }
    }

    /// The shamans' fury leaves their team spent, as a player's does: a second one does nothing for them.
    @spell("spell_trial_champion_fury")
    @spellIds(bloodlust, heroism)
    struct ChampionFury
    {
        private enum uint exhaustion = 57_723, sated = 57_724;

        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (s.hasAura(e.target, exhaustion) || s.hasAura(e.target, sated))
                s.exclude();
        }

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect == 0)
                s.castSpell(e.target, s.spellId == heroism ? exhaustion : sated, e.target);
        }
    }

    /// The druid's Lifebloom blooms when it runs out or is dispelled.
    @spell("spell_trial_champion_lifebloom")
    @spellIds(lifebloom[0], lifebloom[1], lifebloom[2], lifebloom[3])
    struct ChampionLifebloom
    {
        private enum uint[4] bloom = [66_094, 67_954, 67_955, 67_956];

        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (!s.health(e.target))
                return;
            foreach (i, spell; lifebloom)
                if (spell == s.spellId)
                    s.castSpell(e.target, bloom[i], e.target);
        }
    }

    @creature("npc_wrath_zhaagrym", "npc_wrath_cat")
    struct Companion
    {
        enum Step : ubyte { attack, interrupt }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.attack, 5.seconds, 9.seconds);
            if (me.self.entry == felhunter)
                steps.every(Step.interrupt, 12.seconds, 24.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.interrupt)
                me.castSpell(67_519);
            else
                me.castSpell(me.self.entry == felhunter ? 67_518 : 67_793);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }
}
