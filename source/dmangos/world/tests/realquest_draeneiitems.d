/// The real Azuremyst and Bloodmyst quest items in both client builds.
module dmangos.world.tests.realquest_draeneiitems;

version (unittest):

import dmangos.clientversion : byVersion;

static if (byVersion!(0, 1, 1))
unittest
{
    import core.time : msecs, seconds;
    import std.format : format;
    import dmangos.protocol.spell : SpellTargets, TargetFlags;
    import dmangos.scripting.api : Reaction;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;

    if (!haveRealData())
        return;

    enum uint outland = 530;
    enum ubyte draenei = 11;
    struct QuestItem
    {
        uint quest, giver, item, spell, original, changed, other;
        uint cooldownMs;
    }
    static immutable visits = [
        QuestItem(9303, 16_535, 22_962, 29_528, 16_518, 16_534, 16_517, 5_000),
        QuestItem(9629, 17_434, 23_995, 30_877, 17_326, 17_654, 17_325, 1_000),
    ];
    foreach (ref job; visits)
    {
        const at = spawnOf(outland, job.giver);
        auto visit = new Scene(outland, at, [classWarrior], 20, race: draenei);
        assert(visit.w.context.spellScript(job.spell), format!"quest %s has its native item script"(job.quest));
        visit.clear(at, 50, [job.giver]);
        assert(visit.takeQuest(visit.the(job.giver), job.quest, seedQuestItems: false));
        assert(visit.heroes[0].session.character.state.inventory.count(job.item) == 1,
            "the quest giver supplies the item during normal quest acceptance");
        const near = Position(at.x + 5, at.y, at.z);
        uint credit() { return visit.hero().questStatus[job.quest].mobCount[0]; }

        auto wrong = visit.summon(job.other, near);
        visit.useCarriedItem(job.item, SpellTargets(TargetFlags.unit, wrong.guid), job.spell);
        visit.run(5.seconds);
        assert(!credit() && wrong.template_.entry == job.other);
        visit.kill(wrong);

        foreach (step; 1 .. 7)
        {
            auto target = visit.summon(job.original, near);
            // The item needs a full channel. Keep the target still while measuring the spell.
            target.ai.hostReactState(Reaction.passive);
            auto targets = SpellTargets(TargetFlags.unit, target.guid);
            visit.forget();
            const result = visit.useCarriedItem(job.item, targets, job.spell);
            auto aura = target.auras.find(job.spell, visit.hero().guid);
            if (job.quest == 9303)
            {
                const castOn = visit.casts.length ? visit.casts[$ - 1].selectedTargets() : null;
                assert(aura, format!"inoculation %s: cast result %s targets %s, expected %s; %s"(
                    step, result, castOn, target.guid, visit.seen()));
                assert(aura.period[0] == 3_000 && aura.duration == 3_000,
                    format!"native inoculation period %s and duration %s"(aura.period[0], aura.duration));
            }
            assert(visit.runUntil(() => target.template_.entry == job.changed && credit() == step, 6.seconds),
                format!"quest %s: item result %s, creature %s (%s health), credit %s/%s, aura %s ms with %s ticks\n%s"(
                    job.quest, result, target.template_.entry, target.values.health, credit(), step,
                    aura ? aura.duration : 0, aura ? aura.tickNumber(0) : 0, visit.seen()));
            visit.run(job.cooldownMs.msecs);
            if (step == 1)
            {
                visit.useCarriedItem(job.item, targets, job.spell);
                visit.run((job.cooldownMs + 3_000).msecs);
                assert(credit() == 1, format!"quest %s cannot count the same treated creature twice"(job.quest));
            }
        }
        assert(visit.questState(job.quest) == QuestState.complete);
    }
}
