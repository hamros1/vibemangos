/// The weekly quests of Icecrown Citadel: Darnavan's rescue, the blight residues, Minchar's execution and the Life
/// Crystals that preserve Sindragosa's essence.
module dmangos.content.icecrownweeklies;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between;

static if (isWotlk)
{
    import dmangos.content.icecrown : raidMode;

    package enum Tag crimsonHallReached = tag!"icecrown.crimson_hall_reached";
    package enum Tag essencePreserved = tag!"icecrown.essence_preserved", infused = tag!"icecrown.life_infused";
    private enum Tag harvestChoice = tag!"icecrown.harvest_specimens", setFree = tag!"icecrown.darnavan_set_free";
    package enum uint festergutResidue = 72_144, rotfaceResidue = 72_145;
    private enum uint harvest = 72_155, harvest25 = 72_162;
    private enum uint residueQuest10 = 24_873, residueQuest25 = 24_878, adriannaText = 15_340;
    private enum uint rescueQuest10 = 24_869, rescueQuest25 = 24_875;
    private enum uint darnavan10 = 38_472, darnavan25 = 38_485, rescueCredit10 = 39_091, rescueCredit25 = 39_092;
    private enum uint minchar10 = 38_558, mincharCredit25 = 39_123;
    private enum uint executionShown = 4903, executionMinutes = 4904; // WorldStateUI.dbc: "Time Until Execution"
    package enum uint lifeInfusion = 72_465, preservation = 72_466;
    /// `world_condition` asks it for the loot of Sindragosa's Essence.
    package enum uint essenceCondition = 6_310_001;

    /// Every living player within `range` of `me` gets `spell` from themselves.
    package void leaveResidue(ref CreatureContext me, uint spell)
    {
        EntityRef[25] raid;
        foreach (player; raid[0 .. me.playersNear(150, raid[])])
            me.castAs(player, spell, player, triggered: true);
    }

    @creature("npc_wrath_alchemist_adrianna")
    struct Adrianna
    {
        private static bool infected(ref CreatureContext me, EntityRef player)
        {
            return me.hasAura(player, festergutResidue) && me.hasAura(player, rotfaceResidue);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            if (me.casting || !infected(me, e.player))
                return;
            GossipMenu menu;
            menu.add(GossipIcon.chat, "Go ahead. Harvest your specimens.", harvestChoice); // broadcast_text 38391
            me.sendGossip(e.player, adriannaText, menu, withQuests: true);
            me.consume();
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action != harvestChoice)
                return;
            me.closeGossip(e.player);
            if (!me.casting && infected(me, e.player))
                me.castSelf(harvest);
        }

        // The spell names its quest by raid size and reaches every player: only those with both blights may finish it.
        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell != harvest && e.spell != harvest25)
                return;
            const quest = me.askDungeon(raidMode) & 1 ? residueQuest25 : residueQuest10;
            EntityRef[25] raid;
            foreach (player; raid[0 .. me.playersNear(60, raid[])])
                if (infected(me, player))
                {
                    me.removeAura(player, festergutResidue);
                    me.removeAura(player, rotfaceResidue);
                    me.questEvent(player, quest);
                }
        }
    }

    @spell("spell_icecrown_harvest_blight_specimen")
    @spellIds(harvest, harvest25)
    struct HarvestSpecimen
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!s.hasAura(e.target, festergutResidue) || !s.hasAura(e.target, rotfaceResidue))
                s.exclude();
        }
    }

    /// Deathwhisper's part of Deprogramming: the missing agent fights at her side, and lives or does not.
    package struct Deprogramming
    {
        private EntityRef agent;

        /// He joins her if anyone came to bring him home.
        void begin(ref CreatureContext lady, EntityRef enemy)
        {
            const large = (lady.askDungeon(raidMode) & 1) != 0;
            EntityRef[25] raid;
            bool wanted;
            foreach (player; raid[0 .. lady.playersNear(120, raid[])])
                wanted |= lady.questStatus(player, rescueQuest10) == QuestProgress.incomplete
                    || lady.questStatus(player, rescueQuest25) == QuestProgress.incomplete;
            if (!wanted)
                return;
            Location at = lady.location;
            at.x += 10; // between her dais and the door
            agent = lady.summon(large ? darnavan25 : darnavan10, at, 0, enemy);
        }

        /// The raid lost, or she left the fight.
        void end(ref CreatureContext lady)
        {
            if (agent)
                lady.despawn(agent);
            agent = EntityRef.init;
        }

        /// She is dead, and her hold on him with her.
        void finish(ref CreatureContext lady)
        {
            if (agent && lady.alive(agent))
            {
                const credit = lady.entryOf(agent) == darnavan25 ? rescueCredit25 : rescueCredit10;
                EntityRef[25] raid;
                foreach (player; raid[0 .. lady.playersNear(150, raid[])])
                    lady.killCredit(player, credit);
                lady.signal(agent, setFree);
            }
            agent = EntityRef.init;
        }
    }

    @creature("npc_wrath_darnavan")
    struct Darnavan
    {
        enum Step : ubyte { storm, shout, mortal, shatter, sunder, charge }
        private enum uint storm = 65_947, shout = 65_930, mortal = 65_926, shatter = 65_940, sunder = 65_936,
            charge = 65_927;
        private enum uint friendlyFaction = 35;
        Schedule!Step steps;
        bool released;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (released)
                return;
            me.sayText(38_516);
            steps.after(Step.charge, 1.seconds);
            steps.after(Step.sunder, 5.seconds);
            steps.after(Step.storm, 10.seconds);
            steps.after(Step.shout, 20.seconds);
            steps.after(Step.mortal, 25.seconds);
            steps.after(Step.shatter, 28.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.hasAura(me.self, storm) || me.casting)
            {
                steps.after(step, 1.seconds);
                return;
            }
            final switch (step)
            {
            case Step.storm: me.castSelf(storm); steps.after(step, between(me, 90_000, 100_000)); break;
            case Step.shout: me.castSpell(shout, me.victim); steps.after(step, between(me, 90_000, 120_000)); break;
            case Step.mortal: me.castSpell(mortal, me.victim); steps.after(step, between(me, 15_000, 30_000)); break;
            case Step.shatter: me.castSpell(shatter, me.victim); steps.after(step, between(me, 30_000, 40_000)); break;
            case Step.sunder: me.castSpell(sunder, me.victim); steps.after(step, between(me, 3000, 8000)); break;
            case Step.charge:
                if (me.victim && !me.inMeleeReach(me.victim))
                    me.castSpell(charge, me.victim);
                steps.after(step, 5.seconds);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != setFree)
                return;
            released = true;
            steps.clear();
            me.interrupt();
            me.removeAura(me.self, storm);
            me.reactState(Reaction.passive);
            me.setFaction(friendlyFaction);
            me.evade();
            me.sayText(38_512);
            me.despawn(20_000);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @areaTrigger("icecrown_crimson_hall_reached")
    struct CrimsonHallReached
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e) { at.signalDungeon(crimsonHallReached); }
    }

    package enum ExecutionStep : ubyte { minute }

    /// Blood Quickening: Minchar lives for half an hour after the raid reaches the Crimson Hall.
    package struct BloodQuickening
    {
        private ubyte minutes;
        private bool begun;

        void begin(ref InstanceContext copy, ref Schedule!ExecutionStep steps)
        {
            if (begun)
                return;
            begun = true;
            minutes = 30;
            copy.worldState(executionMinutes, minutes);
            copy.worldState(executionShown, 1);
            steps.every(ExecutionStep.minute, 60.seconds);
        }

        void pass(ref InstanceContext copy, ref Schedule!ExecutionStep steps)
        {
            copy.worldState(executionMinutes, --minutes);
            if (!minutes)
                close(copy, steps);
        }

        /// The Blood-Queen died: in time, or too late.
        void queenDied(ref InstanceContext copy, ref Schedule!ExecutionStep steps)
        {
            if (minutes)
                copy.killCreditAll(copy.difficulty & 1 ? mincharCredit25 : minchar10);
            begun = true;
            minutes = 0;
            close(copy, steps);
        }

        private void close(ref InstanceContext copy, ref Schedule!ExecutionStep steps)
        {
            steps.clear();
            copy.worldState(executionShown, 0);
        }
    }

    /// Sindragosa has taken `infusions` Life Infusions: enough of them at once preserve her spirit.
    package void countInfusions(ref CreatureContext dragon, int infusions)
    {
        // From memory of the encounter, not in the client data.
        enum needed10 = 30, needed25 = 75;
        if (infusions < (dragon.askDungeon(raidMode) & 1 ? needed25 : needed10))
            return;
        dragon.sayText(38_550);
        dragon.castSelf(preservation, triggered: true);
        dragon.removeAura(dragon.self, lifeInfusion);
        dragon.signalDungeon(essencePreserved);
    }

    /// Respite for a Tormented Soul: enough Life Infusions at once and Sindragosa's spirit outlasts her body.
    @spell("spell_icecrown_life_infusion")
    @spellIds(lifeInfusion)
    struct LifeInfusion
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            enum uint sindragosa = 36_853;
            if (e.effect == 0 && e.target.entry == sindragosa)
                s.signal(e.target, infused, s.auraStacks(e.target, lifeInfusion));
        }
    }
}
