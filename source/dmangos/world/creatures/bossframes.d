/**
 * 3.3.5a's boss frames (patch 3.3.0): the health bars at the side of the screen, which a client shows for the creatures
 * the server names (`SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT`). Only some fights have them; which, and their order, as
 * TrinityCore 3.3.5's encounter scripts have it. (Valithria Dreamwalker and the gunships do not fight themselves: their
 * scripts show theirs, `bossFrame`.)
 */
module dmangos.world.creatures.bossframes;

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import dmangos.world.creatures.creature : Creature;

/// Whether a creature of `entry` has a boss frame, and its place among them.
bool hasBossFrame(uint entry, out ubyte order) pure nothrow @nogc @safe
{
    enum uint palehoof = 26_687, razorscale = 33_186, gormok = 34_796, icehowl = 34_797, dreadscale = 34_799,
        acidmaw = 35_144, valanar = 37_970, keleseth = 37_972, taldaram = 37_973, halion = 39_863,
        twilightHalion = 40_142, kalecgos = 24_850;
    switch (entry)
    {
    case palehoof, razorscale, gormok, icehowl, dreadscale, acidmaw, valanar, keleseth, taldaram, kalecgos:
        return true;
    case halion:
        order = 1;
        return true;
    case twilightHalion:
        order = 2;
        return true;
    default:
        return false;
    }
}

/// `creature` began or ended a fight: its frame, if it has one, for those who see it.
void showBossFrame(Creature creature, bool fighting)
{
    ubyte order;
    if (hasBossFrame(creature.spawn.entry, order))
        sendBossFrame(creature, fighting, order);
}

/// `creature`'s frame comes up, the `order`th, or goes.
void sendBossFrame(Creature creature, bool shown, ubyte order)
{
    import dmangos.protocol.instance : bossFrame;

    if (creature.map !is null)
        creature.map.sendToObservers(creature.guid, bossFrame(creature.guid, shown, order));
}

unittest
{
    ubyte order;
    assert(hasBossFrame(40_142, order) && order == 2);
    assert(!hasBossFrame(299, order));
}
