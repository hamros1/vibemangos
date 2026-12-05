/// The Slave Pens, build 8606. The three bosses' spell lists drive casts and cooldowns,
/// and Mennu's and Rokmar's EventAI supplies their lines. The January 2007 Guidecraft
/// account and WoWWiki revisions 1547436 and 1556429 describe the wards and aimed spray.
module dmangos.content.slavepens;

import dmangos.scripting;

private enum : uint { mennu = 17941, rokmar = 17991, quagmirran = 17942,
    earthgrab = 18176, stoneskin = 18177, nova = 18179, healingWard = 20208 }
private enum bosses = [mennu, rokmar, quagmirran];

@instance("instance_slave_pens")
struct SlavePens
{
    enum Step : ubyte { arm, checkStoneskin, earthgrabPulse }
    Schedule!Step steps;
    EncounterState[3] fights;
    @transient EntityRef shaman;
    @transient EntityRef[] wards, pending;

    void on(ref InstanceContext copy, const ref Asked e)
    {
        foreach (i, entry; bosses)
            if (e.id == entry) copy.answer(fights[i]);
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == mennu) shaman = e.creature;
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
                if (ward.entry == earthgrab && copy.alive(ward)) copy.castSpell(ward, 31983);
            return;
        }
        foreach (ward; pending)
        {
            switch (ward.entry)
            {
            case healingWard: copy.castSpell(ward, copy.heroic ? 38799 : 34978); break;
            case earthgrab:
                copy.castSpell(ward, 31983);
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
        if (covered && !copy.hasAura(shaman, 31986)) copy.castSpell(shaman, 31986);
        else if (!covered) copy.removeAura(shaman, 31986);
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
                copy.removeAura(shaman, 31986);
            }
            copy.checkpoint();
        }
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e) { setState(copy, e.creature.entry, EncounterState.inProgress); }
    void on(ref InstanceContext copy, const ref CreatureEvaded e) { setState(copy, e.creature.entry, EncounterState.failed); }
    void on(ref InstanceContext copy, const ref CreatureDied e) { setState(copy, e.creature.entry, EncounterState.done); }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        foreach (i, entry; bosses)
            if (fights[i] == EncounterState.inProgress)
                setState(copy, entry, copy.entryKilled(entry) ? EncounterState.done : EncounterState.failed);
    }
}

// Build 8606: Acid Spray marks the player with effect zero. Effect one triggers
// the cone from Quagmirran, whose facing can change during the channel.
immutable SpellRule[] spellRules = [SpellRule(38153, channelPulseEffect: 1, facesTaunter: true)];
