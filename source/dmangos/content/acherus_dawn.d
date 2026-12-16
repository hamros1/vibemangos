/// Progression and combat at Light's Hope in Acherus's final quest phase.
module dmangos.content.acherus_dawn;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint quest = 12_801, darionEntry = 29_173, finalChapter = 128;
    private enum uint tirionEntry = 29_175, kingEntry = 29_183, alexandrosEntry = 29_227, youngDarionEntry = 29_228;
    private enum uint questCredit = 53_606, might = 53_642, light = 53_658;
    private enum Tag startDawn = tag!"acherus.dawn.start", dawnStage = tag!"acherus.dawn.stage";
    private enum Tag marchPoint = tag!"acherus.dawn.march_point", creditNearby = tag!"acherus.dawn.credit_nearby";
    private enum Tag bolsterNearby = tag!"acherus.dawn.bolster_nearby";
    private enum Stage : ubyte { idle, gathering, marching, battle, epilogue, completed }
    private immutable Location encampment = Location(2431.67, -5137.02, 83.92);
    private immutable Location chapel = Location(2280.81, -5284.09, 82.61);
    private immutable Location[3] march = [Location(2319.24, -5266.49, 82.83),
        Location(2318.77, -5266.83, 82.78), chapel];

    @creature("boss_wrath_highlord_darion_mograine")
    struct DarionMograine
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            if (me.questStatus(e.player, quest) != QuestProgress.incomplete)
                return;
            me.consume();
            GossipMenu choices;
            const stage = cast(Stage) me.askDungeon(dawnStage);
            if (stage == Stage.idle)
                choices.add(GossipIcon.chat, "I am ready to march to Light's Hope.", 1);
            me.sendGossip(e.player, stage == Stage.idle ? 13_482 : 13_485, choices, withQuests: true);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action == 1 && me.questStatus(e.player, quest) == QuestProgress.incomplete)
            {
                me.consume();
                me.signalDungeon(startDawn);
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point && e.point <= march.length)
                me.signalDungeon(marchPoint, cast(int) e.point);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != creditNearby && e.id != bolsterNearby)
                return;
            EntityRef[128] nearby;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
                if (me.questStatus(player, quest) == QuestProgress.incomplete)
                    me.castAs(player, e.id == creditNearby ? questCredit : might, player, triggered: true);
        }
    }

    @world("world_map_wrath_acherus")
    struct LightOfDawn
    {
        enum Step : ubyte { marchOut, marchTimeout, replenish, ceaseFire, reckoning, finish, reset }
        Schedule!Step sequence;
        Stage stage;
        EntityRef darion, tirion, king, alexandros, youngDarion;
        EntityRef[6] scourge, defenders;

        void on(ref WorldMapContext land, const ref Asked e)
        {
            if (e.id == dawnStage)
                land.answer(stage);
        }

        void on(ref WorldMapContext land, const ref Signal e)
        {
            if (e.from.entry != darionEntry)
                return;
            if (e.id == startDawn && stage == Stage.idle)
            {
                darion = e.from;
                stage = Stage.gathering;
                land.sayText(darion, 29_694); // "Soldiers of the Scourge, stand ready! ..."
                sequence.after(Step.marchOut, 15.seconds);
            }
            else if (e.id == marchPoint && stage == Stage.marching && darion == e.from && e.value > 0)
            {
                if (e.value < march.length)
                    land.moveTo(darion, march[e.value], cast(uint) e.value + 1, run: true);
                else
                    beginBattle(land);
            }
        }

        void on(ref WorldMapContext land, Step step)
        {
            final switch (step)
            {
            case Step.marchOut:
                stage = Stage.marching;
                land.sayText(darion, 29_697); // "Death knights of Acherus, the death march begins!"
                land.moveTo(darion, march[0], 1, run: true);
                sequence.after(Step.marchTimeout, 55.seconds);
                break;
            case Step.marchTimeout, Step.reset:
                reset(land);
                break;
            case Step.replenish:
                reinforce(land);
                break;
            case Step.ceaseFire:
                summonWitnesses(land);
                break;
            case Step.reckoning:
                land.sayText(king, 29_785); // "How simple it was to draw the great Tirion Fordring ..."
                land.castSpell(king, 53_210);
                land.castSpell(tirion, light);
                land.sayText(darion, 29_824); // "That day is not today..."
                sequence.after(Step.finish, 8.seconds);
                break;
            case Step.finish:
                finish(land);
                break;
            }
        }

        private void beginBattle(ref WorldMapContext land)
        {
            sequence.cancel(Step.marchTimeout);
            stage = Stage.battle;
            land.worldState(3605, 1);
            land.sayText(darion, 29_699); // "Soldiers of the Scourge, death knights of Acherus, ..."
            land.signal(darion, bolsterNearby);
            reinforce(land);
            sequence.every(Step.replenish, 24.seconds, 24.seconds);
            sequence.after(Step.ceaseFire, 300.seconds);
        }

        private void reinforce(ref WorldMapContext land)
        {
            static immutable uint[6] deathKnights = [29_199, 29_200, 29_185, 29_186, 29_190, 29_206];
            foreach (i; 0 .. scourge.length)
            {
                const y = chapel.y - 12 + 4 * cast(float) i;
                if (!land.alive(scourge[i]))
                    scourge[i] = land.summonPhased(deathKnights[i], Location(chapel.x + 14, y, chapel.z),
                        finalChapter, 90_000);
                if (!land.alive(defenders[i]))
                {
                    defenders[i] = land.summonPhased(i ? 29_174 : 29_176, Location(chapel.x - 12, y, chapel.z),
                        finalChapter, 90_000);
                    land.unitFlags(defenders[i], UnitFlag.immuneToPlayer, set: false);
                }
                if (scourge[i] && defenders[i])
                {
                    if (!land.victimOf(scourge[i]))
                        land.attack(scourge[i], defenders[i]);
                    if (!land.victimOf(defenders[i]))
                        land.attack(defenders[i], scourge[i]);
                }
            }
            land.castSpell(darion, 52_893);
        }

        private void summonWitnesses(ref WorldMapContext land)
        {
            sequence.cancel(Step.replenish);
            stage = Stage.epilogue;
            land.worldState(3605, 0);
            clearRanks(land);
            tirion = land.summonPhased(tirionEntry, Location(2283.90, -5287.91, 83.07), finalChapter, 90_000);
            alexandros = land.summonPhased(alexandrosEntry, Location(2281.20, -5257.40, 80.22), finalChapter, 26_000);
            youngDarion = land.summonPhased(youngDarionEntry, Location(2280.30, -5260.10, 80.60), finalChapter, 26_000);
            king = land.summonPhased(kingEntry, Location(2281.31, -5250.28, 79.32), finalChapter, 90_000);
            land.sayText(alexandros, 29_762); // "My son! My dear, beautiful boy!"
            land.sayText(youngDarion, 29_769); // "Father, you have returned!"
            land.castSpell(king, 52_233);
            sequence.after(Step.reckoning, 14.seconds);
        }

        private void finish(ref WorldMapContext land)
        {
            land.despawn(king);
            king = EntityRef.init;
            land.sayText(tirion, 29_848); // "The Argent Dawn and the Order of the Silver Hand ..."
            land.sayText(darion, 29_851); // "So too do the Knights of the Ebon Blade. ..."
            land.signal(darion, creditNearby);
            stage = Stage.completed;
            sequence.after(Step.reset, 120.seconds);
        }

        private void clearRanks(ref WorldMapContext land)
        {
            foreach (ref unit; scourge[])
            {
                if (unit)
                    land.despawn(unit);
                unit = EntityRef.init;
            }
            foreach (ref unit; defenders[])
            {
                if (unit)
                    land.despawn(unit);
                unit = EntityRef.init;
            }
        }

        private void reset(ref WorldMapContext land)
        {
            sequence.clear();
            land.worldState(3605, 0);
            clearRanks(land);
            land.despawn(tirion);
            land.despawn(alexandros);
            land.despawn(youngDarion);
            land.despawn(king);
            land.moveTo(darion, encampment, 0, run: true);
            stage = Stage.idle;
            darion = tirion = king = alexandros = youngDarion = EntityRef.init;
        }
    }
}
