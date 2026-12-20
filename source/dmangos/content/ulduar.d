/// Ulduar's siege staging, tower events, and the gate into the courtyard.
module dmangos.content.ulduar;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.state : appended;

static if (isWotlk)
{
    import dmangos.content.ulduarignis : ignisEntry, ignisState, ironConstruct;
    import dmangos.content.ulduarrazorscale : Expedition, RazorStep;
    import dmangos.content.ulduardeconstructor : xtEntry, xtState, xtHardMode;
    import dmangos.content.ulduarkologarn : kologarnEntry, kologarnState;
    import dmangos.content.ulduarassembly : Assembly;
    import dmangos.content.ulduarauriaya : auriayaEntry, auriayaState;
    import dmangos.content.ulduarkeepers : KeeperWings;
    import dmangos.content.ulduarvezax : vezaxEntry, vezaxState, vezaxHard;
    import dmangos.content.ulduardescent : InnerSanctum, InnerStep;
    import dmangos.content.ulduaryogg : defeatedKeepers, fragmentsThrown, yoggEntry;
    import dmangos.content.ulduarmimiron : mimironState;
    import dmangos.content.ulduarfeats : judgeWings, UlduarFeats;

    package enum uint flameLeviathan = 33_113;
    package enum Tag leviathanState = tag!"ulduar.leviathan", raidMode = tag!"ulduar.mode";
    package enum Tag siegeTowers = tag!"ulduar.siege_towers", siegeReady = tag!"ulduar.siege_ready";
    package enum Tag siegeStarted = tag!"ulduar.siege_started";
    private enum Tag startSiege = tag!"ulduar.begin_siege";
    private enum uint brann = 33_579, loreKeeper = 33_686, colossus = 33_237;
    private enum uint leviathanGate = 194_630, scrapyardGate = 194_631, vehicleBarrier = 194_416;
    private enum uint antechamberGate = 194_553;
    private enum uint stoneBridge = 194_232;
    private enum uint councilDoor = 194_554, archivumDoor = 194_556;
    private enum uint descentDoor = 194_750;
    private enum uint[2] livingStone = [195_046, 195_047];
    private enum uint[4] towers = [194_375, 194_377, 194_370, 194_371];
    private enum uint[4] destroyed = [21_030, 21_031, 21_032, 21_033];
    private enum uint[4] generators = [194_663, 194_666, 194_665, 194_664];
    private enum ubyte fullSiege = 0b1111, bothColossi = 0b11;
    private enum uint expeditionBase = 64_014, formationGrounds = 64_032, colossalForge = 64_028, scrapyardPad = 64_031,
        antechamberPad = 64_030, shatteredWalkway = 64_029, conservatory = 64_024, invention = 64_025, prison = 65_042;

    @instance("wrath_ulduar")
    struct Ulduar
    {
        private bool siegeBegun;
        private ubyte towerMask, colossi;
        private bool heartbreak;
        private bool animusDefeated;
        private KeeperWings keepers;
        private InnerSanctum inner;
        @transient EncounterState siege, forge, scrapyard, walkway, sanctum, descent;
        @transient EntityRef boss, xt, giant, frontGate, farGate, barrier, antechamber, bridge;
        @transient EntityRef[4] tower, generator;
        @transient EntityRef[2] gateColossi;
        @transient EntityRef councilEntrance, archivum, descentExit;
        @transient Expedition expedition;
        bool valanyrReforged; // the fragments went into Yogg-Saron's maw
        @transient Schedule!RazorStep repairs;
        @transient Schedule!InnerStep planetarium;
        @transient Assembly assembly;
        @appended UlduarFeats feats;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (copy.entryKilled(flameLeviathan))
                siege = EncounterState.done;
            if (copy.entryKilled(ignisEntry))
                forge = EncounterState.done;
            if (copy.entryKilled(xtEntry))
                scrapyard = EncounterState.done;
            if (copy.entryKilled(kologarnEntry))
                walkway = EncounterState.done;
            if (copy.entryKilled(auriayaEntry))
                sanctum = EncounterState.done;
            inner.restored(copy, planetarium);
            if (copy.entryKilled(vezaxEntry))
            {
                descent = EncounterState.done;
                inner.descentOpened(copy);
            }
            expedition.restored(copy);
            assembly.restored(copy);
            keepers.restored(copy);
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            expedition.loaded(copy, e);
            assembly.loaded(copy, e);
            keepers.loaded(copy, e);
            inner.loaded(copy, e);
            if (e.summoned)
                return;
            switch (e.creature.entry)
            {
            case flameLeviathan:
                boss = e.creature;
                updateSiege(copy);
                break;
            case xtEntry:
                xt = e.creature;
                updateScrapyard(copy);
                break;
            case kologarnEntry:
                giant = e.creature;
                updateWalkway(copy);
                break;
            case colossus:
                Location at;
                if (copy.locationOf(e.creature, at) && at.x >= 350)
                    gateColossi[at.y > -15 ? 0 : 1] = e.creature;
                break;
            default:
                break;
            }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            keepers.loaded(copy, e);
            inner.loaded(copy, e);
            switch (e.object.entry)
            {
            case leviathanGate: frontGate = e.object; break;
            case scrapyardGate: farGate = e.object; break;
            case vehicleBarrier: barrier = e.object; break;
            case antechamberGate: antechamber = e.object; break;
            case stoneBridge: bridge = e.object; break;
            case councilDoor: councilEntrance = e.object; break;
            case archivumDoor: archivum = e.object; break;
            case descentDoor:
                descentExit = e.object;
                copy.door(descentExit, descent == EncounterState.done);
                return;
            case livingStone[0]:
            case livingStone[1]:
                if (walkway != EncounterState.done)
                    copy.despawnObject(e.object);
                return;
            default:
                foreach (i, entry; towers)
                    if (e.object.entry == entry)
                    {
                        tower[i] = e.object;
                        if (siegeBegun && !(towerMask & (1u << i)))
                            copy.building(e.object, DestructionState.destroyed);
                        return;
                    }
                foreach (i, entry; generators)
                    if (e.object.entry == entry)
                    {
                        generator[i] = e.object;
                        updateGenerator(copy, i);
                        return;
                    }
                return;
            }
            updateSiege(copy);
            updateScrapyard(copy);
            updateWalkway(copy);
            updateArchivum(copy);
        }

        void on(ref InstanceContext copy, const ref PlayerDied e)
        {
            assembly.playerDied(copy);
            feats.playerDied(copy, e.player);
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            keepers.playerEntered(copy, e);
            inner.playerEntered(copy, e);
        }

        void on(ref InstanceContext copy, const ref EventHappened e)
        {
            if (!siegeBegun || siege == EncounterState.done)
                return;
            foreach (i, event; destroyed)
                if (e.event == event && e.target.entry == towers[i] && (towerMask & (1u << i)))
                {
                    towerMask &= cast(ubyte) ~(1u << i);
                    updateGenerator(copy, i);
                    return;
                }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            keepers.died(copy, e);
            feats.creatureDied(copy, e, keepers.killedElderMask);
            if (e.summoned)
                return;
            if (e.creature.entry == colossus)
            {
                foreach (i, guard; gateColossi)
                    if (e.creature == guard)
                    {
                        colossi |= cast(ubyte)(1u << i);
                        updateSiege(copy);
                        copy.checkpoint();
                        return;
                    }
            }
            else if (e.creature.entry == flameLeviathan)
            {
                siege = EncounterState.done;
                updateSiege(copy);
                updateScrapyard(copy);
                copy.bindPlayers();
                copy.checkpoint();
            }
            else if (e.creature.entry == ignisEntry || e.creature.entry == xtEntry || e.creature.entry == auriayaEntry)
            {
                copy.bindPlayers();
                copy.checkpoint();
            }
            else if (e.creature.entry == vezaxEntry)
            {
                descent = EncounterState.done;
                inner.descentOpened(copy);
                if (descentExit)
                    copy.door(descentExit, open: true);
                copy.bindPlayers();
                copy.checkpoint();
            }
            else if (e.creature.entry == kologarnEntry)
            {
                walkway = EncounterState.done;
                updateWalkway(copy);
                copy.respawnObject(livingStone[copy.difficulty & 1], 604_800);
                copy.bindPlayers();
                copy.checkpoint();
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            feats.signaled(copy, e);
            if (expedition.signaled(copy, repairs, e, siege == EncounterState.done))
                return;
            if (assembly.signaled(copy, e))
            {
                feats.assemblyFights(copy, assembly.engaged);
                updateArchivum(copy);
                return;
            }
            if (keepers.signaled(copy, e) || inner.signaled(copy, planetarium, e, freedForYogg))
                return;
            if (e.id == fragmentsThrown && e.from.entry == yoggEntry)
            {
                valanyrReforged = e.value != 0;
                copy.checkpoint();
                return;
            }
            if (e.from.entry == vezaxEntry)
            {
                if (e.id == vezaxState && descent != EncounterState.done)
                {
                    descent = cast(EncounterState)e.value;
                    return;
                }
                if (e.id == vezaxHard)
                {
                    animusDefeated = e.value != 0;
                    return;
                }
            }
            if (e.id == ignisState && e.from.entry == ignisEntry)
            {
                forge = cast(EncounterState) e.value;
                if (forge == EncounterState.notStarted)
                    copy.respawnKilled(ironConstruct);
                return;
            }
            if (e.id == xtState && e.from == xt)
            {
                scrapyard = cast(EncounterState) e.value;
                updateScrapyard(copy);
                updateWalkway(copy);
                updateArchivum(copy);
                return;
            }
            if (e.id == xtHardMode && e.from == xt)
            {
                heartbreak = e.value != 0;
                copy.checkpoint();
                return;
            }
            if (e.id == kologarnState && e.from == giant)
            {
                walkway = cast(EncounterState) e.value;
                updateWalkway(copy);
                return;
            }
            if (e.id == auriayaState && e.from.entry == auriayaEntry)
            {
                sanctum = cast(EncounterState) e.value;
                if (sanctum == EncounterState.notStarted)
                    copy.respawnKilled(34_014);
                return;
            }
            if (e.id == startSiege && !siegeBegun && siege != EncounterState.done
                && (e.from.entry == brann || e.from.entry == loreKeeper))
            {
                siegeBegun = true;
                towerMask = e.from.entry == loreKeeper ? fullSiege : 0;
                foreach (i, building; tower)
                {
                    if (building && !towerMask)
                        copy.building(building, DestructionState.destroyed);
                    updateGenerator(copy, i);
                }
                updateSiege(copy);
                copy.checkpoint();
            }
            else if (e.id == leviathanState && e.from == boss && siege != EncounterState.done)
            {
                siege = cast(EncounterState) e.value;
                updateSiege(copy);
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            switch (e.id)
            {
            case raidMode: copy.answer(copy.difficulty); break;
            case siegeTowers: copy.answer(towerMask); break;
            case siegeReady: copy.answer(siegeBegun && colossi == bothColossi); break;
            case siegeStarted: copy.answer(siegeBegun); break;
            case leviathanState: copy.answer(siege); break;
            case ignisState: copy.answer(forge); break;
            case xtState: copy.answer(scrapyard); break;
            case xtHardMode: copy.answer(heartbreak); break;
            case kologarnState: copy.answer(walkway); break;
            case auriayaState: copy.answer(sanctum); break;
            case vezaxState: copy.answer(descent); break;
            case vezaxHard: copy.answer(animusDefeated); break;
            case defeatedKeepers: copy.answer(freedForYogg); break;
            default:
                if (!expedition.asked(copy, e) && !assembly.asked(copy, e) && !keepers.asked(copy, e))
                    inner.asked(copy, e);
                break;
            }
        }

        void on(ref InstanceContext copy, const ref InstanceCondition e)
        {
            switch (e.id)
            {
            case 601: copy.answer(towerMask == fullSiege); break;
            case 602, 10_221, 10_220: copy.answer(heartbreak); break;
            case 603, 10_451, 10_462: copy.answer(animusDefeated); break;
            case 604, 605, 606, 607:
                copy.answer(inner.keepersHelping <= 607 - e.id);
                break;
            case 608: copy.answer(valanyrReforged); break;
            case 10_678: copy.answer(inner.heraldQualified); break;
            default:
                if (!judgeWings(copy, e.id, towerMask, assembly, keepers, inner))
                    feats.judge(copy, e);
                break;
            }
        }

        void on(ref InstanceContext copy, RazorStep step) { expedition.repair(copy, repairs); }
        void on(ref InstanceContext copy, InnerStep step) { inner.updateClock(copy, planetarium); }

        private @property ubyte freedForYogg() const
        {
            const cleared = keepers.cleared; // Hodir, Thorim, Freya, Mimiron in the Keeper wings.
            return cast(ubyte)(((cleared & 4) >> 2) | ((cleared & 1) << 1)
                | ((cleared & 8) >> 1) | ((cleared & 2) << 2));
        }

        private void updateSiege(ref InstanceContext copy)
        {
            const ready = siegeBegun && colossi == bothColossi;
            if (boss && copy.alive(boss))
                copy.unitFlags(boss, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: !ready);
            if (barrier)
                copy.door(barrier, siegeBegun || siege == EncounterState.done);
            if (frontGate)
                copy.door(frontGate, (ready && siege != EncounterState.inProgress) || siege == EncounterState.done);
        }

        private void updateScrapyard(ref InstanceContext copy)
        {
            if (xt && copy.alive(xt))
                copy.unitFlags(xt, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: siege != EncounterState.done);
            if (farGate)
                copy.door(farGate, siege == EncounterState.done && scrapyard != EncounterState.inProgress);
        }

        private void updateWalkway(ref InstanceContext copy)
        {
            if (giant && copy.alive(giant))
                copy.unitFlags(giant, UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc,
                    set: scrapyard != EncounterState.done);
            if (antechamber)
                copy.door(antechamber, scrapyard == EncounterState.done && walkway != EncounterState.inProgress);
            if (bridge)
                copy.door(bridge, walkway != EncounterState.done);
        }

        private void updateArchivum(ref InstanceContext copy)
        {
            if (councilEntrance)
                copy.door(councilEntrance, scrapyard == EncounterState.done && !assembly.engaged);
            if (archivum)
                copy.door(archivum, assembly.defeatedAll);
        }

        private void updateGenerator(ref InstanceContext copy, size_t i)
        {
            if (generator[i])
                copy.door(generator[i], (towerMask & (1u << i)) != 0);
        }
    }

    private mixin template SiegeGuide(uint textId)
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (me.askDungeon(leviathanState) == EncounterState.done)
                return;
            GossipMenu menu;
            menu.add(GossipIcon.chat, "Start the siege.", startSiege);
            me.sendGossip(e.player, textId, menu, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == startSiege)
                me.signalDungeon(startSiege);
        }
    }

    @creature("npc_wrath_ulduar_entrance_brann")
    struct Brann { mixin SiegeGuide!14_369; }

    @creature("npc_wrath_lore_keeper_of_norgannon")
    struct LoreKeeper { mixin SiegeGuide!14_375; }

    @creature("npc_wrath_ulduar_siege_vehicle")
    struct SiegeVehicle
    {
        void on(ref CreatureContext me, const ref SpellClicked e)
        {
            if (!me.askDungeon(siegeStarted))
                me.consume();
        }
    }

    @gameObject("go_wrath_ulduar_teleporter")
    struct Teleporter
    {
        private struct Destination
        {
            uint spell;
            string name;
            Tag required;
            int answer = EncounterState.done;
        }

        private static immutable Destination[] destinations = [
            Destination(expeditionBase, "Expedition Base Camp", Tag.init),
            Destination(formationGrounds, "Formation Grounds", siegeStarted, 1),
            Destination(colossalForge, "Colossal Forge", leviathanState),
            Destination(scrapyardPad, "Scrapyard", leviathanState),
            Destination(antechamberPad, "Antechamber of Ulduar", xtState),
            Destination(shatteredWalkway, "Shattered Walkway", kologarnState),
            Destination(conservatory, "Conservatory of Life", auriayaState),
            Destination(invention, "Spark of Imagination", mimironState),
            Destination(prison, "Prison of Yogg-Saron", vezaxState),
        ];

        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            GossipMenu menu;
            foreach (const ref destination; destinations)
                if (!destination.required || go.askDungeon(destination.required) == destination.answer)
                    menu.add(GossipIcon.chat, destination.name, destination.spell);
            go.sendGossip(e.player, 68, menu);
        }

        void on(ref GameObjectContext go, const ref GossipSelect e)
        {
            foreach (const ref destination; destinations)
                if (e.action == destination.spell
                    && (!destination.required || go.askDungeon(destination.required) == destination.answer))
                {
                    go.consume();
                    go.castSpell(e.player, destination.spell, e.player, triggered: false);
                    return;
                }
        }
    }

    @spell("spell_ulduar_teleporter")
    @spellIds(expeditionBase, formationGrounds, colossalForge, scrapyardPad, antechamberPad, shatteredWalkway,
        conservatory,
        invention, prison)
    struct TeleporterSpell
    {
        void on(ref SpellContext s, const ref CastChecked e)
        {
            if (e.caster.isPlayer && s.inCombat(e.caster))
                s.refuse();
        }
    }
}
