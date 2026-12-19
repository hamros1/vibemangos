/// The Temple of Ahn'Qiraj's instance script, mixed into its encounter module.
module dmangos.content.templeofahnqiraj_instance;

package mixin template TempleInstance()
{
    /// What the copy remembers: its encounters (saved in `instance.data`).
    @instance("instance_temple_of_ahnqiraj")
    struct TempleOfAhnQiraj
    {
        enum int[6] emperorsIntro = [-1_531_013, -1_531_014, -1_531_015, -1_531_016, -1_531_017, -1_531_018];
        enum uint emoteEyeIntro = 11_700;

        EncounterState[Aq40Encounter.max + 1] encounters;

        @transient EntityRef veklor, veknilash, mastersEye, sartura, cthun, eye, skeram;
        @transient EntityRef[3] trio;
        @transient EntityRef[3] doors; /// Skeram's gate, the Twins' doors in and out
        @transient ubyte trioDeaths, introStep;

        enum Step : ubyte { intro, whisper }
        Schedule!Step steps;

        // Appended to keep earlier lockout saves readable.
        @appended EntityRef[] cthunAdds; /// the tentacles living in C'Thun's fight under way (saved with it)
        @AppendedSince(2) EntityRef[] trioBrood; /// Yauj's brood living in the trio's fight under way (saved with it)
        @transient bool recoveringCthun, respawnEye;
        /// The Bug Trio devoured in their fight a worker's crash resumed (a bit for each of `trio`): they stay away.
        @transient ubyte trioDevoured;
        @transient bool recoveringTrio, recoveringTwins, recoveringOuro, wakeOuroSpawner;
        @transient EntityRef ouro, ouroSpawner;

        private static immutable uint[3] doorEntries = [goSkeramGate, goTwinsEnterDoor, goTwinsExitDoor];

        private bool doorOpen(size_t i) const
        {
            final switch (i)
            {
            case 0:
                return encounters[Aq40Encounter.skeram] == EncounterState.done;
            case 1:
                return encounters[Aq40Encounter.huhuran] == EncounterState.done
                    && encounters[Aq40Encounter.twins] != EncounterState.inProgress;
            case 2:
                return encounters[Aq40Encounter.twins] == EncounterState.done;
            }
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            switch (e.creature.entry)
            {
            case npcVeklor, npcVeknilash:
                (e.creature.entry == npcVeklor ? veklor : veknilash) = e.creature;
                if (twinsActive && copy.alive(e.creature)) // a clean handoff: he stays in the checkpoint
                    copy.checkpointCreature(e.creature);
                break;
            case npcOuro:
                if (!e.summoned)
                    break;
                ouro = e.creature;
                if (ouroActive && copy.alive(ouro))
                    copy.checkpointCreature(ouro);
                break;
            case npcOuroSpawner:
                ouroSpawner = e.creature;
                if (wakeOuroSpawner)
                    copy.signal(ouroSpawner, Aq40Signal.ouroGone); // no Ouro of a fight lost: his sand wakes again
                break;
            case npcMastersEye:
                mastersEye = e.creature;
                break;
            case npcSartura:
                sartura = e.creature;
                break;
            case npcCthun:
                if (e.summoned)
                    break;
                cthun = e.creature;
                if (!steps.pending(Step.whisper))
                    steps.after(Step.whisper, 90.seconds);
                if (cthunActive) // a clean handoff brings him in without a signal: he stays in the checkpoint
                    copy.checkpointCreature(cthun);
                break;
            case npcEyeOfCthun:
                if (e.summoned)
                    break;
                eye = e.creature;
                if (cthunActive)
                    copy.checkpointCreature(eye);
                break;
            case npcClawTentacle, npcEyeTentacle, npcGiantClawTentacle, npcGiantEyeTentacle, npcFleshTentacle:
                import std.algorithm.searching : canFind;

                if (e.summoned && cthunActive && !cthunAdds.canFind(e.creature))
                {
                    cthunAdds ~= e.creature;
                    copy.checkpointCreature(e.creature);
                }
                break;
            case npcSkeram:
                if (!skeram)
                    skeram = e.creature;
                break;
            case npcKri, npcYauj, npcVem:
                if (!e.summoned)
                    royalLoaded(copy, e.creature);
                break;
            case npcYaujBrood:
                import std.algorithm.searching : canFind;

                // Yauj's brood, come at her death, fights until slain: kept with the trio's fight, as the tentacles
                // with C'Thun's (and once only, as the checkpoint brings them back).
                if (e.summoned && trioActive && !trioBrood.canFind(e.creature))
                {
                    trioBrood ~= e.creature;
                    copy.checkpointCreature(e.creature);
                }
                break;
            default:
                break;
            }
        }

        // The Bug Trio --------------------------------------------------------------------------------------------------

        private static immutable uint[3] royalEntries = [npcKri, npcYauj, npcVem];

        private bool trioActive() const
        {
            return encounters[Aq40Encounter.bugTrio] == EncounterState.inProgress;
        }

        /**
         * One of the Bug Trio came into the copy. One devoured is not dead (it went), and its cell brings it back when it
         * loads again: in a fight a worker's crash resumed, or after the trio's end, it goes again at once.
         */
        private void royalLoaded(ref InstanceContext copy, EntityRef royal)
        {
            foreach (i, entry; royalEntries)
            {
                if (royal.entry != entry)
                    continue;
                trio[i] = royal;
                const away = (trioActive && (trioDevoured & (1 << i)))
                    || (encounters[Aq40Encounter.bugTrio] == EncounterState.done && !copy.killed(royal));
                if (away)
                    copy.despawn(royal);
                else if (trioActive && copy.alive(royal)) // a clean handoff: it stays in the checkpoint
                    copy.checkpointCreature(royal);
            }
        }

        /**
         * The Bug Trio's encounter in `state`. While it is under way those of them living are saved with the copy, so that
         * a worker's crash resumes the fight with the same ones (`Restored`): those devoured are not, and stay away. The
         * fight's count of the fallen starts from those away already, so that the last one standing still dies; after a
         * wipe those devoured come back for the next try.
         */
        private void setTrio(ref InstanceContext copy, EncounterState state, EntityRef from = EntityRef.init)
        {
            const was = encounters[Aq40Encounter.bugTrio];
            if (was == EncounterState.inProgress && state == was && from.isCreature && copy.alive(from))
                return copy.checkpointCreature(from); // another of them joins: saved again, with its timers now
            if (was == state || was == EncounterState.done)
                return;
            encounters[Aq40Encounter.bugTrio] = state;
            if (state == EncounterState.inProgress)
            {
                trioDeaths = 0;
                foreach (royal; trio)
                    if (royal && !copy.alive(royal))
                        ++trioDeaths;
                    else if (royal)
                        copy.checkpointCreature(royal);
            }
            else
            {
                recoveringTrio = false;
                trioDevoured = 0;
                foreach (royal; trio)
                    if (royal)
                    {
                        copy.releaseCheckpointActor(royal);
                        if (state == EncounterState.failed && !copy.alive(royal))
                            copy.respawnCreature(royal);
                    }
                foreach (brood; trioBrood) // the fight over, its brood goes with it
                {
                    copy.releaseCheckpointActor(brood);
                    if (copy.alive(brood))
                        copy.despawn(brood);
                }
                trioBrood = null;
            }
        }

        /// One of the three fell, devoured: the others are told (the second to fall is devoured too), and it is not saved.
        private void royalDevoured(ref InstanceContext copy, EntityRef royal)
        {
            ++trioDeaths;
            foreach (i, t; trio)
                if (t == royal)
                    trioDevoured |= 1 << i;
            copy.releaseCheckpointActor(royal);
            foreach (t; trio)
                if (t && t != royal && copy.alive(t))
                    copy.signal(t, Aq40Signal.royalDown, trioDeaths);
        }

        /// Reconcile the last royal's recorded death, or resume the fight with the royals saved alive.
        private void restoreTrio(ref InstanceContext copy)
        {
            if (!trioActive)
                return;
            foreach (entry; royalEntries)
                if (copy.entryKilled(entry))
                    return setTrio(copy, EncounterState.done); // the death landed before the encounter's save
            trioDevoured = 0;
            trioDeaths = 0;
            foreach (i, entry; royalEntries)
                if (!copy.hasSavedCreature(entry))
                {
                    trioDevoured |= 1 << i;
                    ++trioDeaths;
                }
            if (trioDeaths < royalEntries.length)
            {
                import std.algorithm.mutation : remove;

                recoveringTrio = true;
                trioBrood = trioBrood.remove!(brood => !copy.hasSavedCreature(brood)); // those the checkpoint kept
                copy.waitForPlayer();
                return;
            }
            trioDevoured = 0;
            trioDeaths = 0;
            trioBrood = null;
            encounters[Aq40Encounter.bugTrio] = EncounterState.failed;
            copy.checkpoint();
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            foreach (i, entry; doorEntries)
                if (e.object.entry == entry)
                {
                    doors[i] = e.object;
                    copy.door(e.object, doorOpen(i));
                }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id <= Aq40Encounter.max)
                copy.answer(encounters[e.id]);
        }

        /// C'Thun's Check Reset found nobody left to fight (`event_cthun_reset`): his encounter has failed.
        void on(ref InstanceContext copy, const ref EventHappened e)
        {
            if (e.event != cthunResetEvent)
                return;
            copy.consume();
            if (cthunActive)
                setCthun(copy, EncounterState.failed);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == triggerTwinEmperors + 1000)
            {
                if (encounters[Aq40Encounter.twinsIntro] == EncounterState.notStarted)
                {
                    encounters[Aq40Encounter.twinsIntro] = EncounterState.inProgress;
                    introStep = 0;
                    steps.after(Step.intro, 0.msecs);
                }
                return;
            }
            if (e.id == triggerSartura + 1000)
            {
                const s = encounters[Aq40Encounter.sartura];
                if ((s == EncounterState.notStarted || s == EncounterState.failed) && sartura)
                    copy.zoneCombat(sartura);
                return;
            }
            if (e.id == Aq40Signal.saveCthun)
            {
                if (cthunActive && copy.alive(e.from))
                    copy.checkpointCreature(e.from);
                return;
            }
            if (e.id == Aq40Signal.saveOuro)
            {
                if (ouroActive && copy.alive(e.from))
                {
                    ouro = e.from;
                    copy.checkpointCreature(e.from);
                }
                return;
            }
            if (e.id == Aq40Signal.leftStomach)
            {
                if (cthunActive)
                    copy.checkpoint(); // where they came out, with the fight
                return;
            }
            if (e.id == Aq40Encounter.cthun)
            {
                if (e.from.isCreature && e.from.entry == npcCthun)
                    cthun = e.from;
                else if (e.from.isCreature && e.from.entry == npcEyeOfCthun)
                    eye = e.from;
                return setCthun(copy, cast(EncounterState) e.value);
            }
            if (e.id > Aq40Encounter.max)
                return;
            const which = cast(Aq40Encounter) e.id;
            const state = cast(EncounterState) e.value;
            if (which == Aq40Encounter.bugTrio)
            {
                if (state == EncounterState.special)
                    royalDevoured(copy, e.from);
                else if (state != EncounterState.done) // the instance's death event completes the trio
                    setTrio(copy, state, e.from);
                return;
            }
            if (which == Aq40Encounter.twins)
                return setTwins(copy, state, e.from);
            if (which == Aq40Encounter.ouro)
                return setOuro(copy, state, e.from);
            encounters[which] = state;
            updateDoors(copy);
        }

        private void updateDoors(ref InstanceContext copy)
        {
            foreach (i, d; doors)
                if (d)
                    copy.door(d, doorOpen(i));
        }

        // The Twin Emperors and Ouro --------------------------------------------------------------------------------

        private bool twinsActive() const
        {
            return encounters[Aq40Encounter.twins] == EncounterState.inProgress;
        }

        private bool ouroActive() const
        {
            return encounters[Aq40Encounter.ouro] == EncounterState.inProgress;
        }

        /**
         * The Twin Emperors' encounter in `state`. While it is under way both are saved with the copy, so that a worker's
         * crash resumes their fight, the door in shut (`Restored`), even one that came before the first blow, which no
         * snapshot of a hurt creature holds.
         */
        private void setTwins(ref InstanceContext copy, EncounterState state, EntityRef from = EntityRef.init)
        {
            if (twinsActive && state == EncounterState.inProgress && from.isCreature && copy.alive(from))
                return copy.checkpointCreature(from); // his brother joins: saved again, with his timers now
            if (encounters[Aq40Encounter.twins] == state || encounters[Aq40Encounter.twins] == EncounterState.done)
                return;
            encounters[Aq40Encounter.twins] = state;
            foreach (twin; [veklor, veknilash])
                if (twin && twinsActive && copy.alive(twin))
                    copy.checkpointCreature(twin);
                else if (twin && !twinsActive)
                    copy.releaseCheckpointActor(twin);
            if (!twinsActive)
                recoveringTwins = false;
            updateDoors(copy);
        }

        /**
         * Ouro's encounter in `state` (`from`: Ouro, when he tells it). He is a summon: while his fight is under way he is
         * saved with the copy, so that a worker's crash resumes it with him (`Restored`); a fight lost without him wakes
         * his sand again.
         */
        private void setOuro(ref InstanceContext copy, EncounterState state, EntityRef from)
        {
            if (from.isCreature && from.entry == npcOuro)
                ouro = from;
            const was = encounters[Aq40Encounter.ouro];
            if (was == state || was == EncounterState.done)
                return;
            encounters[Aq40Encounter.ouro] = state;
            if (ouroActive)
            {
                wakeOuroSpawner = false;
                if (ouro && copy.alive(ouro))
                    copy.checkpointCreature(ouro);
            }
            else
            {
                recoveringOuro = false;
                if (ouro)
                    copy.releaseCheckpointActor(ouro);
            }
        }

        /// The copy came back from its save: the Twins' and Ouro's fights under way resume from the checkpoint when a
        /// player comes back; one saved without them (an older save, a crash before the checkpoint) has failed.
        private void restoreTwinsAndOuro(ref InstanceContext copy)
        {
            if (twinsActive)
            {
                if (copy.entryKilled(npcVeklor) && copy.entryKilled(npcVeknilash))
                    encounters[Aq40Encounter.twins] = EncounterState.done; // their deaths landed, the save after did not
                else if (copy.hasSavedCreature(npcVeklor) || copy.hasSavedCreature(npcVeknilash))
                {
                    recoveringTwins = true;
                    copy.waitForPlayer();
                }
                else
                    encounters[Aq40Encounter.twins] = EncounterState.failed; // the door in opens as it loads
                copy.checkpoint();
            }
            if (ouroActive && copy.hasSavedCreature(npcOuro))
            {
                recoveringOuro = true;
                copy.waitForPlayer();
                return;
            }
            if (ouroActive)
                encounters[Aq40Encounter.ouro] = EncounterState.failed;
            // No Ouro: his sand, if a snapshot of it from his coming brought it back still, wakes again.
            wakeOuroSpawner = encounters[Aq40Encounter.ouro] != EncounterState.done;
        }

        /// A creature of the copy gave up its fight, or a checkpoint could not bring it back: its encounter has failed.
        void on(ref InstanceContext copy, const ref CreatureEvaded e)
        {
            switch (e.creature.entry)
            {
            case npcKri, npcYauj, npcVem:
                if (trioActive)
                    setTrio(copy, EncounterState.failed);
                break;
            case npcVeklor, npcVeknilash:
                if (twinsActive)
                    setTwins(copy, EncounterState.failed);
                break;
            case npcOuro:
                if (ouroActive)
                {
                    setOuro(copy, EncounterState.failed, e.creature);
                    if (ouroSpawner)
                        copy.signal(ouroSpawner, Aq40Signal.ouroGone);
                }
                break;
            default:
                break;
            }
        }

        private bool cthunActive() const
        {
            return encounters[Aq40Encounter.cthun] == EncounterState.inProgress;
        }

        /**
         * C'Thun's encounter in `state`. While it is under way the Eye, C'Thun and their living tentacles are saved
         * with the copy (a worker's crash resumes the fight, `Restored`); otherwise they are not, the tentacles go, and
         * a wipe after the Eye died brings the Eye back for the next pull.
         */
        private void setCthun(ref InstanceContext copy, EncounterState state)
        {
            if (encounters[Aq40Encounter.cthun] == EncounterState.done)
                return;
            encounters[Aq40Encounter.cthun] = state;
            if (cthunActive)
            {
                if (eye && copy.alive(eye))
                    copy.checkpointCreature(eye);
                if (cthun && copy.alive(cthun))
                    copy.checkpointCreature(cthun);
            }
            else
            {
                foreach (actor; [eye, cthun])
                    if (actor)
                        copy.releaseCheckpointActor(actor);
                foreach (add; cthunAdds)
                {
                    copy.releaseCheckpointActor(add);
                    if (copy.alive(add))
                        copy.despawn(add);
                }
                cthunAdds = null;
                if (state == EncounterState.failed && copy.entryKilled(npcEyeOfCthun) && !copy.entryKilled(npcCthun))
                    copy.respawnKilled(npcEyeOfCthun); // the next pull starts with the Eye
            }
            copy.checkpoint();
        }

        /// The copy came back from its save: C'Thun's fight under way resumes from its checkpoint when a player comes
        /// back; a fight saved without it fails, and an Eye slain in a fight that is over comes back.
        void on(ref InstanceContext copy, const ref Restored e)
        {
            import std.algorithm.mutation : remove;

            restoreTrio(copy);
            restoreTwinsAndOuro(copy);
            const state = encounters[Aq40Encounter.cthun];
            if (state == EncounterState.done)
                return;
            if (copy.entryKilled(npcCthun))
                return setCthun(copy, EncounterState.done);
            if (state == EncounterState.inProgress
                    && (copy.hasSavedCreature(npcCthun) || copy.hasSavedCreature(npcEyeOfCthun)))
            {
                recoveringCthun = true;
                cthunAdds = cthunAdds.remove!(add => !copy.hasSavedCreature(add));
                copy.waitForPlayer();
                return;
            }
            if (state == EncounterState.inProgress)
            {
                encounters[Aq40Encounter.cthun] = EncounterState.failed; // older saves kept no fight to resume
                cthunAdds = null;
                copy.checkpoint();
            }
            if (copy.entryKilled(npcEyeOfCthun))
            {
                respawnEye = true; // once the copy is loaded
                copy.waitForPlayer();
            }
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            // Back in a fight a crash resumed (the trio's, the Twins', Ouro's), each player joins it again.
            EntityRef[] resumed;
            if (recoveringTrio && trioActive)
                resumed ~= trio[];
            if (recoveringTwins && twinsActive)
                resumed ~= [veklor, veknilash];
            if (recoveringOuro && ouroActive)
                resumed ~= ouro;
            foreach (actor; resumed)
                if (actor && copy.alive(actor))
                    copy.zoneCombat(actor);
            if (respawnEye)
            {
                respawnEye = false;
                if (!cthunActive && encounters[Aq40Encounter.cthun] != EncounterState.done
                        && copy.entryKilled(npcEyeOfCthun))
                {
                    copy.respawnKilled(npcEyeOfCthun);
                    copy.checkpoint();
                }
            }
            if (!cthunActive)
                return;
            if (recoveringCthun)
            {
                recoveringCthun = false;
                if (eye && copy.alive(eye) && !copy.alive(copy.victimOf(eye)))
                    copy.zoneCombat(eye);
                foreach (add; cthunAdds)
                    if (add.entry != npcFleshTentacle && copy.alive(add) && !copy.alive(copy.victimOf(add)))
                        copy.attack(add, e.player);
                if (cthun && copy.alive(cthun))
                    copy.signal(cthun, Aq40Signal.resumeCthun);
            }
            if (cthun && copy.alive(cthun))
            {
                // Back in the stomach: C'Thun's acid finds them again (or, risen no more, he puts them out).
                Location at;
                if (copy.locationOf(e.player, at) && Cthun.insideStomach(at))
                    copy.signal(cthun, Aq40Signal.stomachPlayer, cast(int) e.player.guid);
            }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            import std.algorithm.mutation : remove;
            import std.algorithm.searching : canFind, countUntil;

            if (!e.summoned && e.creature.entry == npcCthun)
                return setCthun(copy, EncounterState.done);
            if (!e.summoned && trioActive && royalEntries[].canFind(e.creature.entry))
            {
                // The corpse, its loot and its respawn have already been queued by the deaths phase.
                setTrio(copy, EncounterState.done);
                copy.signal(e.creature, Aq40Signal.royalDeathGift);
                return;
            }
            // A brood slain is no longer kept.
            if (const index = trioBrood.countUntil(e.creature) + 1)
            {
                trioBrood = trioBrood.remove(index - 1);
                copy.releaseCheckpointActor(e.creature);
                return;
            }
            if (!e.summoned && e.creature.entry == npcEyeOfCthun)
            {
                copy.releaseCheckpointActor(e.creature);
                return;
            }
            const index = cthunAdds.countUntil(e.creature);
            if (index < 0)
                return;
            cthunAdds = cthunAdds.remove(index);
            copy.releaseCheckpointActor(e.creature);
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.intro:
                // The Master's Eye looks on; the emperors rise and speak.
                uint next;
                if (introStep == 0)
                {
                    if (mastersEye)
                        copy.despawn(mastersEye, 6000);
                    next = 2000;
                }
                else if (introStep == 1)
                    next = 6000;
                else if (introStep - 2 < emperorsIntro.length)
                {
                    const i = introStep - 2;
                    const speaker = i % 2 == 0 ? veklor : veknilash;
                    if (speaker)
                        copy.say(speaker, emperorsIntro[i]);
                    static immutable uint[6] gaps = [6000, 8000, 3000, 3000, 1000, 0];
                    next = gaps[i];
                    if (i == emperorsIntro.length - 1)
                        encounters[Aq40Encounter.twinsIntro] = EncounterState.done;
                }
                ++introStep;
                if (next)
                    steps.after(Step.intro, next.msecs);
                break;
            case Step.whisper:
                // C'Thun whispers to someone in the temple, while he is not fought.
                const c = encounters[Aq40Encounter.cthun];
                if (cthun && c != EncounterState.inProgress && c != EncounterState.done)
                {
                    EntityRef[40] players;
                    const n = copy.players(players[]);
                    if (n)
                        copy.say(cthun, -1_531_033 - cast(int) copy.random(8), players[copy.random(cast(uint) n)]);
                }
                steps.after(Step.whisper, (90_000 + copy.random(210_000)).msecs);
                break;
            }
        }
    }
}
