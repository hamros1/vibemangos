/**
 * Elwynn Forest: Marshal Haggard's Chest, whose emptying brings the Forlorn Spirit on its looter if it is not about.
 *
 * Facts from CMaNGOS-tbc's `elwynn_forest.cpp` (the spirit's place and time) and the world DB.
 */
module dmangos.content.elwynn;

import dmangos.scripting;

/// Marshal Haggard's Chest: emptied with no living Forlorn Spirit within 20 yards, the spirit rises by the house
/// and attacks the looter (gone five minutes out of a fight).
@gameObject("go_marshal_haggards_chest")
struct MarshalHaggardsChest
{
    enum uint forlornSpirit = 2044;

    void on(ref GameObjectContext it, const ref Looted e)
    {
        if (!e.player || it.creatureNearby(forlornSpirit, 20))
            return;
        it.summon(forlornSpirit, Location(-9553.513f, -1430.542f, 62.377f, 4.6077f), 300_000, e.player);
    }
}

unittest
{
    import dmangos.content.kalimdortesting : DrivenObject, creatureRef, hero;

    auto chest = DrivenObject!(dmangos.content.elwynn)("go_marshal_haggards_chest", 1562);
    chest.raise(Looted(hero));
    assert(chest.host.has("summon 2044"));
    chest.host.did = null;
    chest.host.nearby[2044] = creatureRef(2044);
    chest.raise(Looted(hero));
    assert(!chest.host.has("summon 2044"));
}
