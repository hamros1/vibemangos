/// Halion's physical and twilight bodies, their shared health, and the Ruby Sanctum's progression.
module dmangos.content.rubysanctum;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.rubysanctumguards : baltharus, saviana, zarithrian, rubyMode;
    import dmangos.content.rubysanctuminfernos : wardenFell, xerestrasza;
    import std.algorithm.comparison : max;
    import std.math : cos, sin;

    private enum uint physical = 39_863, twilight = 40_142, meteorMarker = 40_029;
    private enum uint fireHazard = 40_001, shadowHazard = 40_135, orbCarrier = 40_081;
    private enum uint innerWall = 203_005, guardWall = 203_006, fireRing = 203_007, shadowRing = 203_624;
    private enum uint portalIn = 202_794, portalOut = 202_795, returnPortal = 202_796;
    private enum uint twilightRealm = 74_807, leaveTwilight = 74_812;
    private enum uint flameBreath = 74_525, darkBreath = 74_806, cleave = 74_524, tail = 74_531;
    private enum uint combustion = 74_562, combustionMark = 74_567, combustionBurst = 74_607;
    private enum uint patchScale = 73_261; // Scale Aura: how far a patch grew, in percent
    private enum uint consumption = 74_792, consumptionMark = 74_795, consumptionBurst = 74_799;
    private enum uint cutterBeam = 74_768, twilightCutter = 74_769, mending = 75_509;
    private enum uint materialAmount = 5049, twilightAmount = 5050, balanceVisible = 5051;
    private enum float patchRadius = 6, largestPatch = 24;
    private enum uint[11] balanceAura = [74_836, 74_835, 74_834, 74_833, 74_832, 74_826,
        74_827, 74_828, 74_829, 74_830, 74_831];
    private enum Tag presentStage = tag!"ruby.halion_stage", pull = tag!"ruby.halion_pull";
    private enum Tag toTwilight = tag!"ruby.halion_twilight", toBoth = tag!"ruby.halion_both";
    private enum Tag wipe = tag!"ruby.halion_wipe";
    private enum Tag release = tag!"ruby.halion_release", suspend = tag!"ruby.halion_suspend";
    private enum Tag sharedHealth = tag!"ruby.halion_health", receivedDamage = tag!"ruby.halion_damage";
    private enum Tag resetForm = tag!"ruby.halion_reset", dispelledMark = tag!"ruby.dispelled_mark";
    private enum Stage : ubyte { locked, ready, physical, twilight, both, done }
    private immutable Location middle = Location(3156.0f, 533.3f, 72.9f, 3.14f);

    immutable VoiceRule[] voiceRules = [
        VoiceRule(physical, aggro: [40_064], kill: [40_066], death: [40_065]),
        VoiceRule(twilight, kill: [40_066]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(combustionBurst, harmsFriendsAround: true), SpellRule(consumptionBurst, harmsFriendsAround: true),
        SpellRule(tail, pulsesOnCreature: true), SpellRule(twilightCutter, explicitTargetEffects: 1),
        SpellRule(77_844, explicitTargetEffects: 1), SpellRule(77_845, explicitTargetEffects: 1),
        SpellRule(77_846, explicitTargetEffects: 1), SpellRule(74_629, pulsesOnCreature: true),
        SpellRule(74_803, pulsesOnCreature: true), SpellRule(75_476, pulsesOnCreature: true),
        SpellRule(78_861, pulsesOnCreature: true), SpellRule(74_641, pulsesOnCreature: true),
        SpellRule(cutterBeam, pulsesOnCreature: false), // (its line of players: `twilightCutter`)
        // Wide enough for the largest patch; `DispelPatch` keeps each to its own size.
        SpellRule(74_630, effectRadius: [largestPatch, 0, 0]), SpellRule(75_882, effectRadius: [largestPatch, 0, 0]),
        SpellRule(75_883, effectRadius: [largestPatch, 0, 0]), SpellRule(75_884, effectRadius: [largestPatch, 0, 0]),
        SpellRule(74_802, effectRadius: [largestPatch, 0, 0]), SpellRule(75_874, effectRadius: [largestPatch, 0, 0]),
        SpellRule(75_875, effectRadius: [largestPatch, 0, 0]), SpellRule(75_876, effectRadius: [largestPatch, 0, 0]),
    ];

    @instance("wrath_ruby_sanctum")
    struct RubySanctum
    {
        enum Step : ubyte { balance, watch }
        private ubyte defeated;
        private bool cleared;
        @transient Stage stage;
        @transient Schedule!Step steps;
        @transient EntityRef survivor, body, shadow, general, firstWall, secondWall, outerFlame, outerShadow;
        @transient EntityRef entry, exit, portal;
        @transient ulong[2] recent;
        @transient int corporeality = 5;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            stage = cleared ? Stage.done : defeated == 7 ? Stage.ready : Stage.locked;
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            switch (e.creature.entry)
            {
            case physical: body = e.creature; updateDrakes(copy); break;
            case twilight: shadow = e.creature; updateDrakes(copy); break;
            case xerestrasza: survivor = e.creature; break;
            case zarithrian:
                general = e.creature;
                unlockGeneral(copy);
                break;
            default: break;
            }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case innerWall: firstWall = e.object; break;
            case guardWall: secondWall = e.object; break;
            case fireRing: outerFlame = e.object; break;
            case shadowRing: outerShadow = e.object; break;
            case portalIn: entry = e.object; break;
            case portalOut: exit = e.object; break;
            case returnPortal: portal = e.object; break;
            default: return;
            }
            updateRoom(copy);
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            uint bit;
            switch (e.creature.entry)
            {
            case baltharus:
                bit = 1;
                if (survivor)
                    copy.signal(survivor, wardenFell);
                break;
            case saviana: bit = 2; break;
            case zarithrian: bit = 3; break;
            case physical: finish(copy); return;
            case twilight:
                if (stage == Stage.both)
                    copy.defeatCreature(body, e.killer);
                return;
            default: return;
            }
            defeated |= cast(ubyte)(1u << (bit - 1));
            copy.completeEncounter(cast(ubyte)bit);
            copy.bindPlayers();
            if (defeated == 7)
            {
                stage = Stage.ready;
                if (body)
                    copy.sayText(body, 39_942); // "Meddlesome insects! You are too late. The Ruby Sanctum is lost!"
            }
            unlockGeneral(copy);
            updateDrakes(copy);
            updateRoom(copy);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (e.from.isPlayer && e.id == dispelledMark)
            {
                if (stage >= Stage.physical && stage < Stage.done)
                {
                    Location at;
                    const dark = (e.value & 1) != 0;
                    if (!copy.locationOf(e.from, at))
                        return;
                    const patch = copy.summonPhased(dark ? shadowHazard : fireHazard, at, dark ? 32 : 1, 20_000);
                    if (patch)
                        copy.signal(patch, dispelledMark, e.value >> 1);
                }
                return;
            }
            if (e.from != body && e.from != shadow)
                return;
            if (e.id == pull && stage == Stage.ready)
            {
                stage = Stage.physical;
                steps.every(Step.watch, 2.seconds);
            }
            else if (e.id == toTwilight && stage == Stage.physical)
            {
                stage = Stage.twilight;
                copy.sayText(body, 40_067); // "You will find only suffering within the realm of twilight! Enter if you dare!"
                if (!shadow)
                    copy.loadCell(middle);
            }
            else if (e.id == toBoth && stage == Stage.twilight)
            {
                stage = Stage.both;
                recent = recent.init;
                copy.sayText(shadow, 40_072); // "I am the light and the darkness! Cower, mortals, before the herald ..."
                if (body)
                    copy.castSpell(body, 75_063);
                copy.worldState(balanceVisible, 1);
                displayBalance(copy);
                steps.every(Step.balance, 5.seconds);
            }
            else if (e.id == receivedDamage)
            {
                shareWound(copy, e);
                return;
            }
            else if (e.id == wipe && stage >= Stage.physical && stage < Stage.done)
            {
                reset(copy);
                return;
            }
            updateDrakes(copy);
            updateRoom(copy);
        }

        private void unlockGeneral(ref InstanceContext copy)
        {
            if (general)
                copy.unitFlags(general, UnitFlag.immuneToPlayer | UnitFlag.uninteractible, set: (defeated & 3) != 3);
        }

        private void shareWound(ref InstanceContext copy, const ref Signal e)
        {
            const other = e.from == body ? shadow : body;
            if (other && e.value > 0)
            {
                if (stage == Stage.both)
                    recent[e.from == body ? 0 : 1] += cast(uint)e.value;
                copy.signal(other, sharedHealth, e.value);
            }
        }

        private void updateDrakes(ref InstanceContext copy)
        {
            if (body)
                copy.unitFlags(body, UnitFlag.immuneToPlayer | UnitFlag.uninteractible,
                    set: stage == Stage.locked || stage == Stage.twilight || stage == Stage.done);
            if (shadow)
                copy.unitFlags(shadow, UnitFlag.immuneToPlayer | UnitFlag.uninteractible,
                    set: stage != Stage.twilight && stage != Stage.both);
            if (stage == Stage.twilight)
            {
                if (body)
                    copy.signal(body, suspend);
                if (shadow)
                    copy.signal(shadow, release);
            }
            else if (stage == Stage.both && body)
                copy.signal(body, release);
        }

        private void updateRoom(ref InstanceContext copy)
        {
            const fighting = stage >= Stage.physical && stage < Stage.done;
            if (firstWall)
                copy.door(firstWall, (defeated & 1) != 0);
            if (secondWall)
                copy.door(secondWall, (defeated & 3) == 3);
            foreach (ring; [outerFlame, outerShadow])
                if (ring)
                    copy.door(ring, !fighting);
            flagPortal(copy, entry, stage == Stage.twilight);
            flagPortal(copy, exit, stage == Stage.both || stage == Stage.done);
            flagPortal(copy, portal, stage == Stage.both);
        }

        private void flagPortal(ref InstanceContext copy, EntityRef object, bool usable)
        {
            if (object)
                copy.objectFlags(object, usable ? 0 : ObjectFlag.noInteract, usable ? ObjectFlag.noInteract : 0);
        }

        void on(ref InstanceContext copy, Step step)
        {
            if (step == Step.balance)
                balance(copy);
            else
            {
                EntityRef[25] nearby;
                foreach (player; nearby[0 .. copy.players(nearby[])])
                {
                    Location at;
                    if (copy.alive(player) && copy.locationOf(player, at) && at.distanceSq2d(middle) < 70 * 70)
                        return;
                }
                reset(copy);
            }
        }

        private void balance(ref InstanceContext copy)
        {
            const total = recent[0] + recent[1];
            if (total == 0)
            {
                foreach (form; [body, shadow])
                    if (form)
                    {
                        copy.sayText(form, 40_476); // "Without pressure in both realms, %s begins to regenerate."
                        copy.castSpell(form, mending);
                    }
                return;
            }
            foreach (drake; [body, shadow])
                if (drake)
                    foreach (aura; balanceAura)
                        copy.removeAura(drake, aura);
            const ratio = (recent[0] * 100) / total;
            const before = corporeality;
            if (ratio > 55)
                corporeality = max(0, corporeality - 1);
            else if (ratio < 45 && corporeality < 10)
                ++corporeality;
            if (corporeality != before)
            {
                // "Your efforts force %s further out of the physical realm!" where the raid pressed the harder, and
                // "Your companions' efforts force %s further into the twilight realm!" to the others.
                const driven = corporeality < before;
                copy.sayText(body, driven ? 40_228 : 40_079);
                copy.sayText(shadow, driven ? 40_080 : 40_227);
            }
            recent = recent.init;
            displayBalance(copy);
        }

        private void displayBalance(ref InstanceContext copy)
        {
            if (body)
                copy.castSpell(body, balanceAura[corporeality]);
            if (shadow)
                copy.castSpell(shadow, balanceAura[10 - corporeality]);
            copy.worldState(materialAmount, cast(uint)corporeality * 10);
            copy.worldState(twilightAmount, 100 - cast(uint)corporeality * 10);
        }

        private void clearRoom(ref InstanceContext copy)
        {
            steps.clear();
            recent = recent.init;
            corporeality = 5;
            copy.worldState(balanceVisible, 0);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. copy.players(nearby[])])
                foreach (aura; [twilightRealm, combustion, combustionMark, consumption, consumptionMark])
                    copy.removeAura(player, aura);
        }

        private void reset(ref InstanceContext copy)
        {
            stage = Stage.ready;
            clearRoom(copy);
            foreach (form; [body, shadow])
                if (form && copy.alive(form))
                    copy.signal(form, resetForm);
            updateRoom(copy);
            updateDrakes(copy);
        }

        private void finish(ref InstanceContext copy)
        {
            if (stage == Stage.done)
                return;
            stage = Stage.done;
            cleared = true;
            clearRoom(copy);
            if (shadow && copy.alive(shadow))
                copy.despawn(shadow);
            copy.completeEncounter(0);
            copy.bindPlayers();
            updateRoom(copy);
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == rubyMode)
                copy.answer(copy.difficulty);
            else if (e.id == presentStage)
                copy.answer(stage);
        }
    }

    private mixin template HalionForm(bool dark)
    {
        enum Step : ubyte { breath, cleave, tail, mark, meteor, cutter, rotate }
        Schedule!Step steps;
        EntityRef[] scenery;
        float angle;
        EntityRef carrier;
        bool heroic, active;
        ubyte channelTicks;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.deathPrevention(on: true);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!dark && me.askDungeon(presentStage) == Stage.ready)
                me.signalDungeon(pull);
            activate(me);
        }

        private void activate(ref CreatureContext me)
        {
            if (active)
                return;
            active = true;
            me.holdCombat(on: true);
            heroic = (me.askDungeon(rubyMode) & 2) != 0;
            me.combatMovement(on: true);
            me.melee(on: true);
            me.zoneCombat();
            steps.every(Step.breath, 12.seconds, 18.seconds);
            steps.every(Step.cleave, 7.seconds, 11.seconds);
            steps.every(Step.tail, 10.seconds, 16.seconds);
            steps.every(Step.mark, 18.seconds, 25.seconds);
            static if (dark)
            {
                me.castSelf(75_476, triggered: true);
                carrier = me.creatureNearby(orbCarrier, 105);
                steps.every(Step.cutter, 25.seconds, 30.seconds);
                steps.every(Step.rotate, 500.msecs);
            }
            else
                steps.every(Step.meteor, 19.seconds, 36.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == sharedHealth && e.value > 0)
            {
                const hp = me.healthOf(me.self);
                const hit = cast(uint)e.value;
                me.setOwnHealth(hp > hit ? hp - hit : 1u);
            }
            else if (e.id == release)
                activate(me);
            else if (e.id == suspend)
            {
                clear(me);
                me.interrupt();
                me.combatMovement(on: false);
                me.melee(on: false);
            }
            else if (e.id == resetForm)
            {
                clear(me);
                me.holdCombat(on: false);
                me.setOwnHealth(me.maxHealth());
                me.evade();
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!active)
                return;
            const stage = me.askDungeon(presentStage);
            me.signalDungeon(receivedDamage, cast(int)e.amount);
            if (dark && stage == Stage.twilight && e.after <= 50)
            {
                me.deathPrevention(on: false);
                me.signalDungeon(toBoth);
            }
            else if (!dark && stage == Stage.physical && e.after <= 75)
                me.signalDungeon(toTwilight);
            else if (stage == Stage.both)
                me.deathPrevention(on: false);
        }

        private EntityRef markTarget(ref CreatureContext me)
        {
            EntityRef[25] nearby, eligible;
            uint n;
            foreach (player; nearby[0 .. me.playersNear(75, nearby[])])
                if (player != me.victim && me.hasAura(player, twilightRealm) == dark)
                    eligible[n++] = player;
            return n ? eligible[me.random(n)] : EntityRef.init;
        }

        private void meteor(ref CreatureContext me)
        {
            const player = markTarget(me);
            Location at;
            if (player && me.locationOf(player, at))
                if (const target = me.summon(meteorMarker, at, 20_000))
                {
                    scenery ~= target;
                    me.sayText(40_068); // "The heavens burn!"
                }
        }

        private void rotateCutter(ref CreatureContext me)
        {
            Location hub;
            if (!carrier || !me.locationOf(carrier, hub))
            {
                carrier = me.creatureNearby(orbCarrier, 105);
                return;
            }
            angle += 0.06545f;
            me.faceAngleOf(carrier, angle - 1.5707963f);
            if (!channelTicks)
                return;
            --channelTicks;
            const x = cos(angle), y = sin(angle);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(50, nearby[])])
            {
                Location at;
                if (me.hasAura(player, twilightRealm) && me.locationOf(player, at))
                {
                    const along = (at.x - hub.x) * x + (at.y - hub.y) * y;
                    const across = (at.y - hub.y) * x - (at.x - hub.x) * y;
                    const line = across * across < 9 && along * along < 46 * 46;
                    const second = heroic && along * along < 9 && across * across < 46 * 46;
                    if (line || second)
                        me.castSpell(twilightCutter, player, triggered: true);
                }
            }
        }

        private void lightBeams(ref CreatureContext me)
        {
            channelTicks = 20;
            me.sayText(40_069); // "Beware the shadow!"
            for (ubyte seat = 0; seat < (heroic ? 4 : 2); seat += 2)
            {
                const source = me.passengerIn(carrier, seat), target = me.passengerIn(carrier, cast(ubyte)(seat + 1));
                if (source && target)
                    me.castAs(source, cutterBeam, target, triggered: true);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.breath: me.castSpell(dark ? darkBreath : flameBreath); break;
            case Step.cleave: me.castSpell(cleave); break;
            case Step.tail: me.castSelf(tail); break;
            case Step.mark:
                if (const target = markTarget(me))
                    me.castSpell(dark ? consumption : combustion, target);
                break;
            case Step.meteor: meteor(me); break;
            case Step.cutter: lightBeams(me); break;
            case Step.rotate: rotateCutter(me); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            active = false;
            channelTicks = 0;
            foreach (actor; scenery)
                me.despawn(actor);
            scenery = null;
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            me.deathPrevention(on: true);
            me.signalDungeon(wipe);
        }
    }

    @creature("npc_wrath_ruby_sanctum_halion_physical")
    struct PhysicalHalion { mixin HalionForm!false; }
    @creature("npc_wrath_ruby_sanctum_halion_twilight")
    struct TwilightHalion { mixin HalionForm!true; }

    @creature("npc_wrath_orb_carrier")
    struct OrbCarrier
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
        }
    }

    @gameObject("go_wrath_halion_portal")
    struct HalionPortal
    {
        void on(ref GameObjectContext portal, const ref ObjectUsed e)
        {
            portal.consume();
            const stage = portal.askDungeon(presentStage);
            if (portal.self.entry == portalOut && (stage == Stage.both || stage == Stage.done))
                portal.castSpell(e.player, leaveTwilight, e.player);
            else if ((portal.self.entry == portalIn && stage == Stage.twilight)
                || (portal.self.entry == returnPortal && stage == Stage.both))
                portal.castSpell(e.player, twilightRealm, e.player);
        }
    }

    @spell("spell_ruby_leave_twilight")
    @spellIds(leaveTwilight)
    struct LeaveTwilight
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.target.isPlayer && e.effect == 0)
                s.removeAura(e.target, twilightRealm);
        }
    }

    @spell("spell_ruby_combustion_consumption")
    @spellIds(combustion, consumption)
    struct UnstableMark
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            if (e.target.isPlayer && e.effect == 0)
                s.castSpell(e.target, s.spellId == combustion ? combustionMark : consumptionMark, e.target);
        }
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (!e.target.isPlayer || e.effect != 0)
                return;
            const fire = s.spellId == combustion;
            const mark = fire ? combustionMark : consumptionMark;
            const stacks = s.auraStacks(e.target, mark);
            s.removeAura(e.target, mark);
            if (stacks)
            {
                // The client data holds no damage for the burst; these are TrinityCore's numbers, from memory.
                s.castCustom(e.target, fire ? combustionBurst : consumptionBurst, e.target,
                    [1200 + 1290 * cast(int) stacks, 0, 0]);
                s.signalDungeon(e.target, dispelledMark, cast(int) (stacks << 1) | (fire ? 0 : 1));
            }
        }
    }

    @creature("npc_wrath_halion_dispel_zone")
    struct DispelZone
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(me.self.entry == fireHazard ? 74_629 : 74_803, triggered: true);
        }

        // A patch is the larger the more marks went into it: a tenth of its size each (an estimate).
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == dispelledMark && e.value > 0)
                me.castCustom(me.self, patchScale, me.self, [10 * e.value, 0, 0]);
        }
    }

    /// A patch burns those who stand on it, however far it has grown.
    @spell("spell_ruby_dispel_patch")
    @spellIds(74_630, 75_882, 75_883, 75_884, 74_802, 75_874, 75_875, 75_876)
    struct DispelPatch
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            const size = patchRadius * (100 + s.auraAmount(e.caster, patchScale)) / 100.0f;
            if (s.location(e.caster).distanceSq2d(s.location(e.target)) > size * size)
                s.exclude();
        }
    }

    @creature("npc_wrath_halion_meteor_impact_marker")
    struct Meteor
    {
        enum Step : ubyte { impact }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(74_641, triggered: true);
            steps.after(Step.impact, 5.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(74_648, triggered: true);
            const turned = me.random(90) * 0.01745329f; // the cross lies another way each time
            foreach (i; 1 .. 5)
            {
                foreach (angle; [turned, turned + 1.5707963f, turned + 3.1415926f, turned + 4.712389f])
                {
                    Location at = me.location;
                    at.x += (i * 6) * cos(angle);
                    at.y += (i * 6) * sin(angle);
                    me.summon(40_055, at, 18_000);
                }
            }
        }
    }

    @creature("npc_wrath_halion_meteor_flame_lane")
    struct MeteorFlame
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(74_713, triggered: true);
        }
    }
}
