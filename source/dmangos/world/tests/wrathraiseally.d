/// 3.3.5a's Raise Ally: offered to a dead ally, who accepts and plays the ghoul until it dies, its time is up or the
/// player comes back.
module dmangos.world.tests.wrathraiseally;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import core.time : msecs, seconds;
import std.algorithm.searching : any;
import std.typecons : No;
import dmangos.protocol.death : ClientResurrectResponse;
import dmangos.world.character.player : DeathState;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.spells.casting : SpellCastResult;
import dmangos.world.tests.realspelltests : haveRealData, RealWorld;

unittest
{
    if (!haveRealData())
        return;
    enum uint raiseAlly = 61_999, risenAlly = 30_230, claw = 62_225;
    enum ubyte deathKnight = 6, priest = 5;
    auto w = RealWorld.make(20_261_217, true);
    auto knightClient = w.character(701, "Thassarian", deathKnight, 80, [raiseAlly]);
    auto allyClient = w.character(702, "Fallen", priest, 80, []);
    auto knight = knightClient.session.character, ally = allyClient.session.character;
    void run(int s)
    {
        foreach (_; 0 .. s * 4)
        {
            w.now += 250.msecs;
            w.context.update(w.now);
        }
    }

    assert(w.castAt(knightClient, raiseAlly, ally.state.guid) != SpellCastResult.ok, "the ally lives");

    void raise()
    {
        knight.spells.cooldowns.clear(raiseAlly);
        foreach (power; 0 .. 7)
            knight.state.values.setPower(power, knight.state.values.maxPower(power));
        allyClient.read();
        assert(w.castAt(knightClient, raiseAlly, ally.state.guid) == SpellCastResult.ok);
        run(1);
        assert(allyClient.read().any!(p => p.opcode == Opcode.SMSG_RESURRECT_REQUEST), "asked");
        assert(!ally.pets.playsGhoul);
        allyClient.write(Opcode.CMSG_RESURRECT_RESPONSE, ClientResurrectResponse(knight.state.guid, 1));
        assert(ally.pets.playsGhoul && ally.state.deathState == DeathState.corpse, "dead, and a ghoul");
        assert(allyClient.read().any!(p => p.opcode == Opcode.SMSG_PET_SPELLS));
    }

    ally.state.values.setHealth(0);
    ally.death.playerDied(No.byCreature);
    run(1);
    raise();
    auto ghoul = ally.pets.charmed;
    assert(ghoul.template_.entry == risenAlly && ghoul.values.level == 80 && ghoul.petData.knows(claw));
    assert(ally.pets.activeMover == ghoul.guid);
    run(310);
    assert(!ally.pets.playsGhoul && ally.pets.activeMover == 0 && ally.state.deathState == DeathState.corpse,
        "its five minutes are up");

    raise();
    ally.death.bringBack(1);
    run(1);
    assert(!ally.pets.playsGhoul && ally.state.deathState == DeathState.alive && knight.guardians.ownGuardians.length == 0);
}
