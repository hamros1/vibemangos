/// The Pinnacle's procession, beast gauntlet and doors between the encounters.
module dmangos.content.utgardepinnacle;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint svala = 26_668, palehoof = 26_687, skadi = 26_693, ymiron = 26_861;
    package enum uint image = 29_280, frozen = 16_245, generator = 188_593, harpoon = 37_372;
    package enum uint[4] beasts = [26_683, 26_684, 26_685, 26_686];
    package enum uint[3] launchers = [192_175, 192_176, 192_177];
    package enum Tag beginSvala = tag!"pinnacle.svala_intro", beginBeasts = tag!"pinnacle.beast_start";
    package enum Tag thaw = tag!"pinnacle.beast_thaw", freeze = tag!"pinnacle.beast_freeze";
    package enum Tag harpoonWindow = tag!"pinnacle.harpoon_window", launch = tag!"pinnacle.harpoon_hit";
    package enum Tag spentHarpoon = tag!"pinnacle.harpoon_spent";
    package enum Tag raidSize = tag!"pinnacle.difficulty", complete = tag!"pinnacle.completed";
    private enum uint mirror = 191_745, skadiDoor = 192_173, ymironDoor = 192_174, controller = 26_688;
    private immutable Location skadiExit = Location(477.50f, -477.18f, 103.06f, 0);
    private immutable Location ymironExit = Location(445.06f, -325.52f, 100.95f, 0);
    private immutable Location palehoofRoom = Location(320.79f, -453.14f, 104.81f, 3.14f);
    private immutable Location sphere = Location(238.52f, -460.83f, 105.48f, 0);

    immutable SpellRule[] spellRules = [SpellRule(51_355, requiresUsableObject: true)];

    @instance("wrath_utgarde_pinnacle")
    struct Pinnacle
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        enum Step : ubyte { releaseBeast, watch }
        ubyte defeated;
        @transient EntityRef frozenKeeper, skadiBoss, sphereObject, mirrorObject, skyDoor, kingDoor;
        @transient EntityRef[3] harpoonObjects;
        @transient EntityRef[] awakened;
        @transient EntityRef orb, active, starter;
        @transient Schedule!Step sequence;
        @transient ubyte beastMask, spentLaunchers;
        @transient bool harpoonsReady, procession;

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == palehoof)
            {
                frozenKeeper = e.creature;
                if (!(defeated & 2) && active != frozenKeeper)
                    copy.signal(frozenKeeper, freeze);
            }
            else if (e.creature.entry == skadi)
                skadiBoss = e.creature;
            else if (e.creature.entry == 29_281 && (defeated & 1))
                copy.despawn(e.creature);
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case generator:
                sphereObject = e.object;
                refreshSphere(copy);
                break;
            case mirror:
                mirrorObject = e.object;
                copy.door(mirrorObject, procession || (defeated & 1) != 0);
                break;
            case skadiDoor:
                skyDoor = e.object;
                copy.door(skyDoor, (defeated & 4) != 0);
                break;
            case ymironDoor:
                kingDoor = e.object;
                copy.door(kingDoor, (defeated & 8) != 0);
                break;
            case launchers[0], launchers[1], launchers[2]:
                harpoonObjects[e.object.entry - launchers[0]] = e.object;
                refreshHarpoons(copy);
                break;
            default: break;
            }
        }

        private void refreshHarpoons(ref InstanceContext copy)
        {
            foreach (i, object; harpoonObjects)
                if (object)
                {
                    const open = harpoonsReady && !(spentLaunchers & (1u << i));
                    copy.objectFlags(object, open ? 0 : ObjectFlag.noInteract, open ? ObjectFlag.noInteract : 0);
                }
        }

        private void refreshSphere(ref InstanceContext copy)
        {
            if (sphereObject)
            {
                const busy = starter || (defeated & 2);
                copy.objectFlags(sphereObject, busy ? ObjectFlag.noInteract : 0, busy ? 0 : ObjectFlag.noInteract);
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id == beginSvala && e.from.entry == 29_281 && !procession && !(defeated & 1))
            {
                procession = true;
                if (mirrorObject)
                    copy.door(mirrorObject, open: true);
            }
            else if (e.id == beginBeasts && e.from == sphereObject && !starter && !(defeated & 2))
            {
                starter = EntityRef(cast(uint)e.value);
                orb = copy.summon(controller, sphere, 0);
                if (orb)
                    copy.castSpell(orb, 48_044);
                refreshSphere(copy);
                sequence.after(Step.releaseBeast, 4.seconds);
                sequence.every(Step.watch, 3.seconds);
            }
            else if (e.id == harpoonWindow && e.from == skadiBoss)
            {
                harpoonsReady = e.value != 0;
                if (harpoonsReady)
                    spentLaunchers = 0;
                refreshHarpoons(copy);
            }
            else if (e.id == spentHarpoon && harpoonsReady)
                foreach (i, object; harpoonObjects)
                    if (object == e.from && !(spentLaunchers & (1u << i)))
                    {
                        spentLaunchers |= cast(ubyte)(1u << i);
                        refreshHarpoons(copy);
                        copy.castSpell(EntityRef(cast(uint)e.value), 48_642, skadiBoss);
                        copy.signal(skadiBoss, launch);
                        break;
                    }
        }

        private void awaken(ref InstanceContext copy)
        {
            if (!copy.alive(starter))
                starter = copy.anyPlayer();
            if ((copy.difficulty ? 4 : 2) == popCount(beastMask))
            {
                if (!frozenKeeper)
                    copy.loadCell(palehoofRoom);
                active = frozenKeeper;
            }
            else
            {
                uint[4] waiting;
                uint count;
                foreach (i; 0 .. beasts.length)
                    if (!(beastMask & (1u << i)))
                        waiting[count++] = cast(uint)i;
                const index = waiting[copy.random(count)];
                beastMask |= cast(ubyte)(1u << index);
                Location at = palehoofRoom;
                at.x -= 10 + 3 * index;
                at.y += (index & 1) ? 8 : -8;
                active = copy.summon(beasts[index], at, 0);
                if (active)
                    awakened ~= active;
            }
            if (active)
            {
                if (orb)
                    copy.castSpell(orb, 48_048, active);
                copy.signal(active, thaw);
                copy.attack(active, starter);
            }
            else
                resetBeasts(copy);
        }

        private uint popCount(ubyte mask)
        {
            import core.bitop : popcnt;
            return popcnt(cast(uint)mask);
        }

        private void resetBeasts(ref InstanceContext copy)
        {
            sequence.clear();
            foreach (actor; awakened)
                copy.despawn(actor);
            if (orb)
                copy.despawn(orb);
            if (frozenKeeper && !(defeated & 2))
                copy.signal(frozenKeeper, freeze);
            orb = active = starter = EntityRef.init;
            awakened = null;
            beastMask = 0;
            refreshSphere(copy);
        }

        void on(ref InstanceContext copy, Step step)
        {
            if (step == Step.releaseBeast)
                return awaken(copy);
            EntityRef[5] players;
            foreach (player; players[0 .. copy.players(players[])])
            {
                Location at;
                if (copy.alive(player) && copy.locationOf(player, at) && at.distanceSq2d(palehoofRoom) < 115 * 115)
                    return;
            }
            resetBeasts(copy);
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature == active && e.creature != frozenKeeper)
            {
                active = EntityRef.init;
                sequence.after(Step.releaseBeast, 4.seconds);
                return;
            }
            switch (e.creature.entry)
            {
            case svala: finish(copy, 0); break;
            case palehoof: finish(copy, 1); resetBeasts(copy); break;
            case skadi:
                finish(copy, 2);
                copy.loadCell(skadiExit);
                if (skyDoor)
                    copy.door(skyDoor, open: true);
                break;
            case ymiron:
                finish(copy, 3);
                copy.loadCell(ymironExit);
                if (kingDoor)
                    copy.door(kingDoor, open: true);
                break;
            default: break;
            }
        }

        private void finish(ref InstanceContext copy, ubyte bit)
        {
            defeated |= cast(ubyte)(1u << bit);
            copy.completeEncounter(bit);
            copy.bindPlayers();
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == raidSize)
                copy.answer(copy.difficulty);
            else if (e.id == complete)
                copy.answer(defeated);
            else if (e.id == harpoonWindow)
                copy.answer(harpoonsReady);
        }
    }

    @gameObject("go_wrath_pinnacle_stasis_generator")
    struct StasisGenerator
    {
        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            me.signalDungeon(beginBeasts, cast(int)e.player.guid);
        }
    }

    @gameObject("go_wrath_pinnacle_harpoon_launcher")
    struct HarpoonLauncher
    {
        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            if (e.castItem == harpoon && me.askDungeon(harpoonWindow))
            {
                me.customAnim();
                me.signalDungeon(spentHarpoon, cast(int)e.player.guid);
            }
        }
    }
}
