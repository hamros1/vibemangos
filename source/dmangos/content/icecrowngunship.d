/// The Gunship Battle in Icecrown Citadel. The two routes and the deck placements come from the Wrath data.
module dmangos.content.icecrowngunship;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package enum Tag gunshipState = tag!"icecrown.gunship", gunshipDocked = tag!"icecrown.gunship_docked";
    package enum Tag gunshipLaunch = tag!"icecrown.gunship_launch", gunshipFreeze = tag!"icecrown.gunship_freeze";
    package enum Tag gunshipOffering = tag!"icecrown.gunship_offering";
    private enum uint rampart = 22_663, broadside = 22_664, rise = 22_665, opposingBroadside = 22_860, farOff = 22_861;
    private enum uint skybreaker = 201_580, orgrimsHammer = 201_812, enemySkybreaker = 201_811, enemyHammer = 201_581;
    private enum uint muradin = 36_948, saurfang = 36_939, zafod = 37_184;
    private enum uint skybreakerHull = 37_540, hammerHull = 37_215, allianceCannon = 36_838, hordeCannon = 36_839;
    private enum uint belowZero = 69_705, hostile = 14, alliance = 84, horde = 83, nonAttackable = 0x2;
    private enum uint rocketPack = 49_278, pitchOnSkybreaker = 70_374, pitchOnHammer = 70_383;
    private enum uint arsenalExplosion = 72_137, wipeExplosion = 72_134;
    private enum uint resetAlliance = 70_446, resetHorde = 71_284;
    private enum uint allianceStartText = 15_101, hordeStartText = 15_219, packText = 15_134;
    private immutable uint[4] allianceArmories = [201_873, 201_874, 201_872, 201_875];
    private immutable uint[4] hordeArmories = [202_178, 202_180, 202_177, 202_179];

    package enum GunshipStep : ubyte { intro, watchDecks, freezeCannons, reinforcement, disengage, reset, burningPitch, speak, boarded }

    /// What the captains say while the raid's ship is under way, and as the other comes alongside.
    private static immutable SpokenLine[] voyage = [
        { 5000, muradin, 37_677, 1 }, { 5000, saurfang, 37_689, 2 }, { 10_000, muradin, 37_678, 1 },
        { 16_000, saurfang, 37_691, 2 }, { 29_600, saurfang, 37_692, 2 }, { 33_000, muradin, 37_679, 1 },
        { 39_000, muradin, 37_680, 1 }, { 39_200, saurfang, 37_694, 2 }, { 45_000, muradin, 37_681, 1 },
    ];
    private static immutable SpokenLine[] broadsides = [
        { 100, muradin, 37_682, 1 }, { 100, saurfang, 37_697, 2 }, { 4000, muradin, 37_699, 2 },
        { 5000, saurfang, 37_685, 1 }, { 11_000, muradin, 37_683, 1 }, { 11_000, saurfang, 37_698, 2 },
    ];

    private struct Visitor
    {
        EntityRef player;
        uint visits; /// of the other ship's deck
        bool aboard;
    }

    /// Ship and crew handles are transient. An unfinished fight starts again at the first dock on reopening the raid.
    package struct GunshipBattle
    {
        EntityRef friendly, opposing, captain, opponent, friendlyHull, opposingHull, mage;
        EntityRef[] cannons;
        EntityRef[] crew;
        EntityRef[] boarders;
        EncounterState state;
        bool hordeRaid, ownShipReady, enemyShipReady, finalDock;
        private Speech speech;
        private Visitor[] visitors;

        /// "Without any raid member visiting the enemy gunship more than twice".
        bool boardedTooOften() const
        {
            import std.algorithm.searching : any;

            return visitors.any!(who => who.visits > 2);
        }

        void prepare(ref InstanceContext copy, EntityRef player, bool won)
        {
            if (friendly || !player)
                return;
            hordeRaid = copy.horde(player);
            spawnFriendly(copy, won ? rise : rampart);
            finalDock = won && cast(bool) friendly;
            if (won)
                state = EncounterState.done;
        }

        private void spawnFriendly(ref InstanceContext copy, uint dock)
        {
            friendly = copy.createShip(hordeRaid ? orgrimsHammer : skybreaker, dock);
            if (!friendly)
                return;
            const cannon = hordeRaid ? hordeCannon : allianceCannon;
            const commander = hordeRaid ? saurfang : muradin;
            const hull = hordeRaid ? hammerHull : skybreakerHull;
            const deckhand = hordeRaid ? 36_971u : 36_970u;
            const pilot = hordeRaid ? 37_833u : 37_182u;
            captain = copy.summonOnDeck(friendly, commander, captainStation(hordeRaid));
            foreach (actor; copy.deckCrew(friendly, [hull, zafod, deckhand, pilot, cannon]))
            {
                if (actor.entry == hull)
                {
                    friendlyHull = actor;
                    copy.setFaction(actor, hordeRaid ? horde : alliance);
                }
                else if (actor.entry == cannon)
                    cannons ~= actor;
            }
        }

        private static Location captainStation(bool hordeShip)
        {
            // The captains' deck-relative placements in the world data's ship interiors.
            return hordeShip ? Location(36.41f, 0.18f, 36.72f, 3.11f) : Location(1.34f, -0.08f, 20.85f, 3.16f);
        }

        void launch(ref InstanceContext copy, ref Schedule!GunshipStep steps, EntityRef speaker, EntityRef player)
        {
            if (state != EncounterState.notStarted || !captain || speaker != captain || !friendlyHull
                || !copy.alive(player) || copy.horde(player) != hordeRaid)
                return;
            opposing = copy.createShip(hordeRaid ? enemySkybreaker : enemyHammer, farOff);
            if (!opposing)
                return;
            opponent = copy.summonOnDeck(opposing, hordeRaid ? muradin : saurfang, captainStation(!hordeRaid));
            foreach (actor; copy.deckCrew(opposing, [hordeRaid ? skybreakerHull : hammerHull]))
            {
                opposingHull = actor;
                copy.setFaction(actor, hostile);
            }
            if (!opponent || !opposingHull || !copy.sailShip(friendly, broadside))
            {
                clearOpponent(copy);
                return;
            }
            state = EncounterState.inProgress;
            ownShipReady = enemyShipReady = false;
            steps.after(GunshipStep.speak, speech.begin(voyage, hordeRaid ? 2 : 1));
            steps.after(GunshipStep.intro, hordeRaid ? 24_600.msecs : 28.seconds);
        }

        bool staged() const { return ownShipReady && enemyShipReady && state == EncounterState.inProgress; }

        void arrived(ref InstanceContext copy, ref Schedule!GunshipStep steps, const ref ShipArrived e)
        {
            if (e.ship == friendly && e.arrival == rise && state == EncounterState.done)
            {
                finalDock = true;
                return;
            }
            if (state != EncounterState.inProgress)
                return;
            if (e.ship == friendly && e.arrival == broadside)
                ownShipReady = true;
            else if (e.ship == opposing && e.arrival == opposingBroadside)
                enemyShipReady = true;
            else
                return;
            if (staged())
                startFight(copy, steps);
        }

        private void startFight(ref InstanceContext copy, ref Schedule!GunshipStep steps)
        {
            steps.after(GunshipStep.speak, speech.begin(broadsides, hordeRaid ? 2 : 1));
            copy.unitFlags(friendlyHull, nonAttackable, set: false);
            copy.unitFlags(opposingHull, nonAttackable, set: false);
            copy.setFaction(opponent, hostile);
            copy.bossFrame(friendlyHull, shown: true, order: 1);
            copy.bossFrame(opposingHull, shown: true, order: 2);
            spawnRangedCrew(copy);
            visitors = null;
            steps.every(GunshipStep.watchDecks, 500.msecs);
            steps.every(GunshipStep.reinforcement, 30.seconds);
            steps.every(GunshipStep.freezeCannons, 38.seconds);
            steps.every(GunshipStep.burningPitch, 60.seconds, 30.seconds); // (an estimate)
        }

        void run(ref InstanceContext copy, ref Schedule!GunshipStep steps, GunshipStep step)
        {
            final switch (step)
            {
            case GunshipStep.intro:
                if (!copy.sailShip(opposing, opposingBroadside))
                    endBattle(copy, steps, won: false);
                break;
            case GunshipStep.watchDecks:
                watchDecks(copy, steps);
                break;
            case GunshipStep.freezeCannons:
                callMage(copy);
                break;
            case GunshipStep.reinforcement:
                if (sendBoarders(copy))
                    steps.after(GunshipStep.boarded, 6.seconds);
                spawnRangedCrew(copy);
                break;
            case GunshipStep.boarded:
                copy.sayText(captain, hordeRaid ? 37_712 : 37_704);
                break;
            case GunshipStep.speak:
                if (const pause = speech.speak(copy, [captain, opponent]))
                    steps.after(step, pause.msecs);
                break;
            case GunshipStep.disengage:
                recoverRaid(copy, won: true);
                clearOpponent(copy);
                copy.sailShip(friendly, rise);
                break;
            case GunshipStep.reset:
                reset(copy);
                break;
            case GunshipStep.burningPitch:
                // Thrown at the raid's own hull: time is on the other ship's side.
                copy.castSpell(opposingHull, hordeRaid ? pitchOnHammer : pitchOnSkybreaker, friendlyHull);
                break;
            }
        }

        /// Where one lands on the other ship.
        private Location opposingLanding() const
        {
            return hordeRaid ? Location(-10, 0, 21, 0) : Location(20, 0, 35, 3.14f);
        }

        /// Counts the raid's leaps to the other ship.
        private void countVisit(EntityRef player, bool aboard)
        {
            foreach (ref who; visitors)
                if (who.player == player)
                {
                    if (aboard && !who.aboard)
                        ++who.visits;
                    who.aboard = aboard;
                    return;
                }
            if (aboard)
                visitors ~= Visitor(player, 1, aboard: true);
        }

        private Location landing() const
        {
            return hordeRaid ? Location(20, 0, 35, 3.14f) : Location(-10, 0, 21, 0);
        }

        private bool nearDeck(const ref Location at, const ref Location center) const
        {
            return (at.x - center.x) ^^ 2 + (at.y - center.y) ^^ 2 < 150.0f ^^ 2 && at.z > center.z - 55;
        }

        private void watchDecks(ref InstanceContext copy, ref Schedule!GunshipStep steps)
        {
            Location deck, across;
            if (!copy.deckPosition(friendly, landing(), deck))
                return;
            const beside = copy.deckPosition(opposing, opposingLanding(), across);
            EntityRef[25] players;
            bool livingRaider;
            foreach (player; players[0 .. copy.players(players[])])
            {
                Location at;
                if (!copy.alive(player) || !copy.locationOf(player, at) || !nearDeck(at, deck))
                    continue;
                livingRaider = true;
                countVisit(player, beside && at.distanceSq2d(across) < at.distanceSq2d(deck)
                    && at.z > across.z - 18 && at.z < across.z + 18);
                if (at.z < deck.z - 18)
                    copy.landOnDeck(friendly, player, landing());
            }
            if (!livingRaider)
                endBattle(copy, steps, won: false);
        }

        private EntityRef deckTarget(ref InstanceContext copy)
        {
            EntityRef[25] players;
            Location deck;
            if (!copy.deckPosition(friendly, landing(), deck))
                return EntityRef.init;
            EntityRef chosen;
            uint eligible;
            foreach (player; players[0 .. copy.players(players[])])
            {
                Location at;
                if (copy.alive(player) && copy.locationOf(player, at) && nearDeck(at, deck) && !copy.random(++eligible))
                    chosen = player;
            }
            return chosen;
        }

        private void spawnRangedCrew(ref InstanceContext copy)
        {
            if (!staged())
                return;
            const wide = (copy.difficulty & 1) != 0;
            const rifles = wide ? 8 : 4;
            const rockets = wide ? 4 : 2;
            const replacing = crew.length != 0;
            bool newRifles, newRockets;
            if (!replacing)
                crew.length = rifles + rockets;
            auto target = deckTarget(copy);
            foreach (i; 0 .. rifles)
                if (!copy.alive(crew[i]))
                {
                    newRifles = replacing;
                    crew[i] = spawnAtStation(copy, hordeRaid ? 36_969 : 36_968, i, 19, target);
                }
            foreach (i; 0 .. rockets)
                if (!copy.alive(crew[rifles + i]))
                {
                    newRockets = replacing;
                    crew[rifles + i] = spawnAtStation(copy, hordeRaid ? 36_978 : 36_982, i, 10, target);
                }
            if (newRifles)
                copy.sayText(opponent, hordeRaid ? 37_700 : 37_708);
            if (newRockets)
                copy.sayText(opponent, hordeRaid ? 37_701 : 37_709);
        }

        private EntityRef spawnAtStation(ref InstanceContext copy, uint entry, int station, float across,
            EntityRef target)
        {
            const at = hordeRaid ? Location(-42 + station * 6, -across, 21, 4.7f)
                : Location(-16 + station * 5, across, 35, 1.57f);
            auto actor = copy.summonOnDeck(opposing, entry, at);
            if (actor && target)
                copy.attack(actor, target);
            return actor;
        }

        private bool sendBoarders(ref InstanceContext copy)
        {
            if (!staged())
                return false;
            const large = copy.difficulty & 1;
            auto target = deckTarget(copy);
            if (!target)
                return false;
            copy.sayText(opponent, hordeRaid ? 37_702 : 37_710);
            const marine = hordeRaid ? 36_950u : 36_957u, sergeant = hordeRaid ? 36_961u : 36_960u;
            foreach (i; 0 .. (large ? 6 : 3))
            {
                auto at = landing();
                at.x += (i % 3) * 2;
                at.y += (i / 3) * 3;
                if (auto boarder = copy.summonOnDeck(friendly, i % 3 == 2 ? sergeant : marine, at))
                {
                    boarders ~= boarder;
                    copy.attack(boarder, target);
                }
            }
            return true;
        }

        void callMage(ref InstanceContext copy)
        {
            if (!staged() || copy.alive(mage))
                return;
            copy.sayText(opponent, hordeRaid ? 37_703 : 37_711);
            mage = copy.summonOnDeck(opposing, hordeRaid ? 37_116 : 37_117,
                hordeRaid ? Location(-9, 0, 21, 4.7f) : Location(10, 0, 35, 1.57f));
            if (mage)
                copy.castSpell(mage, belowZero, mage, triggered: true);
        }

        bool creatureDied(ref InstanceContext copy, ref Schedule!GunshipStep steps, EntityRef actor)
        {
            if (!staged())
                return false;
            if (actor == mage)
            {
                mage = EntityRef.init;
                clearFreeze(copy);
            }
            if (actor == opposingHull || actor == friendlyHull)
            {
                const won = actor == opposingHull;
                endBattle(copy, steps, won);
                return won;
            }
            return false;
        }

        private void clearFreeze(ref InstanceContext copy)
        {
            foreach (cannon; cannons)
                copy.removeAura(cannon, belowZero);
        }

        private void endBattle(ref InstanceContext copy, ref Schedule!GunshipStep steps, bool won)
        {
            steps.clear();
            clearFreeze(copy);
            copy.bossFrame(friendlyHull, shown: false);
            copy.bossFrame(opposingHull, shown: false);
            if (copy.alive(mage))
                copy.despawn(mage);
            mage = EntityRef.init;
            foreach (actor; crew)
                if (copy.alive(actor))
                    copy.despawn(actor);
            foreach (actor; boarders)
                if (copy.alive(actor))
                    copy.despawn(actor);
            crew = null;
            boarders = null;
            copy.sayText(captain, won ? (hordeRaid ? 37_713 : 37_705) : (hordeRaid ? 37_714 : 37_706));
            copy.castSpell(won ? opposingHull : friendlyHull, won ? arsenalExplosion : wipeExplosion,
                won ? opposingHull : friendlyHull, triggered: true);
            state = won ? EncounterState.done : EncounterState.failed;
            if (!won)
                recoverRaid(copy, won: false);
            steps.after(won ? GunshipStep.disengage : GunshipStep.reset, 5.seconds);
        }

        private void recoverRaid(ref InstanceContext copy, bool won)
        {
            Location deck;
            if (!copy.deckPosition(friendly, landing(), deck))
                return;
            EntityRef[25] players;
            foreach (player; players[0 .. copy.players(players[])])
            {
                Location at;
                if (!copy.locationOf(player, at) || !nearDeck(at, deck))
                    continue;
                if (!won)
                    copy.teleportToSpellDestination(player, hordeRaid ? resetHorde : resetAlliance);
                else if (copy.alive(player))
                    copy.landOnDeck(friendly, player, landing());
            }
        }

        private void clearOpponent(ref InstanceContext copy)
        {
            if (opposing)
                copy.removeShip(opposing);
            opposing = opponent = opposingHull = EntityRef.init;
        }

        private void reset(ref InstanceContext copy)
        {
            auto old = friendly;
            clearOpponent(copy);
            copy.removeShip(old);
            const isHorde = hordeRaid;
            this = GunshipBattle.init;
            hordeRaid = isHorde;
            spawnFriendly(copy, rampart);
        }

        EntityRef armory(ref InstanceContext copy)
        {
            const offset = hordeRaid ? Location(-19.8726f, -14.1748f, 33.6377f, 0)
                : Location(-45.4489f, -0.062f, 20.564f, 0);
            Location at;
            if (!finalDock || !copy.deckPosition(friendly, offset, at))
                return EntityRef.init;
            const entry = (hordeRaid ? hordeArmories : allianceArmories)[copy.difficulty];
            return copy.summonObject(entry, at);
        }
    }

    @creature("npc_wrath_muradin_bronzebeard")
    struct Muradin { mixin GunshipCaptain!allianceStartText; }

    @creature("npc_wrath_high_overlord_saurfang")
    struct HighOverlordSaurfang { mixin GunshipCaptain!hordeStartText; }

    private mixin template GunshipCaptain(uint greeting)
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            if (me.askDungeon(gunshipOffering) != 1)
                return;
            GossipMenu menu;
            menu.add(GossipIcon.chat, "We're ready to depart.", gunshipLaunch);
            me.sendGossip(e.player, greeting, menu);
            me.consume();
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action == gunshipLaunch)
            {
                me.closeGossip(e.player);
                me.signalDungeon(gunshipLaunch, cast(int) e.player.guid);
            }
        }
    }

    @creature("npc_wrath_zafod_boombox")
    struct Zafod
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            if (me.askDungeon(gunshipState) == EncounterState.done)
                return;
            GossipMenu menu;
            menu.add(GossipIcon.chat, "I'd like a rocket pack.", rocketPack);
            me.sendGossip(e.player, packText, menu);
            me.consume();
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action != rocketPack || me.askDungeon(gunshipState) == EncounterState.done)
                return;
            me.closeGossip(e.player);
            me.giveItem(e.player, rocketPack);
        }
    }

    @creature("boss_wrath_icecrown_battle_gunship")
    struct Hull
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(nonAttackable);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.crossed(90))
                me.signalDungeon(gunshipFreeze);
        }
    }

    /// Crews grow dangerous if left alive: Experienced, Veteran, Elite. The times are estimates.
    private enum Rank : ubyte { experienced, veteran, elite }
    private immutable uint[3] rankSpells = [71_188, 71_193, 71_195];

    private void signOn(ref Schedule!Rank ranks)
    {
        foreach (i; 0 .. rankSpells.length)
            ranks.after(cast(Rank) i, (20 * (i + 1)).seconds);
    }

    private void promote(ref CreatureContext me, Rank rank)
    {
        if (rank)
            me.removeAura(me.self, rankSpells[rank - 1]);
        me.castSelf(rankSpells[rank], triggered: true);
    }

    @creature("npc_wrath_icecrown_gunship_boarding_party")
    struct Marine
    {
        Schedule!Rank ranks;
        void on(ref CreatureContext me, const ref Spawned e) { signOn(ranks); }
        void on(ref CreatureContext me, Rank rank) { promote(me, rank); }
    }

    @creature("npc_wrath_icecrown_gunship_ranged_crew")
    struct Marksman
    {
        enum Step : ubyte { shoot }
        Schedule!Step steps;
        Schedule!Rank ranks;

        void on(ref CreatureContext me, Rank rank) { promote(me, rank); }

        void on(ref CreatureContext me, const ref Spawned e)
        {
            signOn(ranks);
            me.melee(on: false);
            me.combatMovement(on: false);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.shoot, 2.seconds); }
        void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }

        void on(ref CreatureContext me, Step step)
        {
            if (me.victim)
                me.castSpell(me.self.entry == 36_969 ? 70_162 : 70_161, me.victim);
        }
    }

    @creature("npc_wrath_icecrown_gunship_sergeant")
    struct Sergeant
    {
        enum Step : ubyte { wound, storm }
        Schedule!Step steps;
        Schedule!Rank ranks;

        void on(ref CreatureContext me, Rank rank) { promote(me, rank); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.wound, 5.seconds);
            steps.every(Step.storm, 15.seconds);
        }

        void on(ref CreatureContext me, const ref Spawned e) { signOn(ranks); }

        void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.storm)
                me.castSelf(69_652);
            else if (me.victim)
                me.castSpell(69_651, me.victim);
        }
    }

    @creature("npc_wrath_icecrown_gunship_artillery_crew")
    struct ArtilleryCrew
    {
        enum Step : ubyte { launchRocket }
        Schedule!Step steps;
        Schedule!Rank ranks;

        void on(ref CreatureContext me, Rank rank) { promote(me, rank); }

        void on(ref CreatureContext me, const ref Spawned e)
        {
            signOn(ranks);
            me.melee(on: false);
            me.combatMovement(on: false);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.launchRocket, 8.seconds); }
        void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }

        void on(ref CreatureContext me, Step step)
        {
            if (me.victim)
                me.castSpell(69_679, me.victim);
        }
    }

    @spell("spell_icecrown_rocket_pack_allowed")
    @spellIds(68_645)
    struct RocketPackFlight
    {
        void on(ref SpellContext s, const ref CastChecked e)
        {
            switch (s.raidShipEntry(e.caster))
            {
            case skybreaker, orgrimsHammer, enemySkybreaker, enemyHammer:
                break;
            default:
                s.refuse();
            }
        }
    }
}
