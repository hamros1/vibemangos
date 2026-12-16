/// Thassarian's confrontation with Prince Valanar on the roof of Naxxanar.
module dmangos.content.boreantundra_rites;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint lastRites = 12_019, talbot = 25_301, valanar = 28_189, lichKing = 26_203;
    private enum uint arlos = 25_250, leryssa = 25_251, stun = 46_957;
    private enum Tag capture = tag!"last_rites.capture", free = tag!"last_rites.free";
    private immutable Location landing = Location(3691.94, 3576.49, 473.40, 6.09);
    private immutable Location stand = Location(3722.53, 3567.26, 477.44, 1.49);
    private immutable Location balcony = Location(3748.76, 3614.04, 473.40, 4.56);
    private immutable Location throne = Location(3729.46, 3520.39, 473.40, 1.36);
    private immutable Location[2] captives = [Location(3746.28, 3616.37, 473.40, 4.50),
        Location(3751.10, 3614.92, 473.40, 4.50)];

    @creature("npc_wrath_last_rites_thassarian")
    struct Thassarian
    {
        enum Step : ubyte { meet, reveal, confront, watch, clearScene }
        enum SceneState : ubyte { waiting, speech, fight, rest }
        Schedule!Step sequence;
        SceneState state;
        EntityRef leader, enemy, image, general, sister;

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            if (me.location.z < 450 || me.questStatus(e.player, lastRites) != QuestProgress.incomplete)
                return;
            me.consume();
            GossipMenu menu;
            if (state == SceneState.waiting)
                menu.add(GossipIcon.chat, "I am ready to confront Valanar.", 1);
            me.sendGossip(e.player, state == SceneState.waiting ? 12_663 : 12_664, menu);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action != 1 || state != SceneState.waiting || me.location.z < 450
                    || me.questStatus(e.player, lastRites) != QuestProgress.incomplete)
                return;
            me.consume();
            leader = e.player;
            state = SceneState.speech;
            me.moveNow(stand, 1);
            sequence.after(Step.meet, 6.seconds);
            sequence.every(Step.watch, 4.seconds);
        }

        private void meet(ref CreatureContext me)
        {
            enemy = me.summon(talbot, balcony, 100_000);
            image = me.summon(lichKing, throne, 30_000);
            general = me.summon(arlos, captives[0], 95_000);
            sister = me.summon(leryssa, captives[1], 95_000);
            foreach (captive; [general, sister])
                if (captive)
                    me.signal(captive, capture);
            if (image)
                me.moveCreature(image, stand, 1);
            sequence.after(Step.reveal, 6.seconds);
        }

        private void reveal(ref CreatureContext me)
        {
            if (enemy)
                me.castAs(enemy, 46_753, enemy, triggered: true);
            sequence.after(Step.confront, 3500.msecs);
        }

        private void confront(ref CreatureContext me)
        {
            if (!leader || !me.alive(leader))
            {
                clear(me);
                return;
            }
            if (enemy)
                me.despawn(enemy);
            enemy = me.summon(valanar, balcony);
            if (!enemy)
            {
                clear(me);
                return;
            }
            state = SceneState.fight;
            me.setFactionOf(enemy, Faction.monster);
            me.attack(enemy, leader);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (state != SceneState.fight || e.summoned != enemy || e.gone)
                return;
            foreach (captive; [general, sister])
                if (captive)
                    me.signal(captive, free);
            state = SceneState.rest;
            sequence.cancel(Step.watch);
            sequence.after(Step.clearScene, 22.seconds);
            enemy = EntityRef.init;
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.meet: meet(me); break;
            case Step.reveal: reveal(me); break;
            case Step.confront: confront(me); break;
            case Step.watch:
                if (!leader || !me.alive(leader) || me.distanceTo(leader) > 105
                        || me.questStatus(leader, lastRites) != QuestProgress.incomplete)
                    clear(me);
                break;
            case Step.clearScene: clear(me); break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            sequence.clear();
            foreach (actor; [enemy, image, general, sister])
                if (actor)
                    me.despawn(actor);
            enemy = image = general = sister = leader = EntityRef.init;
            const speaking = state != SceneState.waiting;
            state = SceneState.waiting;
            if (speaking)
                me.moveNow(landing, 2);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (state == SceneState.speech || state == SceneState.fight)
                clear(me);
        }

        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_general_arlos", "npc_wrath_leryssa")
    struct Captive
    {
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.from.entry != 26_170)
                return;
            if (e.id == capture)
            {
                me.reactState(Reaction.passive);
                me.castSelf(stun, triggered: true);
            }
            else if (e.id == free)
            {
                me.removeAura(me.self, stun);
                Location at = me.location;
                at.x -= 8;
                at.y -= 9;
                me.moveNow(at, 1);
            }
        }
    }

    @creature("npc_wrath_last_rites_valanar")
    struct Valanar
    {
        enum Step : ubyte { deflect, blast, bolt }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.deflect, 11.seconds, 18.seconds);
            steps.every(Step.blast, 5.seconds, 6.seconds);
            steps.every(Step.bolt, 2.seconds, 4.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.deflect: me.castSelf(51_009); break;
            case Step.blast: me.castSpell(50_992); break;
            case Step.bolt: me.castSpell(51_016); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_valiance_keep_cannoneer")
    struct ValianceKeepCannoneer
    {
        enum Step : ubyte { fire }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            steps.every(Step.fire, (me.random(15) + 2).seconds, (me.random(6) + 13).seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            auto cannon = me.objectNearby(187_560, 10);
            if (!cannon)
                cannon = me.objectNearby(188_692, 10);
            if (cannon)
                me.useObject(cannon);
        }
    }
}
