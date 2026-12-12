/**
 * Hardcore's commands (`hardcore`), and the Forever Legacy System's `.legacy`: every player's, whatever
 * `allow_player_commands` says, sent by the Forever client patch's `/makgora` (`tools/forever/ui`) or typed as
 * `.makgora`.
 *
 * Mak'gora, the duel to the death (Blizzard, "Rules of Engagement: Classic Hardcore", 2023-06-28: "both parties must
 * read and acknowledge a warning message and type "I Agree" to begin", "death in a Duel to the Death is permanent"):
 * the challenger, its target selected, types `/makgora I Agree` (bare `/makgora` shows the warning); the one asked
 * gets a duel's request and accepts it with `/makgora I Agree` (the request's own Accept is refused till then). Its
 * last blow kills (`dmangos.world.combat.combathandlers`). The String of Ears it earns is not built: the notes'
 * least level is unsettled (10 or 19).
 *
 * Self-Found (patch 1.15.1: no trading, auction house or mail with other players; given up for good, never taken up
 * again): 1.12 has no creation screen's choice, so a level 1 character takes it up with `/selffound on`, and gives it
 * up with `/selffound leave` (Classic's Apprentice Watchers, who take it in the capitals, are not in 1.12's world). Its
 * Self-Found Adventurer buff is not shown: 1.12 has no such spell.
 */
module dmangos.world.gm.hardcore;

import std.typecons : No;
import std.uni : sicmp;
import dmangos.world.gm.call;
import dmangos.world.gm.commands : Rest;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.character.player : ExtraFlags;

/// What a Mak'gora's warning asks to be typed.
enum agreement = "I Agree";

/// How near the one challenged must be: the Duel spell's (7266) reach, 10 yards (`SpellRange.dbc` 7).
enum float duelRange = 10;

/// `.makgora [I Agree]`: a Mak'gora asked of the selected player, or (asked of this player) accepted.
@needs(Target.none)
Result handleMakgoraCommand(GmCall gm, PlayerDirectory players, Rest agreed = Rest.init)
{
    auto me = players.onlinePlayer(gm.name); // (the one who typed it: a duel of its own, asked or accepted)
    if (me is null || me.state is null)
        return Result.done;
    if (!gm.settings.hardcore)
    {
        gm.fail("Mak'gora is for Hardcore realms.");
        return Result.done;
    }
    const agrees = sicmp(agreed, agreement) == 0;
    if (auto duel = me.dueling.duel)
        if (duel.toTheDeath && duel.initiator != me.state.guid && !duel.startTimer && !duel.startTime)
        {
            if (!agrees)
                return warn(gm, "accept");
            duel.agreed = true;
            me.dueling.handleDuelAccepted();
            return Result.done;
        }
    auto other = gm.selectedPlayer(No.showError);
    if (other is null || other is me || other.map !is me.map)
    {
        gm.fail("Select another player to challenge to a Mak'gora.");
        return Result.done;
    }
    if (!me.state.alive || !other.state.alive)
    {
        gm.fail("Both must be alive.");
        return Result.done;
    }
    if (!agrees)
        return warn(gm, "challenge " ~ other.state.name);
    if (me.dueling.duel !is null || other.dueling.duel !is null)
    {
        gm.fail("One of you is in a duel already.");
        return Result.done;
    }
    if (me.state.position.distanceSq(other.state.position) > duelRange ^^ 2)
    {
        gm.fail(other.state.name ~ " is too far away.");
        return Result.done;
    }
    me.dueling.startDuel(other.state.guid, toTheDeath: true);
    other.redSystemMessage(me.state.name ~ " challenges you to a Mak'gora. Death in it is permanent. Type /makgora "
        ~ agreement ~ " to accept.");
    gm.ok("You challenge " ~ other.state.name ~ " to a Mak'gora.");
    return Result.done;
}

/// The warning (the one to `what`: "accept", "challenge <name>"), and what to type.
private Result warn(GmCall gm, string what)
{
    gm.fail("Death in a Mak'gora is permanent. Type /makgora " ~ agreement ~ " to " ~ what ~ ".");
    return Result.done;
}


/// `.selffound [on|leave]`: Self-Found taken up (at level 1), given up (for good), or said.
@needs(Target.none)
Result handleSelfFoundCommand(GmCall gm, PlayerDirectory players, Rest choice = Rest.init)
{
    auto me = players.onlinePlayer(gm.name);
    if (me is null || me.state is null)
        return Result.done;
    if (!gm.settings.hardcore)
    {
        gm.fail("Self-Found is for Hardcore realms.");
        return Result.done;
    }
    auto data = &me.state.data;
    if (sicmp(choice, "on") == 0 && !me.state.selfFound)
    {
        if (me.state.level > 1 || (data.extraFlags & ExtraFlags.selfFoundGivenUp))
            gm.fail("Self-Found is taken up at level 1 only, and never again once given up.");
        else
        {
            data.extraFlags |= ExtraFlags.selfFound;
            gm.say("You are Self-Found: you cannot trade, use the auction house, or mail other players.");
        }
    }
    else if (sicmp(choice, "leave") == 0 && me.state.selfFound)
    {
        data.extraFlags = (data.extraFlags & ~ExtraFlags.selfFound) | ExtraFlags.selfFoundGivenUp;
        gm.say("You are no longer Self-Found, and cannot become Self-Found again.");
    }
    else
        gm.say(me.state.selfFound ? "You are Self-Found. Type /selffound leave to give it up for good."
            : "You are not Self-Found. At level 1, type /selffound on to take it up.");
    return Result.done;
}

/**
 * A Mak'gora between two players without command permissions: warned until "I Agree", asked, the request's Accept
 * refused until the one asked agrees too, begun; the last blow kills, and the duel is over.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : any, canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects.updatefields : PLAYER_DUEL_ARBITER, PLAYER_DUEL_TEAM;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig settings) { settings.hardcore = true; });
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player);
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8948.0f, -132.49f, 83.53f, 3.14159f),
        AccountLevel.player);
    anduin.read();
    jaina.read();
    auto a = anduin.session.state, j = jaina.session.state;

    anduin.write(Opcode.CMSG_SET_SELECTION, ClientGuid(j.guid));
    anduin.say(".makgora");
    assert(systemMessages(anduin.read()).any!(m => m.canFind("Type /makgora I Agree to challenge Jaina")));
    assert(anduin.session.character.dueling.duel is null, "not before agreeing");
    anduin.say(".makgora I Agree");
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_DUEL_REQUESTED), "Jaina is asked");
    const flag = a.values.get!PLAYER_DUEL_ARBITER;
    ByteWriter accept;
    accept.put(flag);
    jaina.write(Opcode.CMSG_DUEL_ACCEPTED, accept.data);
    assert(systemMessages(jaina.read()).any!(m => m.canFind("Type /makgora I Agree to accept")));
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_DUEL_COUNTDOWN), "not accepted yet");
    jaina.say(".makgora I Agree");
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_DUEL_COUNTDOWN), "accepted");
    now += 3.seconds;
    anduin.session.update(50.msecs);
    assert(a.values.get!PLAYER_DUEL_TEAM == 1 && j.values.get!PLAYER_DUEL_TEAM == 2, "it has begun");

    MeleeDamage blow;
    blow.damage = 100_000;
    blow.outcome = MeleeHitOutcome.normal;
    jaina.session.character.unit.meleeHitBy(a.guid, blow);
    assert(j.deathState == DeathState.corpse && jaina.session.character.dueling.duel is null, "dead, and it is over");
    assert(anduin.session.character.dueling.duel is null);
}

/// Self-Found taken up at level 1: no trading, and saved; given up, never again.
unittest
{
    import std.algorithm.searching : any, canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig settings) { settings.hardcore = true; });
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player);
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8948.0f, -132.49f, 83.53f, 3.14159f),
        AccountLevel.player);
    anduin.read();
    jaina.read();
    auto a = anduin.session.state;
    assert(a.level == 1 && !a.selfFound);
    anduin.say(".selffound on");
    assert(a.selfFound && a.progress(0).extraFlags == ExtraFlags.selfFound, "taken up, and saved");
    anduin.read();

    jaina.write(Opcode.CMSG_INITIATE_TRADE, ClientGuid(a.guid));
    assert(systemMessages(jaina.read()).any!(m => m.canFind("cannot trade")), "no one trades with it");
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_TRADE_STATUS));

    anduin.say(".selffound leave");
    anduin.say(".selffound on");
    assert(!a.selfFound && (a.data.extraFlags & ExtraFlags.selfFoundGivenUp), "given up for good");
    assert(systemMessages(anduin.read()).any!(m => m.canFind("never again")));
}

/// `.legacy`: a Forever realm's Legacy Points and Challenges, done or not (`dmangos.world.character.legacy`).
@needs(Target.none)
Result handleLegacyCommand(GmCall gm, PlayerDirectory players)
{
    import dmangos.world.character.legacy : legacyLines, legacyRealm;

    auto me = players.onlinePlayer(gm.name);
    if (me is null || me.state is null)
        return Result.done;
    if (!legacyRealm(me))
    {
        gm.fail("The Legacy System is for Forever realms.");
        return Result.done;
    }
    foreach (line; legacyLines(me))
        gm.say(line);
    return Result.done;
}
