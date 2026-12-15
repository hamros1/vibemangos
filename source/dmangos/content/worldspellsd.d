/**
 * Spell scripts of the world DB found in every version's world that wait on the engine's summon hook and on knowing
 * a spell's first cast from its triggered copies: the summons that stay where they came (land mines, target dummies,
 * portals, the Warp Storm), and Renataki's Thousand Blades.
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
