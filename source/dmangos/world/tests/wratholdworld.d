/// Content of 1.12 that 3.3.5a still has, played there with its own data.
module dmangos.world.tests.wratholdworld;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import core.time : msecs, seconds;
import dmangos.world.character.quests : QuestState;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.casting : SpellTargets, TargetFlags;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

/// The Battle of Darrowshire (5721): the Relic Bundle starts it, Horgus and the Captain corrupted fall, and Joseph's
/// forgiveness completes it.
unittest
{
    if (!haveRealData())
        return;
    enum uint battle = 5721, relics = 15_209, defender = 10_948, horgus = 10_946, captain = 10_937,
        corrupted = 10_938, joseph = 10_936;
    auto s = new Scene(0, Position(1439.81f, -3702.22f, 77.12f), [classPaladin], 80, withTerrain: true);
    s.giveQuest(battle);
    s.useCarriedItem(relics, SpellTargets(TargetFlags.self));
    assert(s.runUntil(() => s.find(defender) !is null, 20.seconds), "the bundle starts the battle\n" ~ s.seen());

    bool waitFor(uint entry, uint limit)
    {
        return s.runUntil({
            foreach (attacker; [10_951u, 10_952, 10_953, 10_954])
                foreach (enemy; s.all(attacker))
                    s.kill(enemy);
            return s.find(entry) !is null;
        }, limit.seconds, 1.seconds);
    }
    assert(waitFor(horgus, 250), "Horgus comes\n" ~ s.seen());
    s.kill(s.the(horgus));
    assert(waitFor(captain, 22), "Captain Redpath comes\n" ~ s.seen());
    assert(waitFor(corrupted, 360), "he is corrupted\n" ~ s.seen());
    s.kill(s.the(corrupted));
    assert(waitFor(joseph, 5), "Joseph is redeemed\n" ~ s.seen());
    auto father = s.the(joseph);
    s.moveHero(0, father.position);
    s.gossip(father, []);
    s.run(400.msecs);
    assert(s.questState(battle) == QuestState.complete, "Joseph's forgiveness completes the quest\n" ~ s.seen());
}
