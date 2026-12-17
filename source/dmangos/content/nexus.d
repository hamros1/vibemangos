/// The Nexus commanders, each guardian's containment sphere, and Keristrasza's release.
module dmangos.content.nexus;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint telestra = 26_731, anomalus = 26_763, ormorok = 26_794, keristrasza = 26_723;
    private enum uint stoutbeard = 26_796, kolurg = 26_798, prison = 47_854;
    private enum uint[3] spheres = [188_526, 188_527, 188_528];
    package enum Tag openSphere = tag!"nexus.open_sphere";
    package enum Tag guardianState = tag!"nexus.guardians", usedSpheres = tag!"nexus.used_spheres";

    @instance("wrath_the_nexus")
    struct Nexus
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        ubyte guards, activated;
        bool commanderChosen, chooseKolurg;
        @transient EntityRef frozenDragon, commander;
        @transient EntityRef[3] orbs;

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (copy.difficulty && !commanderChosen)
            {
                commanderChosen = true;
                chooseKolurg = !copy.horde(e.player);
                chooseCommander(copy);
            }
        }

        private void chooseCommander(ref InstanceContext copy)
        {
            if (commander && commanderChosen && chooseKolurg && commander.entry == stoutbeard)
                copy.changeEntry(commander, kolurg);
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == keristrasza)
            {
                frozenDragon = e.creature;
                releaseIfReady(copy);
            }
            else if (e.creature.entry == stoutbeard || e.creature.entry == kolurg)
            {
                commander = e.creature;
                chooseCommander(copy);
            }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            foreach (i, entry; spheres)
                if (e.object.entry == entry)
                {
                    orbs[i] = e.object;
                    updateSphere(copy, i);
                    return;
                }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            const heroic = copy.difficulty != 0;
            switch (e.creature.entry)
            {
            case stoutbeard, kolurg:
                if (heroic)
                    copy.completeEncounter(0);
                break;
            case telestra: guardDied(copy, 0, heroic); break;
            case anomalus: guardDied(copy, 1, heroic); break;
            case ormorok: guardDied(copy, 2, heroic); break;
            case keristrasza:
                copy.completeEncounter(heroic ? 4 : 3);
                copy.bindPlayers();
                break;
            default: break;
            }
        }

        private void guardDied(ref InstanceContext copy, ubyte index, bool heroic)
        {
            guards |= cast(ubyte)(1u << index);
            copy.completeEncounter(cast(ubyte)(index + heroic));
            updateSphere(copy, index);
        }

        private void updateSphere(ref InstanceContext copy, size_t index)
        {
            if (orbs[index])
            {
                const bit = 1u << index;
                const open = (guards & bit) && !(activated & bit);
                copy.objectFlags(orbs[index], open ? 0 : ObjectFlag.noInteract, open ? ObjectFlag.noInteract : 0);
            }
        }

        private void releaseIfReady(ref InstanceContext copy)
        {
            if (!frozenDragon)
                return;
            const imprisoned = activated != 7;
            copy.unitFlags(frozenDragon, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: imprisoned);
            if (imprisoned)
                copy.castSpell(frozenDragon, prison);
            else
            {
                copy.removeAura(frozenDragon, prison);
                copy.signal(frozenDragon, openSphere);
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id != openSphere)
                return;
            foreach (i, orb; orbs)
                if (e.from == orb && (guards & (1u << i)))
                {
                    activated |= cast(ubyte)(1u << i);
                    updateSphere(copy, i);
                    releaseIfReady(copy);
                    return;
                }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == guardianState)
                copy.answer(guards);
            else if (e.id == usedSpheres)
                copy.answer(activated);
        }
    }

    @gameObject("go_wrath_nexus_containment_sphere")
    struct ContainmentSphere
    {
        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            me.signalDungeon(openSphere);
        }
    }

    immutable VoiceRule[] voiceRules = [
        VoiceRule(stoutbeard, aggro: [29_627], kill: [29_628], death: [29_629]),
        VoiceRule(kolurg, aggro: [29_622], kill: [29_623], death: [29_624]),
    ];

    @creature("npc_wrath_nexus_frozen_commander")
    struct Commander
    {
        enum Step : ubyte { charge, fear, whirlwind, shout }
        Schedule!Step steps;
        bool frozen = true;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(47_543, triggered: true);
        }

        void on(ref CreatureContext me, const ref UnitInSight e)
        {
            if (!frozen || !e.unit.isPlayer || !me.alive(e.unit) || me.distanceTo(e.unit) >= 21)
                return;
            frozen = false;
            me.removeAura(me.self, 47_543);
            me.setFaction(Faction.hostile);
            me.reactState(Reaction.aggressive);
            me.attack(e.unit);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.charge, 5.seconds, 12.seconds);
            steps.every(Step.fear, 14.seconds, 27.seconds);
            steps.every(Step.whirlwind, 11.seconds, 22.seconds);
            steps.every(Step.shout, 1.seconds, 32.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.charge:
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(60_067, target);
                break;
            case Step.fear: me.castSelf(19_134); break;
            case Step.whirlwind: me.castSelf(38_618); break;
            case Step.shout: me.castSelf(31_403, triggered: true); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            frozen = true;
            steps.clear();
            me.reactState(Reaction.passive);
            me.castSelf(47_543, triggered: true);
        }
    }
}
