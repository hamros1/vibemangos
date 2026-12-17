/// The Drak'Tharon encounters and Novos's four ritual crystals.
module dmangos.content.draktharonkeep;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint trollgore = 26_630, novos = 26_631, prophet = 26_632, dred = 27_483;
    package enum Tag shieldRaised = tag!"draktharon.ritual_shield", breakCrystal = tag!"draktharon.break_crystal";
    package enum Tag crystalsLeft = tag!"draktharon.crystals_left";
    private enum uint firstCrystal = 189_299, crystalFocus = 26_712;
    private enum uint crystalBeam = 52_106, tharonjaCredit = 61_863;
    private enum Tag beam = tag!"draktharon.set_crystal_beam";
    private immutable Location[4] corners = [Location(-392.42, -724.86, 29.42, 0),
        Location(-365.28, -751.09, 29.42, 0), Location(-365.41, -724.86, 29.42, 0),
        Location(-392.29, -751.09, 29.42, 0)];

    immutable SpellRule[] spellRules = [SpellRule(crystalBeam, explicitTargetEffects: 1)];

    private enum uint gutripper = 26_641, scytheclaw = 26_628;
    private enum uint betterOffDred = 7318; // the criterion: six of his raptors slain during his fight

    @instance("wrath_drak_tharon_keep")
    struct DrakTharon
    {
        @transient bool dredFights;
        @transient ubyte raptorsSlain;
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        @transient ubyte active;
        @transient EntityRef ritualist;
        @transient EntityRef[4] crystals, emitters;

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == novos)
                ritualist = e.creature;
            else if (e.creature.entry == crystalFocus)
            {
                Location at;
                if (!copy.locationOf(e.creature, at))
                    return;
                foreach (i, near; corners)
                    if (at.distanceSq2d(near) < 4)
                    {
                        emitters[i] = e.creature;
                        setBeam(copy, i);
                        break;
                    }
            }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            const index = e.object.entry - firstCrystal;
            if (index >= crystals.length)
                return;
            crystals[index] = e.object;
            copy.door(e.object, (active & (1u << index)) != 0);
        }

        void on(ref InstanceContext copy, const ref CreatureEngaged e)
        {
            if (e.creature.entry != dred || dredFights)
                return;
            dredFights = true;
            raptorsSlain = 0;
            feats.lose(betterOffDred);
        }

        void on(ref InstanceContext copy, const ref CreatureEvaded e)
        {
            if (e.creature.entry == dred)
                dredFights = false;
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.from != ritualist)
                return;
            if (e.id == shieldRaised)
            {
                active = e.value ? 15 : 0;
                foreach (i; 0 .. crystals.length)
                    updateCrystal(copy, i);
            }
            else if (e.id == breakCrystal)
                foreach (i; 0 .. crystals.length)
                    if (active & (1u << i))
                    {
                        active &= cast(ubyte)~(1u << i);
                        updateCrystal(copy, i);
                        return;
                    }
        }

        private void updateCrystal(ref InstanceContext copy, size_t index)
        {
            if (crystals[index])
                copy.door(crystals[index], (active & (1u << index)) != 0);
            setBeam(copy, index);
        }

        private void setBeam(ref InstanceContext copy, size_t index)
        {
            if (!emitters[index] || !ritualist)
                return;
            copy.signal(emitters[index], beam, (active & (1u << index)) != 0);
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            switch (e.creature.entry)
            {
            case trollgore: copy.completeEncounter(0); break;
            case novos:
                copy.completeEncounter(1);
                active = 0;
                foreach (i; 0 .. crystals.length)
                    updateCrystal(copy, i);
                break;
            case dred:
                dredFights = false;
                copy.completeEncounter(2);
                break;
            case gutripper, scytheclaw:
                if (dredFights && ++raptorsSlain == 6)
                    feats.hold(betterOffDred);
                break;
            case prophet:
                copy.completeEncounter(3);
                copy.creditSpell(tharonjaCredit, e.creature);
                copy.bindPlayers();
                break;
            default: break;
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            import core.bitop : popcnt;

            if (e.id == crystalsLeft)
                copy.answer(popcnt(cast(uint)active));
        }
    }

    @creature("npc_wrath_crystal_channel_target")
    struct CrystalFocus
    {
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != beam)
                return;
            if (const boss = me.creatureNearby(novos, 55))
            {
                if (e.value)
                    me.castSpell(crystalBeam, boss, triggered: true);
                else
                    me.removeOwnAura(boss, crystalBeam);
            }
        }
    }
}
