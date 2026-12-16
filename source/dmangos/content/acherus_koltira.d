/// Bloody Breakout in the cellar of New Avalon Hold.
module dmangos.content.acherus_koltira;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint breakout = 12_727, acolyte = 29_007, valroth = 29_001, valrothVoice = 29_011;
    private enum uint transformation = 52_899, antiMagicZone = 52_894;
    private immutable Location cell = Location(1655.97, -6038.76, 128.758, 3.84);
    private immutable Location defense = Location(1651.89, -6037.10, 127.584, 3.84);
    private immutable Location[4] stairs = [Location(1640.67, -6032.05, 134.822, 4.68),
        Location(1641.73, -6030.75, 134.822, 6.14), Location(1639.70, -6031.74, 134.822, 2.44),
        Location(1640.99, -6029.80, 134.822, 1.61)];
    private immutable uint[4] calls = [29_203, 29_207, 29_208, 29_210];
    private immutable uint[4] threats = [29_219, 29_220, 29_221, 29_222];

    @creature("npc_wrath_koltira_deathweaver")
    struct KoltiraDeathweaver
    {
        enum Step : ubyte { rise, ward, wave, watch, recover }
        Schedule!Step sequence;
        EntityRef player;
        EntityRef[4] enemies;
        ubyte round;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.standState(StandState.dead);
        }

        void on(ref CreatureContext me, const ref QuestAccepted e)
        {
            if (e.quest == breakout && !player)
                begin(me, e.player);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            if (me.questStatus(e.player, breakout) != QuestProgress.incomplete)
                return;
            me.consume();
            GossipMenu choices;
            if (!player)
                choices.add(GossipIcon.chat, "I am ready to fight our way out.", 1);
            me.sendGossip(e.player, player ? 13_425 : 13_430, choices, withQuests: true);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action == 1 && !player && me.questStatus(e.player, breakout) == QuestProgress.incomplete)
            {
                me.consume();
                begin(me, e.player);
            }
        }

        private void begin(ref CreatureContext me, EntityRef ally)
        {
            player = ally;
            me.standState(StandState.sit);
            me.sayText(29_197, player);
            sequence.after(Step.rise, 5.seconds);
            sequence.every(Step.watch, 6.seconds, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.rise:
                me.standState(StandState.stand);
                me.sayText(29_201, player);
                me.moveNow(defense, 1, run: false);
                sequence.after(Step.ward, 4.seconds);
                break;
            case Step.ward:
                me.castSelf(transformation, triggered: true);
                me.restoreEquipment();
                me.castSelf(antiMagicZone, triggered: true);
                me.standState(StandState.kneel);
                sequence.after(Step.wave, 4.seconds);
                break;
            case Step.wave:
                bringEnemies(me);
                break;
            case Step.watch:
                if (!me.alive(player) || me.distanceTo(player) > 40)
                {
                    me.failQuest(player, breakout);
                    reset(me);
                }
                else if (me.questStatus(player, breakout) != QuestProgress.incomplete)
                    reset(me);
                break;
            case Step.recover:
                reset(me);
                break;
            }
        }

        private void bringEnemies(ref CreatureContext me)
        {
            me.sayText(calls[round], player);
            if (const voice = me.creatureNearby(valrothVoice, 75))
                me.sayAs(voice, threats[round], player);
            const count = round == 3 ? 1 : round == 2 ? 4 : 3;
            foreach (i; 0 .. count)
            {
                const at = round == 3 ? Location(1640.77, -6032.98, 134.58, 4.60) : stairs[i];
                enemies[i] = me.summon(round == 3 ? valroth : acolyte, at, 120_000);
                if (enemies[i])
                {
                    me.unitFlagsOf(enemies[i], UnitFlag.immuneToPlayer, set: false);
                    me.setFactionOf(enemies[i], Faction.monster);
                    me.attack(enemies[i], player);
                }
            }
            if (!enemies[0] && !enemies[1] && !enemies[2] && !enemies[3])
                reset(me);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            foreach (ref enemy; enemies)
                if (enemy == e.summoned)
                {
                    enemy = EntityRef.init;
                    if (e.gone)
                    {
                        me.failQuest(player, breakout);
                        reset(me);
                    }
                    else if (!enemies[0] && !enemies[1] && !enemies[2] && !enemies[3])
                        nextWave(me);
                    return;
                }
        }

        private void nextWave(ref CreatureContext me)
        {
            if (++round < calls.length)
            {
                sequence.after(Step.wave, 8.seconds);
                return;
            }
            sequence.cancel(Step.watch);
            me.removeAura(me.self, antiMagicZone);
            me.standState(StandState.stand);
            me.sayText(29_239, player);
            sequence.after(Step.recover, 14.seconds);
        }

        private void reset(ref CreatureContext me)
        {
            sequence.clear();
            foreach (ref enemy; enemies)
                if (enemy)
                {
                    const remove = enemy;
                    enemy = EntityRef.init;
                    me.despawn(remove);
                }
            player = EntityRef.init;
            round = 0;
            me.removeAura(me.self, antiMagicZone);
            me.removeAura(me.self, transformation);
            me.moveNow(cell, 2);
            me.standState(StandState.dead);
        }
    }
}
