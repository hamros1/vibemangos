/**
 * The Midsummer Fire Festival (2.4.3): the bonfires of every zone and the capitals' flames, and the torch tossing
 * targets ("Torch Tossing", "More Torch Tossing").
 *
 * Facts from CMaNGOS-tbc's `midsummer_festival.cpp` (its art kit, its timer), the world DB (the bonfires' and flames'
 * script, the quests they finish: only "Desecrate this Fire!") and 2.4.3's Spell.dbc (each spell cast below is
 * there).
 * - A bonfire put in the world shows its fire (art kit 121).
 * - A player rewarded for desecrating it stamps it out (Stamp Out Bonfire, and its art kit's spell).
 * - The torch tossing target controller picks a new target every three seconds (Torch Target Picker).
 * Not done: the bonfire's bunnies (Summon Midsummer Bonfire Bunnies, a game object's own cast this engine has not);
 * the bonfires' state for their zones (CMaNGOS-tbc's world state, which no line of its scripts reads back); the art
 * kits' and the torch spells' own scripts (`spell_bonfire_artkit`, `spell_torch_target_picker`: spell scripts).
 */
module dmangos.content.midsummer;

import dmangos.scripting;

/// A Midsummer bonfire (or a capital's flame): lit when it comes into the world, stamped out by those who
/// desecrate it.
@gameObject("go_midsummer_bonfire")
struct MidsummerBonfire
{
    void on(ref GameObjectContext it, const ref Spawned e) { it.artKit(121); }

    void on(ref GameObjectContext it, const ref QuestRewarded e)
    {
        it.castSpell(e.player, 45_437, e.player, triggered: false); // Stamp Out Bonfire
        it.castSpell(e.player, 46_903, e.player, triggered: false); // Stamp Out Bonfire (Art Kit)
    }
}

/// The torch tossing target controller: a new target every three seconds.
@creature("npc_torch_tossing_bunny_controller")
struct TorchTossingController
{
    // own timers: out of any fight, all the time it is here.
    enum Step : ubyte { pick }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.pick, 3.seconds); }

    void on(ref CreatureContext me, Step step) { me.castSelf(45_907); } // Torch Target Picker
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto m = Driven!(dmangos.content.midsummer).make("npc_torch_tossing_bunny_controller");
    m.raise(Spawned());
    m.tick(3000);
    assert(m.host.did("cast 45907"), "a target picked");
}
