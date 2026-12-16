/// Thorim's arena, the two gauntlet gates, and Sif's hard-mode intervention.
module dmangos.content.ulduarthorim;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduarkologarn : kologarnState;

    package enum uint thorimEntry = 32_865, colossusEntry = 32_872, giantEntry = 32_873;
    package enum Tag thorimState = tag!"ulduar.thorim", corridorState = tag!"ulduar.thorim_corridor";
    package enum Tag thorimHard = tag!"ulduar.thorim_hard", thorimLever = tag!"ulduar.thorim_open_lever";
    package enum Tag thorimFaction = tag!"ulduar.thorim_horde";
    private enum Tag openingKilled = tag!"ulduar.thorim_opening_death", helpSif = tag!"ulduar.thorim_sif_assist";
    private enum uint sifEntry = 33_196, behemoth = 32_882, acolyte = 32_886;
    private enum uint sheath = 62_276, hammer = 62_042, deafening = 62_470, dominion = 62_507, weakened = 62_565;
    private enum uint strike = 62_130, charge = 62_279, overload = 62_392, blast = 64_972;
    private enum uint[2] lightning = [62_131, 64_215];
    private immutable Location arena = Location(2134.9f, -263.7f, 419.84f, 1.57f);
    private immutable Location balcony = Location(2148.3f, -297.8f, 438.33f, 2.69f);
    private immutable Location[6] opening = [
        Location(2139.6f, -262.2f, 419.84f, 5.83f), Location(2129.3f, -261.7f, 419.84f, 4.93f),
        Location(2133.9f, -255.6f, 419.84f, 5.09f), Location(2142.4f, -257.1f, 419.84f, 5.31f),
        Location(2130.2f, -269.1f, 419.84f, 0.21f), Location(2135.9f, -271.3f, 419.84f, 1.21f),
    ];
    private immutable Location[4] entries = [
        Location(2154.2f, -276.0f, 419.84f, 2.82f), Location(2116.1f, -278.3f, 419.84f, 0.32f),
        Location(2155.0f, -247.1f, 419.84f, 3.52f), Location(2115.0f, -245.9f, 419.84f, 5.58f),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(hammer, explicitTargetEffects: 0b111),
        SpellRule(deafening, pulsesOnCreature: true),
    ];

    @creature("boss_wrath_thorim")
    struct Thorim
    {
        enum Phase : ubyte { idle, opening, gauntlet, arena, finished }
        enum Step : ubyte { watch, wave, hammer, pillar, sifChannel, hardExpired, jump, strike, chain, charge,
            berserk, victory, leave }
        Schedule!Step steps;
        Phase phase;
        EntityRef sif, challenger;
        EntityRef[] starters, waves;
        ubyte mode;
        bool hard;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.deathPrevention(on: true);
            beginWaiting(me);
        }

        private void beginWaiting(ref CreatureContext me)
        {
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.combatMovement(on: false);
            me.melee(on: false);
            steps.every(Step.watch, 500.msecs);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            import std.algorithm.searching : canFind;

            if (e.id != openingKilled || phase != Phase.opening || !starters.canFind(e.from))
                return;
            foreach (ref fighter; starters)
                if (fighter == e.from)
                    fighter = EntityRef.init;
            if (!starters.canFind!(fighter => !!fighter))
                prepareGauntlet(me);
        }

        private void prepareGauntlet(ref CreatureContext me)
        {
            phase = Phase.gauntlet;
            hard = true;
            if (const player = arenaTarget(me))
                me.attack(player);
            me.holdCombat(on: true);
            me.signalDungeon(thorimState, EncounterState.inProgress);
            me.castSelf(sheath, triggered: true);
            sif = me.summon(sifEntry, balcony);
            steps.every(Step.wave, 12.seconds, 12.seconds);
            steps.every(Step.hammer, 25.seconds, 16.seconds);
            steps.every(Step.pillar, 20.seconds, 20.seconds);
            steps.after(Step.sifChannel, 22.seconds);
            steps.after(Step.hardExpired, 180.seconds);
            steps.after(Step.berserk, 365.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!e.attacker.isPlayer)
                return;
            if (phase == Phase.gauntlet && me.askDungeon(corridorState) == 2)
            {
                Location at;
                if (me.locationOf(e.attacker, at) && at.z > 435 && at.distanceSq(me.location) <= 35 * 35)
                {
                    challenger = e.attacker;
                    steps.after(Step.jump, 1.msecs);
                }
            }
            else if (phase == Phase.arena && e.after == 0)
            {
                phase = Phase.finished;
                steps.clear();
                steps.after(Step.victory, 1.msecs);
            }
        }

        private void jumpIntoArena(ref CreatureContext me)
        {
            phase = Phase.arena;
            foreach (step; [Step.wave, Step.hammer, Step.pillar, Step.sifChannel, Step.hardExpired])
                steps.cancel(step);
            me.removeAura(me.self, sheath);
            me.teleport(arena);
            me.resetThreat();
            me.melee(on: true);
            me.combatMovement(on: true);
            me.zoneCombat();
            const player = arenaTarget(me);
            me.attack(player ? player : challenger);
            if (hard && sif)
                me.signal(sif, helpSif);
            steps.every(Step.strike, 15.seconds, 20.seconds);
            steps.every(Step.chain, 10.seconds, 8.seconds);
            steps.every(Step.charge, 14.seconds, 14.seconds);
        }

        private void watchRaid(ref CreatureContext me)
        {
            if (phase == Phase.finished)
                return;
            const player = arenaTarget(me);
            if (phase == Phase.idle)
            {
                if (player && me.askDungeon(kologarnState) == EncounterState.done)
                    openArena(me);
                return;
            }
            if (phase == Phase.gauntlet && me.askDungeon(corridorState) == 2)
                me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            if (!player && (phase != Phase.arena || !me.alive(challenger)))
                me.evade();
        }

        private void openArena(ref CreatureContext me)
        {
            phase = Phase.opening;
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            const horde = me.askDungeon(thorimFaction) != 0;
            const soldier = horde ? 32_885 : 32_883;
            const captain = horde ? 32_908 : 32_907;
            const uint[] roster = [behemoth, captain, soldier, soldier, acolyte, acolyte];
            foreach (i; 0 .. (mode ? roster.length : 5))
                if (const fighter = me.summon(roster[i], opening[i]))
                    starters ~= fighter;
        }

        private EntityRef arenaTarget(ref CreatureContext me)
        {
            EntityRef[25] nearby, inside;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(125, nearby[])])
            {
                Location at;
                if (me.locationOf(player, at) && at.distanceSq2d(arena) <= 37 * 37 && at.z >= 414 && at.z < 426)
                    inside[count++] = player;
            }
            return count ? inside[me.random(cast(uint)count)] : EntityRef.init;
        }

        private void addWave(ref CreatureContext me)
        {
            const player = arenaTarget(me);
            if (!player)
                return;
            const uint[] roster = [32_904, 32_904, 32_876, 32_877, 32_878];
            foreach (i; 0 .. (mode ? 5 : 3))
                if (const add = me.summon(roster[me.random(cast(uint)roster.length)], entries[me.random(4)]))
                {
                    waves ~= add;
                    me.attack(add, player);
                }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.watch: watchRaid(me); break;
            case Step.wave: addWave(me); break;
            case Step.hammer:
                if (const player = arenaTarget(me))
                    me.castSpell(hammer, player, triggered: true);
                break;
            case Step.pillar:
                if (const player = arenaTarget(me))
                    me.castAs(player, blast, player, triggered: true);
                break;
            case Step.sifChannel:
                if (me.alive(sif))
                    me.castAs(sif, dominion, me.self);
                break;
            case Step.hardExpired:
                hard = false;
                me.despawn(sif);
                me.castSelf(weakened, triggered: true);
                break;
            case Step.jump: jumpIntoArena(me); break;
            case Step.strike: me.castSpell(strike); break;
            case Step.chain:
                if (const player = arenaTarget(me))
                    me.castSpell(lightning[mode], player);
                break;
            case Step.charge: me.castSelf(charge, triggered: true); break;
            case Step.berserk:
                me.castSelf(47_008, triggered: true);
                if (phase == Phase.gauntlet)
                    me.castSelf(overload, triggered: true);
                break;
            case Step.victory:
                me.signalDungeon(thorimHard, hard ? 1 : 0);
                me.signalDungeon(thorimState, EncounterState.done);
                clearWave(me);
                me.holdCombat(on: false);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                me.evade();
                steps.after(Step.leave, 15.seconds);
                break;
            case Step.leave: me.despawn(); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (phase == Phase.finished)
                return;
            steps.clear();
            phase = Phase.idle;
            clearWave(me);
            me.removeAura(me.self, sheath);
            me.removeAura(me.self, weakened);
            me.removeAura(me.self, charge);
            me.holdCombat(on: false);
            me.signalDungeon(thorimState, EncounterState.notStarted);
            beginWaiting(me);
        }

        private void clearWave(ref CreatureContext me)
        {
            foreach (fighter; starters)
                if (fighter)
                    me.despawn(fighter);
            foreach (fighter; waves)
                me.despawn(fighter);
            if (sif)
                me.despawn(sif);
            sif = EntityRef.init;
            starters = waves = null;
        }
    }

    @creature("npc_wrath_thorim_opening_combatant")
    struct OpeningCombatant
    {
        enum Cast : ubyte { first, second }
        Schedule!Cast casts;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            casts.every(Cast.first, 2.seconds, 7.seconds);
            casts.every(Cast.second, 8.seconds, 11.seconds);
        }

        void on(ref CreatureContext me, Cast step)
        {
            const entry = me.self.entry;
            if (entry == behemoth)
                me.castSelf(step == Cast.first ? 62_413 : 62_411);
            else if (entry == acolyte)
                me.castSelf(step == Cast.first ? 62_328 : 62_333);
            else
                me.castSpell(step == Cast.first ? 62_417 : 64_978);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (const boss = me.creatureNearby(thorimEntry, 110))
                me.signal(boss, openingKilled);
        }

        void on(ref CreatureContext me, const ref Reset e) { casts.clear(); }
    }

    @creature("npc_wrath_thorim_arena_combatant")
    struct ArenaCombatant
    {
        enum Cast : ubyte { attack }
        Schedule!Cast casts;
        void on(ref CreatureContext me, const ref EnteredCombat e) { casts.every(Cast.attack, 3.seconds, 7.seconds); }
        void on(ref CreatureContext me, Cast step)
        {
            switch (me.self.entry)
            {
            case 32_876: me.castSpell(64_151); break;
            case 32_877: me.castSelf(62_398); break;
            case 32_878: me.castSpell(62_131); break;
            case 33_110: me.castSelf(62_334); break;
            default: me.castSpell(64_978); break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { casts.clear(); }
    }

    private mixin template CorridorGuard(uint support, uint offense)
    {
        enum Cast : ubyte { defend, attack }
        Schedule!Cast casts;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            casts.every(Cast.defend, 9.seconds, 17.seconds);
            casts.every(Cast.attack, 4.seconds, 13.seconds);
        }
        void on(ref CreatureContext me, Cast step)
        {
            if (step == Cast.defend)
                me.castSelf(support);
            else
                me.castSpell(offense);
        }
        void on(ref CreatureContext me, const ref Reset e) { casts.clear(); }
    }

    @creature("npc_wrath_runic_colossus")
    struct Colossus { mixin CorridorGuard!(62_338, 62_465); }

    @creature("npc_wrath_ancient_rune_giant")
    struct Giant { mixin CorridorGuard!(62_321, 62_526); }

    @creature("boss_wrath_sif")
    struct Sif
    {
        enum Cast : ubyte { bolt, volley, nova, storm }
        Schedule!Cast casts;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.melee(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != helpSif || e.from.entry != thorimEntry)
                return;
            Location at = arena;
            at.x += 8;
            me.teleport(at);
            casts.every(Cast.bolt, 2.seconds, 3.seconds);
            casts.every(Cast.volley, 12.seconds, 13.seconds);
            casts.every(Cast.nova, 17.seconds, 19.seconds);
            casts.every(Cast.storm, 8.seconds, 24.seconds);
        }

        void on(ref CreatureContext me, Cast step)
        {
            const mode = me.askDungeon(raidMode) & 1;
            final switch (step)
            {
            case Cast.bolt:
                EntityRef[25] nearby;
                const count = me.playersNear(40, nearby[]);
                if (count)
                    me.castSpell(mode ? 62_601 : 62_583, nearby[me.random(cast(uint)count)], triggered: true);
                break;
            case Cast.volley: me.castSelf(mode ? 62_604 : 62_580, triggered: true); break;
            case Cast.nova: me.castSelf(mode ? 62_605 : 62_597, triggered: true); break;
            case Cast.storm: me.castSelf(mode ? 62_602 : 62_576, triggered: true); break;
            }
        }
    }

    @gameObject("go_wrath_thorim_lever")
    struct Lever
    {
        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            if (go.askDungeon(thorimState) == EncounterState.inProgress)
                go.signalDungeon(thorimLever);
        }
    }
}
