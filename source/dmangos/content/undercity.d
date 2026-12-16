/**
 * Undercity: Lady Sylvanas Windrunner's Lament of the Highborne, played for the player who brought her the
 * ambassador's report ("Journey to Undercity", 9180).
 *
 * Facts from CMaNGOS-tbc's `undercity.cpp` (its beats, places and lines), the world DB and 2.4.3's Spell.dbc (the
 * Lament's spells, 36568, 37090 and 37099, are there).
 */
module dmangos.content.undercity;

import dmangos.scripting;
import std.math : cos, sin, sqrt;

/**
 * Lady Sylvanas Windrunner: the quest turned in, she looks at the necklace and sings; the ambassador's whisper,
 * four Highborne Lamenters rising about her, ribbons of souls every two seconds; near three minutes on, her word,
 * she kneels, picks up the amulet and stands.
 */
@creature("npc_lady_sylvanas_windrunner")
struct LadySylvanasWindrunner
{
    enum uint quest = 9180, ambassador = 16_287, lamenter = 21_628, bunny = 21_641;
    static immutable Location[4] lamenters = [Location(1286.178f, 312.7989f, -61.15427f, 0.594699f),
        Location(1287.959f, 311.5340f, -61.26538f, 1.140551f), Location(1290.516f, 311.1839f, -61.20983f, 1.521469f),
        Location(1292.552f, 311.8947f, -61.07092f, 1.953438f)];
    // own timers: the Lament's beats (the ambassador at 3 seconds, the Highborne at 10, a ribbon each 2, the end at
    // 172.5) and her kneeling after.
    enum Step : ubyte { whisper, highborne, ribbon, end, kneel, stand }
    Schedule!Step steps;
    EntityRef player;
    bool singing;

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        if (e.quest != quest || singing)
            return;
        singing = true;
        player = e.player;
        // "%s looks down at the discarded necklace. In her sadness, the lady incants a glamour, ..."
        me.say(-1_000_193);
        me.castSelf(36_568); // Lament of the Highborne: Sylvanas Cast
        steps.after(Step.whisper, 3.seconds);
        steps.after(Step.highborne, 10.seconds);
        steps.after(Step.end, 172_500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.whisper:
            if (const a = me.creatureNearby(ambassador, 50))
                // "That could have gone better, $n. Come, I have something for you."
                me.sayOther(a, -1_001_277, player);
            break;
        case Step.highborne:
            const here = me.location;
            foreach (at; lamenters)
                if (const h = me.summon(lamenter, at, 155_000))
                {
                    me.castAs(h, 37_090, h); // Lament of the Highborne: Highborne Aura
                    const dx = at.x - here.x, dy = at.y - here.y, d = sqrt(dx * dx + dy * dy);
                    const k = d > 1 ? 1 / d : 0;
                    me.moveCreature(h, Location(here.x + dx * k, here.y + dy * k, here.z + 5), 0);
                }
            steps.after(Step.ribbon, 2.seconds);
            break;
        case Step.ribbon:
            if (!singing)
                return;
            const here = me.location;
            const angle = me.random(628) / 100.0f, range = me.random(2000) / 100.0f;
            if (const b = me.summon(bunny, Location(here.x + range * cos(angle), here.y + range * sin(angle),
                    here.z + 15), 3000))
                me.castAs(b, 37_099, b); // Lament of the Highborne: Ribbon of Souls
            steps.after(Step.ribbon, 2.seconds);
            break;
        case Step.end:
            me.say(-1_000_196); // "Belore..."
            steps.after(Step.kneel, 3.seconds);
            break;
        case Step.kneel:
            me.standState(StandState.kneel);
            me.say(-1_000_197); // "Sighing, %s kneels down and picks up the amulet."
            steps.after(Step.stand, 4.seconds);
            break;
        case Step.stand:
            singing = false;
            me.standState(StandState.stand);
            break;
        }
    }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;

    auto sylvanas = Driven!(dmangos.content.undercity).make("npc_lady_sylvanas_windrunner");
    sylvanas.host.nearby[16_287] = creatureRef(16_287);
    sylvanas.raise(QuestRewarded(sylvanas.host.player, 9180));
    sylvanas.tick(12_000);
    assert(sylvanas.host.did("cast 36568") && sylvanas.host.did("say of 16287 -1001277"));
    assert(sylvanas.host.did("cast as 21628 37090") && sylvanas.host.did("cast as 21641 37099"));
    sylvanas.tick(170_000);
    assert(sylvanas.host.did("say -1000196") && sylvanas.host.did("stand 8") && sylvanas.host.did("stand 0"));
}
