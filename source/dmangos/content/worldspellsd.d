/**
 * Spell scripts of the world DB found in every version's world that wait on the engine's summon hook and on knowing
 * a spell's first cast from its triggered copies: the summons that stay where they came (land mines, target dummies,
 * portals, the Warp Storm), and Renataki's Thousand Blades; the battlegrounds' Restoration; wounds until healed;
 * Mingo's fortunes.
 *
 * Sources: what each spell is and does, Spell.dbc (1.12's and 2.4.3's; each id below is in both, the land mines
 * summoning by effect 42 in 1.12, 28 in 2.4.3); who casts it, the world DB (`item_def`, `creature_ai_event`,
 * `creature_spell_list`: Renataki's Thousand Blades at his victim); what the script does beyond the record,
 * CMaNGOS-tbc's scripts of these names (`spell_scripts.cpp`, `boss_renataki.cpp`: the behaviour reference).
 *
 * Done otherwise: Thousand Blades's further blades go at the players on Renataki's threat list, nine at most, not
 * those among them within the spell's reach only (a blade out of reach fails as its cast would).
 */
module dmangos.content.worldspellsd;

import dmangos.clientversion : isTbc;
import dmangos.scripting;

/**
 * The summons that stay where they come instead of following their summoner (CMaNGOS's `SetFollowMovement(false)`):
 * the Advanced Target Dummy (4072), the Goblin Land Mines (4100, 10837, 21688), the Dark Iron Land Mine (11802), the
 * Scarshield and Demon Portals (15125, 22372, 38876), the Felfire Portal (46875) and the Warp Storm (36577).
 */
@spell("spell_effect_summon_no_follow_movement")
struct SummonNoFollowMovement
{
    void on(ref SpellContext it, const ref SummonMade e)
    {
        it.followsOwner(e.summon, on: false);
    }
}

/**
 * Renataki's Thousand Blades (24649, at his victim): his own cast throws a blade too at up to nine others of those he
 * fights, players, at random (its script effect, effect 1, at himself); the blades thrown, triggered copies, throw no
 * more.
 */
@spell("spell_thousand_blades_renataki")
struct ThousandBladesRenataki
{
    enum uint thousandBlades = 24_649, blades = 9;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 1 || e.triggered || !e.caster.isCreature)
            return;
        const victim = it.victimOf(e.caster); // (effect 1 is at Renataki himself; the first blade at his victim)
        EntityRef[40] hated;
        EntityRef[40] others;
        size_t n;
        foreach (who; hated[0 .. it.threatListOf(e.caster, hated[])])
            if (who.isPlayer && who != victim && it.health(who))
                others[n++] = who;
        foreach (k; 0 .. n < blades ? n : blades) // nine of them at random
        {
            const pick = k + it.random(cast(uint)(n - k));
            const who = others[pick];
            others[pick] = others[k];
            others[k] = who;
            it.castSpell(e.caster, thousandBlades, who, triggered: true);
        }
    }
}

/**
 * The battlegrounds' Restoration (the leaf, 23493; Alterac Valley's, 24379): an aura whose tick names no spell. Each
 * second a tenth of its bearer's health and mana (ten ticks: the whole), as CMaNGOS and TrinityCore both have it.
 */
@spell("spell_battleground_restoration") @spellIds(23_493, 24_379)
struct BattlegroundRestoration
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.consume();
        const most = it.maxHealth(e.target), now = it.health(e.target);
        if (!now)
            return;
        const healed = now + most / 10;
        it.setHealth(e.target, healed < most ? healed : most);
        if (const mana = it.maxPower(e.target, Power.mana))
            it.energize(e.target, Power.mana, mana / 10);
    }
}

static if (isTbc) // and 3.3.5a
{
    /**
     * Wounds that "bleed profusely until fully healed" (Spell.dbc's tooltips): Grievous Wound (31956, 38801), Zul'jin's
     * Grievous Throw (43093); Gruul's kin's (38772) until healed past nine tenths.
     */
    @spell("spell_grievous_wound") @spellIds(31_956, 38_801, 43_093, 38_772)
    struct GrievousWound
    {
        void on(ref SpellContext it, const ref AuraHeartbeat e)
        {
            const enough = it.spellId == 38_772 ? 90 : 100;
            if (it.health(e.target) * 100UL >= it.maxHealth(e.target) * cast(ulong) enough)
                it.removeAura(e.target, it.spellId);
        }
    }

    /// Mingo's Fortune Generator (40802): one of twenty Bloodstained Fortunes.
    @spell("spell_mingos_fortune") @spellIds(40_802)
    struct MingosFortune
    {
        private enum uint firstSix = 32_688, theOthers = 32_700, fortunes = 20;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            const which = it.random(fortunes);
            it.giveItem(e.caster, which < 6 ? firstSix + which : theOthers + which - 6);
        }
    }
}
