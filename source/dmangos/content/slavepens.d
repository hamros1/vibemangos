/// The Slave Pens, build 8606. The three bosses' spell lists drive casts and cooldowns,
/// and Mennu's and Rokmar's EventAI supplies their lines. The January 2007 Guidecraft
/// account and WoWWiki revisions 1547436 and 1556429 describe the wards and aimed spray.
///
/// Naturalist Bite, after CMaNGOS-tbc's `instance_slave_pens`: his call from his cage as the first player comes by
/// (once a copy), and his two menus, caged and freed (the freeing is the world DB's gossip script; here the menu
/// follows the choice).
module dmangos.content.slavepens;

import dmangos.scripting;

private enum : uint { mennu = 17_941, rokmar = 17_991, quagmirran = 17_942,
    earthgrab = 18_176, stoneskin = 18_177, nova = 18_179, healingWard = 20_208 }
private enum bosses = [mennu, rokmar, quagmirran];
private enum uint naturalistBite = 17_893;
private enum Tag naturalistCalls = tag!"slavepens.naturalist_calls";

@instance("instance_slave_pens")
struct SlavePens
{
    enum Step : ubyte { arm, checkStoneskin, earthgrabPulse }
    Schedule!Step steps;
    EncounterState[3] fights;
    @transient EntityRef shaman;
    @transient EntityRef[] wards, pending;
    @transient EntityRef bite;
    @transient bool biteCalled; // (CMaNGOS keeps it unsaved too)

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id != naturalistCalls || biteCalled || !bite)
            return;
        biteCalled = true;
        // "Hey! Over here! Yeah, over here... I'm in this cage!!!"
        copy.say(bite, -1_547_000, EntityRef(cast(uint) e.value));
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        foreach (i, entry; bosses)
            if (e.id == entry) copy.answer(fights[i]);
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == mennu) shaman = e.creature;
        if (e.creature.entry == naturalistBite) bite = e.creature;
        if (!e.summoned) return;
        switch (e.creature.entry)
        {
        case earthgrab, stoneskin, nova, healingWard:
            wards ~= e.creature;
            pending ~= e.creature;
            steps.after(Step.arm, 100.msecs);
            break;
        default: break;
        }
    }

    void on(ref InstanceContext copy, Step step)
    {
        if (step == Step.checkStoneskin) { updateStoneskin(copy); return; }
        if (step == Step.earthgrabPulse)
        {
            foreach (ward; wards)
                if (ward.entry == earthgrab && copy.alive(ward)) copy.castSpell(ward, 31_983);
            return;
        }
        foreach (ward; pending)
        {
            switch (ward.entry)
            {
            case healingWard: copy.castSpell(ward, copy.heroic ? 38_799 : 34_978); break;
            case earthgrab:
                copy.castSpell(ward, 31_983);
                // WoWWiki records repeated roots. Their eight-second duration is the repeat estimate.
                steps.every(Step.earthgrabPulse, 8.seconds);
                break;
            case stoneskin: updateStoneskin(copy); break;
            default: break; // Corrupted Nova Totem's own EventAI handles its explosion.
            }
        }
        pending = null;
    }

    private void updateStoneskin(ref InstanceContext copy)
    {
        Location boss, totem;
        bool covered, living;
        if (!copy.locationOf(shaman, boss)) return;
        foreach (w; wards)
            if (w.entry == stoneskin && copy.alive(w) && copy.locationOf(w, totem))
            {
                living = true;
                covered |= boss.distanceSq(totem) <= 20 * 20; // SpellRadius.dbc, row 9
            }
        if (covered && !copy.hasAura(shaman, 31_986)) copy.castSpell(shaman, 31_986);
        else if (!covered) copy.removeAura(shaman, 31_986);
        if (living) steps.after(Step.checkStoneskin, 1.seconds);
    }

    private void setState(ref InstanceContext copy, uint entry, EncounterState state)
    {
        foreach (i, boss; bosses)
        {
            if (boss != entry || fights[i] == EncounterState.done) continue;
            fights[i] = state;
            if (boss == mennu && state != EncounterState.inProgress)
            {
                foreach (ward; wards) copy.despawn(ward);
                wards = pending = null;
                steps.clear();
                copy.removeAura(shaman, 31_986);
            }
            copy.checkpoint();
        }
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        setState(copy, e.creature.entry, EncounterState.inProgress);
    }
    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        setState(copy, e.creature.entry, EncounterState.failed);
    }
    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        setState(copy, e.creature.entry, EncounterState.done);
    }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        foreach (i, entry; bosses)
            if (fights[i] == EncounterState.inProgress)
                setState(copy, entry, copy.entryKilled(entry) ? EncounterState.done : EncounterState.failed);
    }
}

/// Naturalist Bite's cage, its trigger: his call, once a copy.
@areaTrigger("at_naturalist_bite")
struct NaturalistBiteTrigger
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        at.signalDungeon(naturalistCalls, cast(int) e.player.guid);
    }
}

/// Naturalist Bite: his menu caged (7520), and his boon's once freed (7540).
@creature("npc_naturalist_bite")
struct NaturalistBite
{
    bool freed;

    void on(ref CreatureContext me, const ref Spawned e) { freed = false; }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.gossipMenu(e.player, freed ? 7540 : 7520);
        me.consume();
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (e.menu == 7520) // "Alright, Bite, I'll let you out." (its gossip script frees him)
            freed = true;
    }
}

// Build 8606: Acid Spray marks the player with effect zero. Effect one triggers
// the cone from Quagmirran, whose facing can change during the channel.
immutable SpellRule[] spellRules = [SpellRule(38_153, channelPulseEffect: 1, facesTaunter: true)];
