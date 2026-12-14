/**
 * The guards of the cities and the starting lands (ScriptDevAI's `guards` and `guard_ai`): killed by a
 * player, a guard has its zone told it is under attack; Orgrimmar's grunts answer the emotes of the Horde; at
 * Hallow's End the guards of the fire brigades' practice grounds (Goldshire, Kharanos, Razor Hill, Brill,
 * Falconwing Square, Azure Watch) light the practice fires again once players have put them all out.
 * (Stormwind's guards are in `dmangos.content.npcs`; Shattrath's Aldor and Scryer guards in
 * `dmangos.content.tbcguards`; the contested towns' bruisers keep their EventAI: its ranged mode, Cenarion Hold's
 * stealth detection and summoning, which a script would replace.)
 *
 * Facts for the practice grounds from CMaNGOS-tbc's `guards.cpp` (`guard_hallows_end_helper`: the 65 yards, the
 * three seconds, the places they walk to), the world DB (the fires' entry 23537, the guards' words 23342 and their
 * Hallow's End texts, `npc_text` 12119 and 60004 to 60008) and 2.4.3's Spell.dbc (42074 a lit fire's aura, 43711
 * the guard's fire setting). The fires themselves (their spreading, their buckets, the fire 43711 sets) are their
 * own scripts'. Done otherwise: a guard knows Hallow's End by the holiday and fires about it, not by its spawn's
 * event data.
 */
module dmangos.content.guards;

import dmangos.scripting;

/// What every guard does (`guardAI`): its death at a player's hand puts its zone under attack.
@creature("guard_bluffwatcher", "guard_darnassus", "guard_ironforge", "guard_mulgore", "guard_teldrassil",
    "guard_tirisfal", "guard_undercity",
    // 2.4.3's: the draenei's and the blood elves' capitals, and Shattrath's
    "guard_exodar", "guard_silvermoon", "guard_shattrath")
struct Guard
{
    void on(ref CreatureContext me, const ref Died e)
    {
        guardDied(me, e);
    }
}

/// An Orgrimmar grunt: a guard who answers a Horde player's emotes.
@creature("guard_orgrimmar")
struct GuardOrgrimmar
{
    enum uint factionOrgrimmar = 76;

    void on(ref CreatureContext me, const ref Died e)
    {
        guardDied(me, e);
    }

    void on(ref CreatureContext me, const ref EmoteReceived e)
    {
        if (me.standingOf(e.player, factionOrgrimmar) >= Standing.neutral) // one of the Horde
            replyToEmote(me, e.textEmote);
    }
}

/**
 * A guard of a fire brigade's practice ground (Goldshire's, Kharanos's, Razor Hill's, Brill's, Falconwing Square's,
 * Azure Watch's): a guard like the others; at Hallow's End, when every practice fire within 65 yards is out, it
 * says so, walks to the fires (where they are not at hand), sets them alight again one at a time three seconds
 * apart, and goes back to its post. Spoken to then, it tells of the practice.
 */
@creature("guard_dunmorogh", "guard_durotar", "guard_elwynnforest", "guard_azuremyst", "guard_eversong",
    "guard_hallows_end_helper")
struct FireBrigadeGuard
{
    enum uint hallowsEnd = 324, practiceFire = 23_537, litFire = 42_074, startFireTest = 43_711;
    enum float firesWithin = 65;
    enum uint pointFires = 1, pointPost = 2;

    // own timers: its look at the fires every three seconds, its fires set three seconds apart.
    enum Step : ubyte { look, relight }
    Schedule!Step steps;
    Location post;
    ubyte fires, relit;
    bool relighting, walked; /// walked: it went to the fires, and goes back to its post after

    void on(ref CreatureContext me, const ref Spawned e)
    {
        post = me.location;
        relighting = false;
        steps.after(Step.look, 3.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        relighting = false;
        steps.clear();
        steps.after(Step.look, 3.seconds);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        guardDied(me, e);
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        const text = practiceText(me.entryOf(me.self));
        if (!text || !me.holidayActive(hallowsEnd) || !me.creatureNearby(practiceFire, firesWithin))
            return;
        me.consume();
        GossipMenu menu;
        me.sendGossip(e.player, text, menu);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == pointFires && relighting)
            steps.after(Step.relight, 5.seconds);
        else if (e.point == pointPost)
            steps.after(Step.look, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.look: look(me); break;
        case Step.relight:
            me.castSelf(startFireTest, triggered: true);
            if (++relit < fires)
            {
                steps.after(Step.relight, 3.seconds);
                break;
            }
            relighting = false;
            if (walked)
                me.moveTo(post, pointPost);
            else
                steps.after(Step.look, 3.seconds);
            break;
        }
    }

    /// Every fire about it out: it sets them alight again.
    private void look(ref CreatureContext me)
    {
        steps.after(Step.look, 3.seconds);
        if (me.inCombat || !me.holidayActive(hallowsEnd))
            return;
        EntityRef[16] found;
        const n = me.creaturesNearby(practiceFire, firesWithin, found[]);
        if (n == 0)
            return;
        foreach (fire; found[0 .. n])
            if (me.hasAura(fire, litFire))
                return;
        steps.clear();
        relighting = true;
        fires = cast(ubyte) n;
        relit = 0;
        me.sayText(23_342); // "Well done!  We'll be ready when the real fires begin!"
        Location fireside;
        walked = firesideOf(me.entryOf(me.self), fireside);
        if (walked)
            me.moveTo(fireside, pointFires, run: true);
        else
            steps.after(Step.relight, 5.seconds);
    }

    /// Where a guard of `entry` stands to set the fires, if its post is not near enough.
    static bool firesideOf(uint entry, out Location at) pure nothrow @nogc @safe
    {
        switch (entry)
        {
        case 1423: at = Location(-9331.729f, 50.873886f, 60.544579f, 0.261875f); return true; // Stormwind Guard
        case 727: at = Location(-5755.2036f, -504.95849f, 397.72644f, 4.769157f); return true; // Ironforge Mountaineer
        case 5953: at = Location(277.6265f, -4563.144f, 24.1798f, 5.736432f); return true; // Razor Hill Grunt
        case 24_491: at = Location(2242.474f, 474.683f, 36.0789f, 3.351452f); return true; // Deathguard Florence
        default: return false;
        }
    }

    /// What a guard of `entry` says of the practice (its `npc_text`); 0 for none.
    static uint practiceText(uint entry) pure nothrow @nogc @safe
    {
        switch (entry)
        {
        case 1423: return 12_119;  // "We set up this area to practice fire fighting. ..."
        case 5953: return 60_004;  // "Here we practice fire fighting techniques.  Honor to the horde!"
        case 24_491: return 60_005; // "Here we practice fire fighting techniques.  Power to the Forsaken!"
        case 16_221: return 60_006; // "Here we practice fire fighting techniques."
        case 727: return 60_007;   // "If you're looking to practice fire fighting, this is the place. ..."
        case 18_038: return 60_008; // "We set up this area to practice fire fighting. ..."
        default: return 0;
        }
    }
}

/// A guard killed by a player (or a player's pet): its zone is under attack.
void guardDied(ref CreatureContext me, const ref Died e)
{
    if (e.killer)
        me.zoneUnderAttack(e.killer);
}

/// A guard's answer to a text emote (`DoReplyToTextEmote`): a bow for a kiss, a wave back, a salute
/// back, a flex for the shy, a point at the rude and the chicken.
void replyToEmote(ref CreatureContext me, uint textEmote)
{
    enum : uint { textChicken = 22, textKiss = 58, textRude = 77, textSalute = 78, textShy = 84, textWave = 101 }
    enum : uint { emoteBow = 2, emoteWave = 3, emoteFlex = 23, emotePoint = 25, emoteSalute = 66 }
    switch (textEmote)
    {
    case textKiss: me.emote(emoteBow); break;
    case textWave: me.emote(emoteWave); break;
    case textSalute: me.emote(emoteSalute); break;
    case textShy: me.emote(emoteFlex); break;
    case textRude, textChicken: me.emote(emotePoint); break;
    default: break;
    }
}

unittest
{
    import dmangos.content.kalimdortesting;

    alias self = dmangos.content.guards;

    auto grunt = Driven!self("guard_orgrimmar", 3296);
    grunt.raise(EmoteReceived(hero, 101));
    assert(grunt.host.has("emote 3"));
    grunt.host.standings[GuardOrgrimmar.factionOrgrimmar] = Standing.hated;
    grunt.raise(EmoteReceived(hero, 58));
    assert(!grunt.host.has("emote 2"), "not for the Alliance");
    grunt.raise(Died(hero));
    assert(grunt.host.has("zone under attack"));

    auto bluff = Driven!self("guard_bluffwatcher", 3084);
    bluff.raise(Died(EntityRef.init));
    assert(!bluff.host.has("zone under attack"), "nobody's kill");
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;

    // Razor Hill at Hallow's End: the fires all out, the grunt walks to them and sets them alight again.
    auto grunt = Driven!(dmangos.content.guards).make("guard_durotar");
    grunt.host.me = creatureRef(5953); // a Razor Hill Grunt
    grunt.host.nearby[FireBrigadeGuard.practiceFire] = creatureRef(FireBrigadeGuard.practiceFire);
    grunt.host.crowds[FireBrigadeGuard.practiceFire] = [creatureRef(FireBrigadeGuard.practiceFire)];
    grunt.raise(Spawned());
    grunt.tick(3000);
    assert(!grunt.host.did("text 23342"), "not Hallow's End");
    grunt.host.holidays[FireBrigadeGuard.hallowsEnd] = true;
    grunt.tick(3000);
    assert(grunt.host.did("text 23342"));
    grunt.raise(MovementDone(FireBrigadeGuard.pointFires));
    grunt.tick(5000);
    assert(grunt.host.did("cast 43711"));
    assert(grunt.host.lastPoint == FireBrigadeGuard.pointPost, "back to its post");
}
