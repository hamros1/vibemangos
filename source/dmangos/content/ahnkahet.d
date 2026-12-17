/// The devices imprisoning Taldaram and the personal phases in Volazj's Insanity.
module dmangos.content.ahnkahet;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint taldaram = 29_308, herald = 29_311, visage = 30_625, firstPhaseSpell = 57_508;
    package enum Tag prisonOpen = tag!"ahnkahet.prison_open", unlockPrince = tag!"ahnkahet.unlock_prince";
    package enum Tag setVisagePhase = tag!"ahnkahet.set_visage_phase", cloneClass = tag!"ahnkahet.clone_class";
    private enum Tag touchDevice = tag!"ahnkahet.touch_device";
    private enum uint firstDevice = 193_093, secondDevice = 193_094, gate = 192_236, platform = 193_564;
    private enum uint locked = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible;

    @instance("wrath_ahnkahet")
    struct Ahnkahet
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        ubyte switches;
        bool princeDefeated;
        @transient EntityRef prince, exit, floor;
        @transient EntityRef[2] devices;

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry != taldaram)
                return;
            prince = e.creature;
            copy.unitFlags(prince, locked, set: switches != 3);
            if (switches == 3)
                copy.signal(prince, unlockPrince);
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case firstDevice: devices[0] = e.object; break;
            case secondDevice: devices[1] = e.object; break;
            case gate: exit = e.object; break;
            case platform: floor = e.object; break;
            default: return;
            }
            refresh(copy);
        }

        private void refresh(ref InstanceContext copy)
        {
            foreach (i, device; devices)
                if (device)
                {
                    const used = (switches & (1u << i)) != 0;
                    copy.door(device, used);
                    copy.objectFlags(device, used ? ObjectFlag.noInteract : 0, used ? 0 : ObjectFlag.noInteract);
                }
            if (exit)
                copy.door(exit, princeDefeated);
            if (floor)
                copy.door(floor, switches == 3);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id == setVisagePhase && (e.from.entry == visage || e.from.entry == herald))
            {
                copy.creaturePhase(e.from, cast(uint)e.value);
                return;
            }
            if (e.id != touchDevice)
                return;
            foreach (i, device; devices)
                if (device && device == e.from && !(switches & (1u << i)))
                {
                    switches |= cast(ubyte)(1u << i);
                    if (prince)
                        copy.sayText(prince, 32_345); // "The hum of magic energy in the air diminishes..."
                    if (switches == 3 && prince)
                    {
                        copy.unitFlags(prince, locked, set: false);
                        copy.signal(prince, unlockPrince);
                    }
                    refresh(copy);
                    copy.checkpoint();
                    return;
                }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature.entry == taldaram)
            {
                princeDefeated = true;
                refresh(copy);
                copy.checkpoint();
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == prisonOpen)
                copy.answer(switches);
        }
    }

    @gameObject("go_wrath_ahnkahet_nerubian_device")
    struct NerubianDevice
    {
        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            me.signalDungeon(touchDevice);
        }
    }
}
