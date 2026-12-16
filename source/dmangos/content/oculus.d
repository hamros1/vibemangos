/// The Oculus escape from Drakos's prison, the drake essences, and the ascent to Eregos.
module dmangos.content.oculus;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package enum uint drakos = 27_654, varos = 27_447, urom = 27_655, eregos = 27_656;
    private enum uint construct = 27_641, cage = 193_995, planarShield = 53_813;
    private enum uint greaterWhelp = 28_276;
    private enum uint[3] keepers = [27_657, 27_658, 27_659];
    private enum uint[3] essences = [37_815, 37_860, 37_859];
    private enum uint[3] drakes = [27_692, 27_756, 27_755];
    private enum uint[3] saddles = [49_346, 49_464, 49_460];
    private enum uint[2] caches = [191_349, 193_603];
    private immutable Location rewards = Location(1015.06f, 1051.09f, 605.62f, 0);
    package enum Tag oculusProgress = tag!"oculus.encounters", constructShield = tag!"oculus.construct_barrier";
    package enum Tag oculusCopy = tag!"oculus.copy";

    immutable SpellRule[] spellRules = [
        SpellRule(49_345, effectChances: [100, 0, 100], summonsWildCreature: true),
        SpellRule(49_461, effectChances: [100, 0, 100], summonsWildCreature: true),
        SpellRule(49_462, effectChances: [100, 0, 100], summonsWildCreature: true),
        SpellRule(saddles[0], explicitTargetEffects: 0b101), SpellRule(saddles[1], explicitTargetEffects: 0b101),
        SpellRule(saddles[2], explicitTargetEffects: 0b101),
    ];

    @instance("wrath_the_oculus")
    struct Oculus
    {
        ubyte defeated;
        @transient EntityRef cloudstrider, mage, guardian;
        @transient EntityRef[] cells;

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            switch (e.creature.entry)
            {
            case varos: cloudstrider = e.creature; break;
            case urom: mage = e.creature; break;
            case eregos: guardian = e.creature; break;
            case greaterWhelp:
                if (defeated & 4)
                    copy.creaturePhase(e.creature, 1);
                return;
            default: return;
            }
            checkAccess(copy);
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            if (e.object.entry != cage)
            {
                if (e.object.entry == caches[copy.difficulty & 1] && !(defeated & 8))
                    copy.despawnObject(e.object);
                return;
            }
            if (defeated & 1)
                copy.despawnObject(e.object);
            else
                cells ~= e.object;
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            switch (e.creature.entry)
            {
            case drakos:
                finish(copy, 0);
                foreach (door; cells)
                    copy.despawnObject(door);
                cells = null;
                break;
            case varos: finish(copy, 1); break;
            case urom:
                finish(copy, 2);
                EntityRef[30] whelps;
                foreach (whelp; whelps[0 .. copy.creaturesNear(rewards, greaterWhelp, 1_000, whelps[])])
                    copy.creaturePhase(whelp, 1);
                break;
            case eregos:
                finish(copy, 3);
                copy.loadCell(rewards);
                copy.respawnObject(caches[copy.difficulty & 1], 608_400);
                break;
            case construct: checkAccess(copy); break;
            default: break;
            }
        }

        private void finish(ref InstanceContext copy, ubyte bit)
        {
            defeated |= cast(ubyte)(1u << bit);
            copy.completeEncounter(bit);
            checkAccess(copy);
        }

        private void checkAccess(ref InstanceContext copy)
        {
            const uint ward = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc;
            if (cloudstrider && copy.alive(cloudstrider))
            {
                const visible = (defeated & 1) != 0;
                if (visible)
                    copy.creaturePhase(cloudstrider, 1);
                const shielded = !visible || !copy.allPlacementsKilled(construct);
                copy.unitFlags(cloudstrider, ward, set: shielded);
                if (shielded && !copy.hasAura(cloudstrider, planarShield))
                    copy.castSpell(cloudstrider, planarShield);
                else if (!shielded)
                    copy.removeAura(cloudstrider, planarShield);
            }
            if (mage)
            {
                if (defeated & 2)
                    copy.creaturePhase(mage, 1);
                copy.unitFlags(mage, ward, set: !(defeated & 2));
            }
            if (guardian)
            {
                if (defeated & 4)
                    copy.creaturePhase(guardian, 1);
                copy.unitFlags(guardian, ward, set: !(defeated & 4));
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == oculusProgress)
                copy.answer(defeated);
            else if (e.id == oculusCopy)
                copy.answer(1);
        }
    }

    @creature("npc_wrath_oculus_essence_keeper")
    struct EssenceKeeper
    {
        import std.algorithm.searching : countUntil;

        private bool hasEssence(ref CreatureContext me, EntityRef player)
        {
            foreach (essence; essences)
                if (me.itemCount(player, essence))
                    return true;
            return false;
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (!(me.askDungeon(oculusProgress) & 1) || hasEssence(me, e.player))
                return;
            const index = keepers[].countUntil(me.self.entry);
            if (index < 0)
                return;
            static immutable string[3] choices = ["Take the Emerald Essence", "Take the Ruby Essence",
                "Take the Amber Essence"];
            GossipMenu menu;
            menu.add(GossipIcon.chat, choices[index], 1);
            me.sendGossip(e.player, 68, menu, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action != 1 || !(me.askDungeon(oculusProgress) & 1) || hasEssence(me, e.player))
                return;
            const index = keepers[].countUntil(me.self.entry);
            if (index >= 0)
                me.giveItem(e.player, essences[index]);
        }
    }

    @creature("npc_wrath_oculus_rider_drake")
    struct OculusDrake
    {
        enum Step : ubyte { board }
        Schedule!Step steps;
        EntityRef rider;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            rider = me.owner;
            if (!rider.isPlayer || !me.askDungeon(oculusCopy) || me.vehicleOf(rider))
            {
                me.despawn(1);
                return;
            }
            me.reactState(Reaction.passive);
            me.flying(on: true);
            me.scriptedCharm(on: true);
            me.castSelf(60_534, triggered: true);
            steps.after(Step.board, 500.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            foreach (i, entry; drakes)
                if (entry == me.self.entry)
                {
                    me.castAs(rider, saddles[i], me.self, triggered: true);
                    if (me.vehicleOf(rider) != me.self)
                        me.despawn(1_000);
                    return;
                }
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (!e.boarded && e.player == rider)
                me.despawn(5_000);
        }
    }
}
