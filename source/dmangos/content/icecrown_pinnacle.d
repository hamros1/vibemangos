/// The Battle for Crusaders' Pinnacle (13141): the Blessed Banner of the Crusade is planted, held against eight waves
/// of the Scourge and Halof the Deathbringer, and the pinnacle is won.
module dmangos.content.icecrown_pinnacle;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : seconds;

    @creature("npc_wrath_blessed_banner_of_the_crusade")
    struct BlessedBanner
    {
        private enum uint quest = 13_141, threatPulse = 58_113, spireVictory = 58_084;
        private static immutable uint[] blessings = [58_026, 60_597];
        private enum uint dalfors = 31_003, priest = 30_919, mason = 30_900, lichKing = 31_013;
        private enum uint drudge = 30_984, captain = 30_986, plaguebringer = 30_987, halof = 30_989;
        private enum uint torchSignal = 65_871; // (the mason's own event: it burns the place down)
        private enum uint staysMs = 600_000;
        private enum ubyte waves = 8;

        private enum : uint // broadcast texts
        {
            planted = 31_539, destroyed = 31_538, // the banner's
            byTheLight = 31_560, burnItDown = 31_561, letThemCome = 31_562, weveDoneIt = 31_573, // Dalfors's
            noSurvivors = 31_567, terribleCreations = 31_568, feast = 31_569, surrender = 31_570, // the Lich King's
        }

        /// Where the crusaders come from and stand, and where they fight or work.
        private struct Post { uint entry; Location from, first, then; }
        private static immutable Post[] posts = [
            { dalfors, Location(6458.7, 403.86, 490.5, 3.12), Location(6422.95, 423.34, 510.45), Location(6426.34, 420.52, 508.65) },
            { priest, Location(6462.03, 403.68, 489.72, 3.1), Location(6421.48, 423.58, 510.78, 5.74), Location(6421.48, 423.58, 510.78, 5.74) },
            { priest, Location(6463.97, 407.2, 489.24, 2.27), Location(6419.78, 421.4, 510.97, 5.74), Location(6419.78, 421.4, 510.97, 5.74) },
            { priest, Location(6464.37, 400.94, 489.19, 6.16), Location(6423.52, 425.78, 510.77, 5.74), Location(6423.52, 425.78, 510.77, 5.74) },
            { mason, Location(6462.93, 409.83, 489.39, 3.1), Location(6428.16, 421.96, 508.3), Location(6414.34, 454.9, 511.4, 2.9) },
            { mason, Location(6462.65, 405.67, 489.58, 2.94), Location(6426.25, 419.19, 508.22), Location(6415.01, 446.85, 511.4, 3.12) },
            { mason, Location(6462.65, 401.22, 489.6, 2.79), Location(6423.86, 416.6, 508.31), Location(6417.07, 438.82, 511.4, 3.67) },
        ];
        private static immutable Location[] stairs = [ // the Scourge's way up
            Location(6462.65, 401.22, 489.6, 2.79), Location(6462.93, 409.83, 489.39, 3.1), Location(6462.65, 405.67, 489.58, 2.94),
        ];

        enum Step : ubyte { arrive, look, burn, takePosts, torches, defy, wave, halofComes, end }
        Schedule!Step steps;
        private EntityRef[posts.length] crusaders;
        private ubyte wave;
        private bool won;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.creatureNearby(me.self.entry, 30))
                return me.despawn(); // one stands here already
            me.healthRegeneration(on: false);
            me.reactState(Reaction.passive);
            me.combatMovement(on: false);
            me.melee(on: false);
            foreach (blessing; blessings)
                me.castSelf(blessing, triggered: true);
            me.castSelf(threatPulse, triggered: true);
            me.sayText(planted);
            steps.after(Step.arrive, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.arrive:
                foreach (i, post; posts)
                {
                    crusaders[i] = me.summon(post.entry, post.from, staysMs);
                    me.moveCreature(crusaders[i], post.first, 0, run: true);
                }
                steps.after(Step.look, 15.seconds);
                break;
            case Step.look:
                me.sayAs(crusaders[0], byTheLight);
                steps.after(Step.burn, 5.seconds);
                break;
            case Step.burn:
                me.sayAs(crusaders[0], burnItDown);
                steps.after(Step.takePosts, 5.seconds);
                break;
            case Step.takePosts:
                foreach (i, post; posts)
                    me.moveCreature(crusaders[i], post.then, 0, run: true);
                steps.after(Step.defy, 5.seconds);
                steps.after(Step.torches, 15.seconds);
                break;
            case Step.torches:
                foreach (i, post; posts)
                    if (post.entry == mason)
                        me.aiEvent(crusaders[i], torchSignal);
                break;
            case Step.defy:
                lichKingSays(me, noSurvivors);
                me.sayAs(crusaders[0], letThemCome);
                steps.after(Step.wave, 1.seconds);
                break;
            case Step.wave:
                sendWave(me);
                steps.after(wave < waves ? Step.wave : Step.halofComes, (10 + me.random(11)).seconds);
                break;
            case Step.halofComes:
                lichKingSays(me, surrender);
                send(me, drudge, 1);
                send(me, drudge, 2);
                send(me, halof, 0);
                break;
            case Step.end:
                sendAllAway(me);
                me.despawn();
                break;
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (e.summoned.entry != halof || e.gone || won)
                return;
            won = true;
            sendAway(me, [drudge, captain, plaguebringer]);
            me.castSelf(spireVictory, triggered: true);
            EntityRef[40] near;
            foreach (player; near[0 .. me.playersNearby(100, near[])])
                me.questEvent(player, quest);
            me.sayAs(crusaders[0], weveDoneIt);
            steps.after(Step.end, 10.seconds);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.sayText(destroyed);
            sendAllAway(me);
            me.despawn(5_000);
        }

        private void sendWave(ref CreatureContext me)
        {
            if (wave == 3)
                lichKingSays(me, terribleCreations);
            else if (wave == 6)
                lichKingSays(me, feast);
            ++wave;
            const pair = me.random(2) ? plaguebringer : captain;
            send(me, drudge, 0);
            send(me, pair, 1);
            send(me, pair, 2);
        }

        private void send(ref CreatureContext me, uint entry, size_t from)
        {
            me.summon(entry, stairs[from], staysMs, me.self);
        }

        private void lichKingSays(ref CreatureContext me, uint text)
        {
            if (const king = me.creatureNearby(lichKing, 100))
                me.sayAs(king, text);
        }

        private void sendAllAway(ref CreatureContext me)
        {
            sendAway(me, [dalfors, priest, mason, drudge, captain, plaguebringer, halof]);
        }

        private void sendAway(ref CreatureContext me, scope const uint[] entries)
        {
            EntityRef[40] found;
            foreach (entry; entries)
                foreach (creature; found[0 .. me.creaturesNearby(entry, 150, found[])])
                    me.despawn(creature);
        }
    }
}
