/// The hunters' quests "Taming the Beast" (in every version): the rod's spell channels, and as it runs to its end ("If
/// you lose the beast's attention for any reason, the taming process will fail") the hunter has
/// tamed the beast by its second spell, which completes the quest.
module dmangos.content.tamingrods;

import dmangos.clientversion : isTbc;
import dmangos.scripting;

private immutable uint[2][] rods = [
    [19_548, 19_597], // Ice Claw Bear
    [19_674, 19_677], // Large Crag Boar
    [19_687, 19_676], // Snow Leopard
    [19_688, 19_678], // Adult Plainstrider
    [19_689, 19_679], // Prairie Stalker
    [19_692, 19_680], // Swoop
    [19_693, 19_684], // Webwood Lurker
    [19_694, 19_681], // Dire Mottled Boar
    [19_696, 19_682], // Surf Crawler
    [19_697, 19_683], // Armored Scorpid
    [19_699, 19_685], // Nightsaber Stalker
    [19_700, 19_686], // Strigid Screecher
    [30_646, 30_647], // Barbed Crawler
    [30_653, 30_648], // Greater Timberstrider
    [30_654, 30_652], // Nightstalker
    [30_099, 30_100], // Crazed Dragonhawk
    [30_102, 30_103], // Elder Springpaw
    [30_105, 30_104], // Mistbat
];

private void tamed(ref SpellContext it, const ref AuraEnded e)
{
    if (!e.expired || !e.caster.isPlayer || !it.health(e.caster) || !it.health(e.target))
        return;
    foreach (ref rod; rods)
        if (rod[0] == it.spellId)
            it.castSpell(e.caster, rod[1], e.target);
}

///
@spell("spell_quest_taming_rod")
@spellIds(19_548, 19_674, 19_687, 19_688, 19_689, 19_692, 19_693, 19_694, 19_696, 19_697, 19_699, 19_700)
struct TamingRod
{
    void on(ref SpellContext it, const ref AuraEnded e) { tamed(it, e); }
}

static if (isTbc)
{
    /// The blood elves' and the draenei's.
    @spell("spell_quest_taming_rod_outland") @spellIds(30_646, 30_653, 30_654, 30_099, 30_102, 30_105)
    struct TamingRodOutland
    {
        void on(ref SpellContext it, const ref AuraEnded e) { tamed(it, e); }
    }
}
