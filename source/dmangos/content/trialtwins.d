/// The Coliseum's twin Val'kyr, their shared health, and attunement to light or darkness.
module dmangos.content.trialtwins;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.trialofcrusader : trialMode, trialState, twinsWon;

    private enum uint fjola = 34_497, eydis = 34_496, lightSource = 34_568, darkSource = 34_567;
    private enum uint lightOrb = 34_630, darkOrb = 34_628, light = 65_686, dark = 65_684;
    private enum uint power = 67_590, empoweredLight = 65_748, empoweredDark = 65_724;
    private enum Tag mirrorWound = tag!"trial.twins_wound", preparePact = tag!"trial.twins_pact",
        beginVortex = tag!"trial.twins_vortex";
    private enum Tag farewell = tag!"trial.twins_farewell";
    private enum uint[4] lightVortex = [66_046, 67_206, 67_207, 67_208], darkVortex = [66_058, 67_182, 67_183, 67_184];
    private enum uint[4] lightPulse = [66_048, 67_203, 67_204, 67_205], darkPulse = [66_059, 67_155, 67_156, 67_157];
    private enum uint[4] lightBurst = [65_795, 67_238, 67_239, 67_240], darkBurst = [65_808, 67_172, 67_173, 67_174];
    private enum uint[4] lightShield = [65_858, 67_259, 67_260, 67_261], darkShield = [65_874, 67_256, 67_257, 67_258];
    private enum uint[4] lightSurge = [65_766, 67_270, 67_271, 67_272], darkSurge = [65_768, 67_262, 67_263, 67_264];
    private enum uint lightSpike = 66_075, darkSpike = 66_069;
    private immutable Location arena = Location(563.67f, 139.57f, 393.84f, 4.71f);

    immutable SpellRule[] spellRules = [
        SpellRule(lightVortex[0], pulsesOnCreature: true), SpellRule(lightVortex[1], pulsesOnCreature: true),
        SpellRule(lightVortex[2], pulsesOnCreature: true), SpellRule(lightVortex[3], pulsesOnCreature: true),
        SpellRule(darkVortex[0], pulsesOnCreature: true), SpellRule(darkVortex[1], pulsesOnCreature: true),
        SpellRule(darkVortex[2], pulsesOnCreature: true), SpellRule(darkVortex[3], pulsesOnCreature: true),
        SpellRule(lightSurge[0], pulsesOnCreature: true), SpellRule(lightSurge[1], pulsesOnCreature: true),
        SpellRule(lightSurge[2], pulsesOnCreature: true), SpellRule(lightSurge[3], pulsesOnCreature: true),
        SpellRule(darkSurge[0], pulsesOnCreature: true), SpellRule(darkSurge[1], pulsesOnCreature: true),
        SpellRule(darkSurge[2], pulsesOnCreature: true), SpellRule(darkSurge[3], pulsesOnCreature: true),
    ];

    private mixin template Twin(uint entry)
    {
        enum luminous = entry == fjola;
        enum sibling = luminous ? eydis : fjola;
        enum Step : ubyte { spike, special, pact, balls, touch, berserk }
        Schedule!Step steps;
        EntityRef sister;
        EntityRef[] scenery;
        ubyte mode, unplayed = 15;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            mode = cast(ubyte)(me.askDungeon(trialMode) & 3);
            sister = me.creatureNearby(sibling, 125);
            me.zoneCombat();
            me.castSelf(luminous ? lightSurge[mode] : darkSurge[mode], triggered: true);
            steps.every(Step.spike, (11 + me.random(6)).seconds, 21.seconds);
            steps.after(Step.berserk, (mode & 2) ? 360.seconds : 480.seconds);
            if (mode & 2)
                steps.every(Step.touch, 14.seconds, 17.seconds);
            static if (luminous)
            {
                placeEssences(me);
                steps.every(Step.special, 45.seconds);
                steps.every(Step.balls, 8.seconds, 8.seconds);
            }
        }

        private void placeEssences(ref CreatureContext me)
        {
            foreach (i; 0 .. 4)
            {
                Location at = arena;
                at.x += (i & 1) ? 24 : -24;
                at.y += (i & 2) ? 24 : -24;
                if (const essence = me.summon((i & 1) ? lightSource : darkSource, at))
                    scenery ~= essence;
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (sister && e.after && e.amount)
                me.signal(sister, mirrorWound, cast(int)e.amount);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.from.entry != sibling)
                return;
            switch (e.id)
            {
            case mirrorWound:
                const health = me.healthOf(me.self);
                if (e.value > 0)
                    me.setOwnHealth(health > cast(uint)e.value ? health - cast(uint)e.value : 1);
                break;
            case preparePact: pact(me); break;
            case beginVortex: vortex(me); break;
            case farewell:
                clearRoom(me);
                me.despawn(1);
                break;
            default: break;
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.spike: me.castSpell(luminous ? lightSpike : darkSpike); break;
            case Step.special: nextSpecial(me); break;
            case Step.pact: me.castSelf(luminous ? 65_876 : 65_875); break;
            case Step.balls: bounceOrbs(me); break;
            case Step.touch:
                if (const player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(luminous ? 65_950 : 66_001, player);
                break;
            case Step.berserk:
                me.sayText(35_743); // "You are finished!"
                me.castSelf(64_238, triggered: true);
                break;
            }
        }

        private void nextSpecial(ref CreatureContext me)
        {
            if (!unplayed)
                unplayed = 15;
            uint choice;
            do
                choice = me.random(4);
            while (!(unplayed & (1u << choice)));
            unplayed &= cast(ubyte)~(1u << choice);
            if (choice == 0)
                vortex(me);
            else if (choice == 1)
                me.signal(sister, beginVortex);
            else if (choice == 2)
                pact(me);
            else
                me.signal(sister, preparePact);
        }

        private void pact(ref CreatureContext me)
        {
            me.interrupt();
            me.sayText(luminous ? 34_975 : 34_974); // "%s begins to cast Twin's Pact!"
            me.sayText(29_058);                     // "CHAOS!"
            me.castSelf(luminous ? lightShield[mode] : darkShield[mode], triggered: true);
            if (sister)
                me.castAs(sister, 65_879, sister, triggered: true);
            steps.after(Step.pact, 300.msecs);
        }

        private void vortex(ref CreatureContext me)
        {
            me.interrupt();
            me.sayText(luminous ? 34_967 : 34_968); // "%s begins to cast Light Vortex!" or "... Dark Vortex!"
            me.sayText(luminous ? 35_746 : 35_745); // "Let the light consume you!" or "Let the dark consume you!"
            me.castSelf(luminous ? lightVortex[mode] : darkVortex[mode]);
        }

        private void bounceOrbs(ref CreatureContext me)
        {
            import std.math : cos, sin;

            foreach (i; 0 .. ((mode & 1) ? 6 : 4))
            {
                const angle = me.random(360) * 0.017453293f;
                Location at = arena;
                at.x += 44 * cos(angle);
                at.y += 44 * sin(angle);
                if (const orb = me.summon((i & 1) ? lightOrb : darkOrb, at, 35_000))
                    scenery ~= orb;
            }
        }

        private void clearRoom(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; scenery)
                if (me.alive(actor))
                    me.despawn(actor);
            scenery = null;
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
                foreach (aura; [light, dark, power, empoweredLight, empoweredDark])
                    me.removeAura(player, aura);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (sister)
                me.signal(sister, farewell);
            clearRoom(me);
            me.signalDungeon(twinsWon);
        }

        void on(ref CreatureContext me, const ref Reset e) { clearRoom(me); }
        void on(ref CreatureContext me, const ref Unsummoned e) { clearRoom(me); }
    }

    @creature("boss_wrath_fjola_lightbane")
    struct Fjola { mixin Twin!fjola; }
    @creature("boss_wrath_eydis_darkbane")
    struct Eydis { mixin Twin!eydis; }

    @creature("boss_wrath_valkyr_essence_bearer")
    struct Essence
    {
        enum select = tag!"trial.essence";
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.npcFlags(1);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (me.askDungeon(trialState) == EncounterState.inProgress)
            {
                GossipMenu menu;
                menu.add(GossipIcon.chat, me.self.entry == lightSource ? "Take the light essence."
                    : "Take the dark essence.", select);
                me.sendGossip(e.player, 68, menu, withQuests: false);
            }
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action != select || me.askDungeon(trialState) != EncounterState.inProgress)
                return;
            const own = me.self.entry == lightSource ? light : dark;
            me.closeGossip(e.player);
            me.removeAura(e.player, own == light ? dark : light);
            me.removeAura(e.player, power);
            me.castAs(e.player, own, e.player, triggered: true);
        }
    }

    @creature("npc_wrath_concentrated_light", "npc_wrath_concentrated_darkness")
    struct Orb
    {
        enum Step : ubyte { move, collision }
        Schedule!Step steps;
        bool luminous;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            luminous = me.self.entry == lightOrb;
            me.reactState(Reaction.passive);
            me.setFaction(Faction.hostile);
            me.castSelf(luminous ? 66_312 : 66_314, triggered: true);
            steps.after(Step.move, 200.msecs);
            steps.every(Step.collision, 250.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.move)
            {
                Location end = arena;
                const origin = me.location;
                end.x += arena.x - origin.x;
                end.y += arena.y - origin.y;
                me.moveNow(end, 1);
                return;
            }
            EntityRef[1] target;
            if (me.playersNear(3, target[]) && me.askDungeon(trialState) == EncounterState.inProgress)
            {
                const mode = me.askDungeon(trialMode) & 3;
                me.castSelf(luminous ? lightBurst[mode] : darkBurst[mode], triggered: true);
                steps.clear();
                me.despawn(1000);
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1)
                me.despawn(1);
        }
    }

    @spell("spell_trial_light_attunement")
    @spellIds(lightPulse[0], lightPulse[1], lightPulse[2], lightPulse[3], lightBurst[0], lightBurst[1],
        lightBurst[2], lightBurst[3])
    struct LightAttunement
    {
        void on(ref SpellContext s, const ref TargetChecked e) { absorbColor(s, e, light); }
    }

    @spell("spell_trial_dark_attunement")
    @spellIds(darkPulse[0], darkPulse[1], darkPulse[2], darkPulse[3], darkBurst[0], darkBurst[1],
        darkBurst[2], darkBurst[3])
    struct DarkAttunement
    {
        void on(ref SpellContext s, const ref TargetChecked e) { absorbColor(s, e, dark); }
    }

    private void absorbColor(ref SpellContext s, const ref TargetChecked e, uint essence)
    {
        if (e.effect == 0 && e.target.isPlayer && s.hasAura(e.target, essence))
        {
            s.exclude();
            s.castSpell(e.target, power, e.target);
        }
    }

    @spell("spell_trial_powering_up")
    @spellIds(power)
    struct PoweringUp
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.target.isPlayer)
                s.setAuraStacks(e.target, power, 5);
        }

        void on(ref SpellContext s, const ref AuraStacked e)
        {
            if (!e.target.isPlayer)
                return;
            const next = e.stacks + 4;
            if (next < 100)
                s.setAuraStacks(e.target, power, next);
            else
            {
                s.removeAura(e.target, power);
                const empowered = s.hasAura(e.target, light) ? empoweredLight : empoweredDark;
                s.castSpell(e.target, empowered, e.target);
            }
        }
    }
}
