/**
 * Shartuul's Transporter (Blade's Edge Mountains, Ogri'la's demon-possessing event): the Crystalforged Darkrune
 * possesses the Felguard Degrader; its Smash Shield, eight times (or fewer, its damage high), breaks the warp-gate's
 * shield while fel imps and felhounds of the platform, turned and sent by the Legion Ring's lightning, fall on it;
 * Overseer Shartuul's whispers; the Doomguard Punisher comes for it and, brought down, takes the possession over
 * (Possession Transfer);
 * eight waves of gan'arg and mo'arg in three groups, the Shivan Assassin with the last, who comes for the Punisher and
 * takes it over in turn; then the warp-gate's lightning, Shartuul himself, his Eye of Shartuul, Dreadmaw out of the
 * fel cannon, the Fel Eye Stalks his Touch of Madness wakes, and his own fight. The demon dead in a wave or out of the
 * platform, or a boss sent home, and it is all reset. The possessed demons' bars (their ten control spells, each
 * at its button; the Shivan's by its aspect of flame, ice or shadow) and their spells: the crystal ones (Absorb Life,
 * Dive-Bomb, Chaos Strike) refused without the Charged Crystal Focus, Throw Axe, Super Jump, Fireball Barrage, the
 * Flying Attack Aura, Chaos Form, Cleansing Flame, Death Blast, Iceblast; the portable fel cannon built.
 *
 * Facts from CMaNGOS-tbc's `shartuul_transporter.cpp` and `world_outland.cpp` (its order, timers, places, the
 * waves' groups by spawn, the platform's corners, the lines), the world DB (spawns, texts, the possession spells'
 * targets, the demons' control spells by set) and 2.4.3's client data (Spell.dbc: each spell cast below is there;
 * WorldStateUI.dbc: the shield's frame, world states 3054 and 3055 in area 4008). The continent's part is
 * `ShartuulEvent`, a component of `dmangos.content.outlandmap`'s script; the creatures', events' and spells' parts
 * are here.
 * Done otherwise: a reset or a possession passed on sends the spawned demons away to come back in their respawn time
 * (CMaNGOS-tbc brings them back at once, which a continent's script here cannot); the waves of the Punisher's phase
 * are its three groups (CMaNGOS-tbc's generic waves between them find no free gan'arg: all twelve are in the groups);
 * Death Blast's mending is five times Siphon Life's Spell.dbc amount (CMaNGOS-tbc reads the aura's, the same for a
 * creature's); Iceblast breaks Icy Leap's root (CMaNGOS-tbc: every root of its caster's).
 * Not done: the pre-gate beam's arcane explosions (its dummy aura does not pulse); the pillars' channels stopped at a
 * reset.
 */
module dmangos.content.shartuul;

import dmangos.scripting;

/// The event's signals: its creatures' and spells' to the continent, the continent's to its bosses.
enum Tag shartuulPossessed = tag!"shartuul.possessed", shartuulSmash = tag!"shartuul.smash",
    shartuulTransferred = tag!"shartuul.transferred", shartuulBossDown = tag!"shartuul.boss_down",
    shartuulFail = tag!"shartuul.fail", shartuulAttack = tag!"shartuul.attack";

/// The event's creatures.
enum ShartuulNpc : uint
{
    degrader = 23_055, punisher = 23_113, shivan = 23_220, eye = 23_228, dreadmaw = 23_275, shartuul = 23_230,
    overseer = 23_063, warpGateShield = 23_116, zapper = 23_500, portalAlarm = 23_310, invisman = 23_059,
    invismanLarge = 23_260, largeStalker = 23_409, felImp = 23_078, felhound = 23_173, ganarg = 23_199,
    moarg = 23_212, eyeStalk = 23_323, felCannon = 23_278, stunField = 23_312, stunRope = 23_313,
}

/// The possessions of the event: the Darkrune's (the Degrader), the Punisher's, the Shivan's.
enum uint charmDegrader = 39_985, charmPunisher = 40_382, charmShivan = 40_523, spellShadowform = 37_816;

/// The creature of `entry` placed by the world DB's spawn `id`.
EntityRef spawnRef(uint entry, uint id) pure nothrow @nogc @safe
{
    return EntityRef(0xF130UL << 48 | ulong(entry) << 24 | id);
}

/// A player's guid is its low part only (`EntityRef.isPlayer`): it fits a signal's value.
int carry(EntityRef player) pure nothrow @nogc @safe { return cast(int) cast(uint) player.guid; }
/// ditto
EntityRef carried(int value) pure nothrow @nogc @safe { return EntityRef(cast(uint) value); }

/// Where the event stands.
enum ShartuulPhase : ubyte
{
    off, possessed, degraderAdds, degraderBoss, punisherAdds, punisherBoss, eye, dreadmaw, shartuul,
}

/// The continent's part of the event (`dmangos.content.outlandmap` holds it).
struct ShartuulEvent
{
    static immutable EntityRef degrader = spawnRef(ShartuulNpc.degrader, 165_070),
        punisher = spawnRef(ShartuulNpc.punisher, 165_071), shield = spawnRef(ShartuulNpc.warpGateShield, 165_069),
        overseer = spawnRef(ShartuulNpc.overseer, 165_073), zapper = spawnRef(ShartuulNpc.zapper, 161_398),
        eye = spawnRef(ShartuulNpc.eye, 165_101), portalAlarm = spawnRef(ShartuulNpc.portalAlarm, 79_450);
    static immutable Location platform = Location(2720.5f, 7118.5f, 365.0f),
        punisherAt = Location(2719.87f, 7118.29f, 367.394f, 2.757620f),
        shartuulAt = Location(2663.466f, 7147.761f, 365.346f, 5.814353f),
        shartuulFightAt = Location(2679.390f, 7139.696f, 365.925f, 5.814353f),
        cannonAt = Location(2694.39f, 7107.8f, 365.3f, 0); // the fel cannon of spawn 161399: Dreadmaw's
    /// The pillars' green matter: from each first to its second (the Legion Ring's InvisMen).
    static immutable uint[2][4] pillars = [[165_042, 165_016], [165_039, 165_009], [165_017, 165_036],
        [165_055, 165_015]];
    /// The Punisher's waves' three groups (gan'arg and a mo'arg each), at its waves 3, 5 and 7.
    static immutable uint[5][3] groups = [[161_427, 161_432, 161_429, 161_431, 161_440],
        [161_438, 161_434, 161_435, 161_437, 161_441], [161_436, 161_430, 161_433, 161_428, 161_439]];
    /// The platform's corners (CMaNGOS-tbc's): a demon outside them fails the event.
    static immutable float[2][4] corners = [[2698.55f, 7184.32f], [2798.31f, 7135.76f], [2741.51f, 7046.78f],
        [2640.11f, 7089.32f]];
    enum uint stateShield = 3054, stateActive = 3055, spellSpawnLightning = 39_979, spellEredarLightning = 40_646,
        factionHostile = 14;

    // own timers: the waves, the adds' attack three seconds after their turning, the check each second, Shartuul's
    // coming (his beats, from CMaNGOS-tbc's sniffed sequence), the reset a moment after his death.
    enum Step : ubyte { wave, sendAdds, check, sequence, reset }
    Schedule!Step steps;
    ShartuulPhase phase;
    ubyte shieldHits, wave, beat;
    EntityRef player, demon, shivan, dreadmaw, shartuul, stalker, invisman;
    EntityRef[12] turned; /// the adds turned by the lightning, waiting to be sent

    @property bool busy() const { return steps.busy; }

    void tick(ref WorldMapContext w, int ms) { steps.advance(ms, (Step step) { on(w, step); }); }

    void on(ref WorldMapContext w, const ref Signal e)
    {
        switch (e.id)
        {
        case shartuulPossessed:
            if (phase != ShartuulPhase.off)
                return;
            phase = ShartuulPhase.possessed;
            player = carried(e.value);
            demon = degrader;
            steps.every(Step.check, 1.seconds);
            return;
        case shartuulSmash: return smash(w);
        case shartuulTransferred:
            if (e.value == 1 && phase == ShartuulPhase.degraderBoss)
            {
                demon = punisher;
                phase = ShartuulPhase.punisherAdds;
                wave = 0;
                steps.after(Step.wave, 15.seconds);
            }
            else if (e.value == 2 && phase == ShartuulPhase.punisherBoss)
            {
                demon = shivan;
                phase = ShartuulPhase.eye;
                beat = 0;
                steps.after(Step.sequence, 10.seconds);
            }
            return;
        case shartuulBossDown: return bossDown(w, e.from);
        case shartuulFail: return reset(w);
        default: return;
        }
    }

    void on(ref WorldMapContext w, Step step)
    {
        final switch (step)
        {
        case Step.wave: return nextWave(w);
        case Step.sendAdds: return sendAdds(w);
        case Step.sequence: return sequence(w);
        case Step.reset: return reset(w);
        case Step.check:
            if (failed(w))
                reset(w);
            return;
        }
    }

    /// Overseer Shartuul whispers `entry` to the player.
    private void whisper(ref WorldMapContext w, int entry) { w.say(overseer, entry, player); }

    /// The event is lost: the demon dead in a wave, out of the platform, or no longer possessed before it began.
    private bool failed(ref WorldMapContext w)
    {
        if (phase == ShartuulPhase.off)
            return false;
        if (!w.alive(demon))
            return phase == ShartuulPhase.possessed || phase == ShartuulPhase.degraderAdds
                || phase == ShartuulPhase.punisherAdds;
        if (phase == ShartuulPhase.possessed && !w.ownerOf(demon).isPlayer)
            return true;
        Location at;
        return w.locationOf(demon, at) && !onPlatform(at);
    }

    /// Whether `at` is within the platform's corners (on the inner side of each edge, going round).
    static bool onPlatform(Location at) pure nothrow @nogc @safe
    {
        int side;
        foreach (i, a; corners)
        {
            const b = corners[(i + 1) % 4];
            const cross = (b[0] - a[0]) * (at.y - a[1]) - (b[1] - a[1]) * (at.x - a[0]);
            const s = cross > 0 ? 1 : -1;
            if (side && s != side)
                return false;
            side = s;
        }
        return true;
    }

    /// The warp-gate's shield broken before its eighth blow (Smash Shield's 27,287 damage, a blow's crit): as its
    /// eighth.
    void on(ref WorldMapContext w, const ref CreatureDied e)
    {
        if (e.creature != shield || (phase != ShartuulPhase.possessed && phase != ShartuulPhase.degraderAdds))
            return;
        shieldHits = 7;
        smash(w);
    }

    /// The Degrader's Smash Shield struck the warp-gate's shield: an eighth of it gone; the first begins the event,
    /// the last brings the Punisher.
    private void smash(ref WorldMapContext w)
    {
        if (phase != ShartuulPhase.possessed && phase != ShartuulPhase.degraderAdds)
            return;
        if (phase == ShartuulPhase.possessed)
            begin(w);
        ++shieldHits;
        w.worldState(stateShield, cast(uint)(8 - shieldHits) * 125 / 10);
        if (shieldHits == 2)
            whisper(w, -1_015_107); // "This is an outrage! Your disobedience shall not go unpunished!"
        else if (shieldHits == 5)
            whisper(w, -1_015_108); // "You are no stranger to the Legion, scum. Surely, you know what torment ..."
        else if (shieldHits == 8)
        {
            phase = ShartuulPhase.degraderBoss;
            steps.cancel(Step.wave);
            w.signal(punisher, shartuulAttack, ShartuulNpc.degrader);
            w.removeAura(shield, 40_158);
            w.castSpell(shield, 41_918, shield, triggered: false); // Cosmetic - Legion Ring Shield Explode
            whisper(w, -1_015_109); // "Hah! You've unleashed my pet! Your soul shall be its next meal."
            w.spawnObjects(185_317, 20 * 60, platform, 120); // the warp-gate's fires
            w.spawnObjects(185_319, 20 * 60, platform, 120);
        }
    }

    /// The first blow: the shield's frame, its shell and the pillars' green matter, the Overseer's words, the adds.
    private void begin(ref WorldMapContext w)
    {
        phase = ShartuulPhase.degraderAdds;
        shieldHits = 0;
        w.worldState(stateActive, 1);
        w.castSpell(shield, 40_158, shield); // Cosmetic - Visual Shell Shield
        foreach (p; pillars)
            w.castSpell(spawnRef(ShartuulNpc.invisman, p[0]), 40_071, spawnRef(ShartuulNpc.invisman, p[1]),
                triggered: false); // Cosmetic - Legion Ring Green Matter
        w.unitFlags(degrader, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        whisper(w, -1_015_105); // "Traitor! You've struck the shield! Your fate is sealed..."
        // "Back to your patrol, worm! That shield is more valuable to me than a hundred of you..."
        whisper(w, -1_015_106);
        steps.after(Step.wave, 1.seconds);
    }

    /// The next wave: two imps or felhounds each ten seconds at the Degrader; the Punisher's eight waves.
    private void nextWave(ref WorldMapContext w)
    {
        if (phase == ShartuulPhase.degraderAdds)
        {
            foreach (_; 0 .. 2)
            {
                const imp = w.random(2) == 0;
                turn(w, freeAdd(w, imp ? ShartuulNpc.felImp : ShartuulNpc.felhound, imp ? 40_143 : 40_249),
                    imp ? 40_143 : 40_249);
            }
            steps.after(Step.wave, 10.seconds);
            return;
        }
        if (phase != ShartuulPhase.punisherAdds)
            return;
        if (wave == 8)
        {
            phase = ShartuulPhase.punisherBoss;
            w.signal(shivan, shartuulAttack, ShartuulNpc.punisher);
            whisper(w, -1_015_114); // "Your pathetic efforts shall yield you nothing but pain."
            return;
        }
        switch (wave)
        {
        case 0: whisper(w, -1_015_111); break; // "Whoever you are, trespasser, I shall make an example of you!"
        case 3: whisper(w, -1_015_112); break; // "You cannot withstand the power of my forces!"
        case 7:
            shivan = w.summon(ShartuulNpc.shivan, punisherAt, 5 * 60_000);
            // "Peer inside the warp-gate if you dare. I've prepared something special for you..."
            whisper(w, -1_015_113);
            break;
        default: break;
        }
        const group = wave == 3 ? 0 : wave == 5 ? 1 : wave == 7 ? 2 : -1;
        if (group >= 0)
            foreach (i, id; groups[group])
                turn(w, spawnRef(i == 4 ? ShartuulNpc.moarg : ShartuulNpc.ganarg, id), i == 4 ? 40_479 : 40_069);
        ++wave;
        steps.after(Step.wave, group >= 0 ? 30.seconds : 10.seconds);
    }

    /// A living add of `entry` on the platform not yet turned (by `spell`), none of the Punisher's groups.
    private EntityRef freeAdd(ref WorldMapContext w, uint entry, uint spell)
    {
        EntityRef[24] found;
        foreach (c; found[0 .. w.creaturesNear(platform, entry, 120, found[])])
            if (!w.hasAura(c, spell))
                return c;
        return EntityRef.init;
    }

    /// The Legion Ring's lightning strikes add `c`, which turns (`spell`); it is sent three seconds on.
    private void turn(ref WorldMapContext w, EntityRef c, uint spell)
    {
        if (!c || !w.alive(c))
            return;
        w.castSpell(zapper, spellSpawnLightning, c, triggered: false);
        w.castSpell(c, spell, c);
        foreach (ref slot; turned)
            if (!slot)
            {
                slot = c;
                break;
            }
        steps.after(Step.sendAdds, 3.seconds);
    }

    /// The turned adds, hostile now, go at the demon.
    private void sendAdds(ref WorldMapContext w)
    {
        foreach (ref c; turned)
            if (c)
            {
                w.unitFlags(c, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
                w.setFaction(c, factionHostile);
                w.attack(c, demon);
                c = EntityRef.init;
            }
    }

    /// A boss of the end fell (its death prevented, it reports first): the Eye, Dreadmaw, Shartuul.
    private void bossDown(ref WorldMapContext w, EntityRef who)
    {
        switch (who.entry)
        {
        case ShartuulNpc.eye:
            if (phase != ShartuulPhase.eye)
                return;
            phase = ShartuulPhase.dreadmaw;
            beat = 10;
            steps.after(Step.sequence, 10.seconds);
            return;
        case ShartuulNpc.dreadmaw:
            if (phase != ShartuulPhase.dreadmaw)
                return;
            phase = ShartuulPhase.shartuul;
            whisper(w, -1_015_119); // "Dreadmaw! You shall pay dearly, trespasser..."
            beat = 14;
            steps.after(Step.sequence, 5.seconds);
            return;
        case ShartuulNpc.shartuul:
            w.say(shartuul, -1_015_122, player); // "Aargh! If I must fall, I'm taking you with me!"
            steps.cancel(Step.check);
            steps.after(Step.reset, 1.seconds);
            return;
        default: return;
        }
    }

    /// Shartuul's coming, beat by beat: the warp-gate's lightning and beam, his portal, he; his Eye turned and sent;
    /// Dreadmaw out of the fel cannon; his Touch of Madness and his walk to the fight.
    private void sequence(ref WorldMapContext w)
    {
        static immutable ushort[16] after = [2000, 6000, 6000, 4000, 3000, 4000, 5000, 2000, 5000, 0,
            3000, 1000, 5000, 0, 5000, 0];
        switch (beat)
        {
        case 0:
            stalker = w.summon(ShartuulNpc.largeStalker, shartuulAt, 27_000);
            invisman = w.summon(ShartuulNpc.invismanLarge,
                Location(shartuulAt.x, shartuulAt.y, shartuulAt.z + 13, shartuulAt.orientation), 27_000);
            break;
        case 1: w.castSpell(shield, 40_608, invisman, triggered: false); break; // Purple Lightning
        case 2:
            w.removeAura(shield, 40_608);
            w.castSpell(shield, 40_605, invisman, triggered: false); // Eredar Pre-Gate Beam
            break;
        case 3: w.castSpell(stalker, 40_280, stalker); break; // Boss Shadow Portal State
        case 4: w.removeAura(invisman, 40_605); break;
        case 5: w.castSpell(shield, spellEredarLightning, invisman, triggered: false); break;
        case 6: shartuul = w.summon(ShartuulNpc.shartuul, shartuulAt, 20 * 60_000); break;
        case 7: w.castSpell(shartuul, spellEredarLightning, eye); break;
        case 8: w.castSpell(eye, 40_534, eye); break; // Legion Ring - Beholder Transform
        case 9:
            w.signal(eye, shartuulAttack, ShartuulNpc.shivan);
            whisper(w, -1_015_116); // "Behold! I've reserved my favorite pets for just such an occasion."
            break;
        case 10: dreadmaw = w.summon(ShartuulNpc.dreadmaw, cannonAt, 60_000); break;
        case 11: w.castSpell(shartuul, spellEredarLightning, dreadmaw); break;
        case 12: w.castSpell(dreadmaw, 40_648, dreadmaw); break; // Legion Ring - Wrath Hound Transform
        case 13:
            w.signal(dreadmaw, shartuulAttack, ShartuulNpc.shivan);
            whisper(w, -1_015_117); // "Your bones shall make ideal playthings for my hound."
            break;
        case 14: w.castSpell(shartuul, 40_821, portalAlarm, triggered: false); break; // Touch of Madness
        case 15: w.moveTo(shartuul, shartuulFightAt, 1); break;
        default: return;
        }
        if (after[beat])
            steps.after(Step.sequence, after[beat].msecs);
        ++beat;
    }

    /// All as it was: the possession broken, the bosses and the turned gone (to come back), the frame down.
    void reset(ref WorldMapContext w)
    {
        if (phase == ShartuulPhase.off)
            return;
        steps = steps.init;
        foreach (charm; [charmDegrader, charmPunisher, charmShivan])
            w.removeAura(demon, charm);
        foreach (c; [demon, shivan, dreadmaw, shartuul, stalker, invisman])
            if (c && c != degrader) // (the Degrader, its possession broken, goes back to its post)
                w.despawn(c);
        if (phase >= ShartuulPhase.degraderBoss && demon != punisher)
            w.despawn(punisher);
        if (phase >= ShartuulPhase.eye)
            w.despawn(eye);
        if (phase >= ShartuulPhase.degraderAdds)
        {
            w.unitFlags(degrader, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            static immutable uint[2][5] turnings = [[ShartuulNpc.felImp, 40_143], [ShartuulNpc.felhound, 40_249],
                [ShartuulNpc.ganarg, 40_069], [ShartuulNpc.moarg, 40_479], [ShartuulNpc.eyeStalk, 40_826]];
            foreach (t; turnings)
            {
                EntityRef[32] found;
                foreach (c; found[0 .. w.creaturesNear(platform, t[0], 150, found[])])
                    if (w.hasAura(c, t[1]))
                        w.despawn(c); // turned: back as it was in its respawn time
            }
            w.removeAura(shield, 40_158);
            w.worldState(stateShield, 100);
            w.worldState(stateActive, 0);
        }
        phase = ShartuulPhase.off;
        shieldHits = wave = beat = 0;
        player = demon = shivan = dreadmaw = shartuul = stalker = invisman = EntityRef.init;
        turned[] = EntityRef.init;
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The possessions
// ---------------------------------------------------------------------------------------------------------------

/// Possess Demon (the Crystalforged Darkrune): the player possesses the Felguard Degrader.
@spell("spell_possess_demon_shartuul")
struct PossessDemonShartuul
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.caster.isPlayer || e.target.entry != ShartuulNpc.degrader)
            return;
        s.castSpell(e.caster, charmDegrader, e.target, triggered: true);
        s.signalDungeon(e.target, shartuulPossessed, carry(e.caster));
    }
}

/// Smash Shield: the possessed Degrader strikes the warp-gate's shield.
@spell("spell_smash_shield")
struct SmashShield
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect == 0 && s.ownerOf(e.caster).isPlayer)
            s.signalDungeon(e.caster, shartuulSmash);
    }
}

/// Possession Transfer: the brought-down Punisher's (Shivan's) channel at the possessed demon ends, and the player
/// possesses it instead; the old demon goes.
@spell("spell_possession_transfer")
struct PossessionTransfer
{
    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect != 2)
            return;
        const second = s.spellId == 41_962;
        const old = s.creatureNearby(e.target, second ? ShartuulNpc.punisher : ShartuulNpc.degrader, 100);
        const player = old ? s.ownerOf(old) : EntityRef.init;
        if (!player.isPlayer || old == e.target)
            return;
        s.removeAura(old, second ? charmPunisher : charmDegrader);
        s.despawn(old);
        s.castSpell(player, second ? charmShivan : charmPunisher, e.target, triggered: true);
        s.signalDungeon(e.target, shartuulTransferred, second ? 2 : 1);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The possessed demons' spells
// ---------------------------------------------------------------------------------------------------------------

private enum uint itemChargedCrystalFocus = 32_578, spellCrystalChargeVacuum = 40_660, spellChaosStrike = 40_741;

/// A possessed demon's crystal spell: refused without the possessor's Charged Crystal Focus (two for Chaos Strike).
private void checkCrystalFocus(ref SpellContext s, const ref CastChecked e)
{
    const player = s.ownerOf(e.caster);
    const needed = s.spellId == spellChaosStrike ? 2 : 1;
    if (!player.isPlayer || s.itemCount(player, itemChargedCrystalFocus) < needed)
        s.refuse(CastRefusal.reagents);
}

/// Absorb Life (the Degrader's): the crystal's charge drawn, the life absorbed.
@spell("spell_absorb_life")
struct AbsorbLife
{
    void on(ref SpellContext s, const ref CastChecked e) { checkCrystalFocus(s, e); }

    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        s.castSpell(e.caster, spellCrystalChargeVacuum, e.caster, triggered: true);
        s.castSpell(e.caster, 40_501, e.caster, triggered: true); // Absorb Life
    }
}

/// Dive-Bomb (the Punisher's): the crystal's charge drawn, its Flying Attack Aura.
@spell("spell_shartuul_dive_bomb")
struct ShartuulDiveBomb
{
    void on(ref SpellContext s, const ref CastChecked e) { checkCrystalFocus(s, e); }

    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        s.castSpell(e.caster, spellCrystalChargeVacuum, e.caster, triggered: true);
        s.castSpell(e.caster, 40_557, e.caster, triggered: true); // Flying Attack Aura
    }
}

/// Chaos Strike (the Shivan's): two of the crystal's charges drawn, the strike at its target.
@spell("spell_chaos_strike")
struct ChaosStrike
{
    void on(ref SpellContext s, const ref CastChecked e) { checkCrystalFocus(s, e); }

    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        s.castSpell(e.caster, spellCrystalChargeVacuum, e.caster, triggered: true);
        s.castSpell(e.caster, spellCrystalChargeVacuum, e.caster, triggered: true);
        if (e.target && e.target != e.caster)
            s.castSpell(e.caster, 41_964, e.target, triggered: true); // Chaos Strike
    }
}

/// Chaos Form: the Shivan's Chaos Form at its third effect.
@spell("spell_chaos_strike_transform")
struct ChaosStrikeTransform
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect == 2)
            s.castSpell(e.caster, 42_006, e.caster, triggered: true); // Chaos Form
    }
}

/// Flying Attack Aura: its bearer immune to knockbacks while it lasts.
@spell("spell_flying_attack_aura")
struct FlyingAttackAura
{
    enum uint knockbackImmuneFly = 40_795;

    void on(ref SpellContext s, const ref AuraApplied e)
    {
        if (e.effect == 0)
            s.castSpell(e.target, knockbackImmuneFly, e.target, triggered: true);
    }

    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect == 0)
            s.removeAura(e.target, knockbackImmuneFly);
    }
}

/// Fireball Barrage (the Punisher's flight): a Bombing Run at its target.
@spell("spell_fireball_barrage")
struct FireballBarrage
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target)
            s.castSpell(e.caster, 41_076, e.target, triggered: true); // Bombing Run
    }
}

/// Throw Axe (the Punisher's): the spell its second effect names (Throw Axe's hit) at the target.
@spell("spell_throw_axe")
struct ThrowAxe
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect == 1 && e.target && e.value > 0)
            s.castSpell(e.caster, cast(uint) e.value, e.target, triggered: true);
    }
}

/// Super Jump (the Punisher's): its jump as it is cast; the target pulled back to it (Magnetic Pull, the second
/// effect's spell).
@spell("spell_super_jump")
struct SuperJump
{
    void on(ref SpellContext s, const ref SpellCast e)
    {
        s.castSpell(e.caster, 40_262, e.caster, triggered: true); // Super Jump (the third effect's trigger)
    }

    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect == 1 && e.target && e.value > 0)
            s.castSpell(e.target, cast(uint) e.value, e.caster, triggered: true);
    }
}

/// Cleansing Flame (the Shivan's aspect of the flame): Dreadmaw's Lacerating Bite burnt off.
@spell("spell_cleansing_flame")
struct CleansingFlame
{
    void on(ref SpellContext s, const ref EffectHit e) { s.removeAura(e.caster, 41_940); }
}

/// Death Blast (the Shivan's aspect of the shadow): at a target under its Siphon Life, Dark Mending of five times
/// the siphon's amount (2600 a tick in Spell.dbc; a creature's, which nothing raises).
@spell("spell_death_blast")
struct DeathBlast
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect != 1 || !e.target || !s.hasAura(e.target, 41_597)) // Siphon Life
            return;
        int[3] values = [2600 * 5, 0, 0];
        s.castCustom(e.caster, 41_938, e.caster, values); // Dark Mending
    }
}

/// Iceblast (the Shivan's aspect of the ice): twice as hard at a frozen target, whose Icy Leap root breaks.
@spell("spell_iceblast")
struct Iceblast
{
    void on(ref SpellContext s, const ref EffectDamage e)
    {
        if (!e.target || !s.frozen(e.target))
            return;
        s.setAmount(e.value * 2);
        s.removeAura(e.target, 40_727); // Icy Leap (the Shivan's root)
    }
}

/// The Shivan Assassin's aspects (flame, ice, shadow): its possession bar takes the aspect's spells.
@spell("spell_shivan_shapeshift_form")
struct ShivanShapeshiftForm
{
    void on(ref SpellContext s, const ref AuraApplied e)
    {
        if (e.effect != 0 || e.target.entry != ShartuulNpc.shivan)
            return;
        const set = s.spellId == 41_593 ? 1 : s.spellId == 41_594 ? 2 : 0; // flame, ice; shadow
        s.possessSpellSet(e.target, set);
    }
}

/// Build Portable Fel Cannon: built (its time out), the cannon wakes, hostile.
@spell("spell_build_portable_fel_cannon")
struct BuildPortableFelCannon
{
    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (!e.expired || !e.target)
            return;
        s.castSpell(e.target, 40_673, e.target, triggered: true); // Legion Ring - Fel Cannon Transform
        s.unitFlags(e.target, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
        s.setFaction(e.target, ShartuulEvent.factionHostile);
    }
}

/// The Degrader's and the Punisher's possession passed on: Overseer Shartuul's whisper to the player.
@scriptedEvent("event_doomguard_punisher", "event_shivan_assassin")
struct ShartuulPossessionEvent
{
    void on(ref EventContext c, const ref EventStarted e)
    {
        const player = e.source.isPlayer ? e.source : e.target;
        Location at;
        if (!player.isPlayer || !c.locationOf(player, at))
            return;
        if (const overseer = c.creatureNear(ShartuulNpc.overseer, at, 150))
            c.say(overseer, e.event == 14_913 ? -1_015_110 : -1_015_115, player);
        // "What manner of deception is this!? Who turns my underlings against me?"
        // "Very well, intruder. You have earned my undivided attention..."
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The bosses
// ---------------------------------------------------------------------------------------------------------------

/// A boss of the event sent (`Signal`) at the possessed demon of the entry the signal names: five seconds on it
/// turns hostile and goes at it (a component, ticked with its script).
struct Sending
{
    int dueMs;   /// until its attack; 0: not sent, or gone
    uint target; /// the entry of the demon it goes at

    @property bool busy() const { return dueMs > 0; }

    /// Whether `e` sent it.
    bool send(const ref Signal e)
    {
        if (e.id != shartuulAttack)
            return false;
        target = e.value;
        dueMs = 5000;
        return true;
    }

    void tick(ref CreatureContext me, int ms)
    {
        if (dueMs <= 0 || (dueMs -= ms) > 0)
            return;
        dueMs = 0;
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
        me.setFaction(ShartuulEvent.factionHostile);
        me.removeAura(me.self, spellShadowform);
        me.reactState(Reaction.aggressive);
        if (const demon = me.creatureNearby(target, 150))
            me.attack(demon);
        else
            me.signalDungeon(shartuulFail);
    }
}

/// A boss of the event (its own, not possessed): its death prevented (its fall is the event's).
private void bossReady(ref CreatureContext me)
{
    me.spellList(uint.max);
    me.deathPrevention(on: !me.owner.isPlayer);
}

/// A boss of the event (its own) gave up its fight: the event is lost.
private void bossEvaded(ref CreatureContext me)
{
    if (!me.owner.isPlayer)
        me.signalDungeon(shartuulFail);
}

/// The Doomguard Punisher: Fel Flames; brought down, it takes the Degrader's possession over.
@creature("npc_doomguard_punisher")
struct DoomguardPunisher
{
    static immutable Ability[] abilities = [
        { label: "fel_flames", spell: 40_561, aim: Aim.self, first: span(30_000), every: span(60_000),
          when: check("free") },
    ];
    Abilities!abilities casts;
    Sending sending;
    void on(ref CreatureContext me, const ref Spawned e) { bossReady(me); spawned(me); }
    void on(ref CreatureContext me, const ref Reset e) { bossReady(me); }
    void on(ref CreatureContext me, const ref Signal e) { sending.send(e); }
    void on(ref CreatureContext me, const ref Evaded e) { bossEvaded(me); }
    bool transferring;

    /// Whether it is its own (not the player's, possessed).
    bool free(ref CreatureContext me) { return !me.owner.isPlayer; }

    private void spawned(ref CreatureContext me)
    {
        transferring = false;
        if (!me.hasAura(me.self, spellShadowform))
            me.castSelf(spellShadowform, triggered: true);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (transferring || !free(me) || ulong(e.amount) + 1 < me.healthOf(me.self))
            return;
        if (const old = me.creatureNearby(ShartuulNpc.degrader, 100))
            transferring = me.castSpell(40_503, old) == ActionResult.ok; // Possession Transfer
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == charmPunisher)
            me.deathPrevention(on: false);
    }
}

/// The Shivan Assassin: the Shield Lightning at the warp-gate while it waits; brought down, it takes the Punisher's
/// possession over.
@creature("npc_shivan_assassin")
struct ShivanAssassin
{
    // own timers: its lightning at the warp-gate each eight seconds while it waits.
    enum Wait : ubyte { lightning }
    Schedule!Wait waiting;
    Sending sending;
    void on(ref CreatureContext me, const ref Spawned e) { bossReady(me); spawned(me); }
    void on(ref CreatureContext me, const ref Reset e) { bossReady(me); }
    void on(ref CreatureContext me, const ref Signal e) { sending.send(e); }
    void on(ref CreatureContext me, const ref Evaded e) { bossEvaded(me); }
    bool transferring;

    private void spawned(ref CreatureContext me)
    {
        if (!me.hasAura(me.self, spellShadowform))
            me.castSelf(spellShadowform, triggered: true);
        waiting.after(Wait.lightning, 1.seconds);
    }

    void on(ref CreatureContext me, Wait w)
    {
        if (sending.target)
            return; // sent
        if (const gate = me.creatureNearby(ShartuulNpc.warpGateShield, 50))
            me.castSpell(41_916, gate); // Cosmetic - Legion Ring Shield Lightning
        waiting.after(Wait.lightning, 8.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (transferring || me.owner.isPlayer || ulong(e.amount) + 1 < me.healthOf(me.self))
            return;
        if (const old = me.creatureNearby(ShartuulNpc.punisher, 100))
            transferring = me.castSpell(41_962, old) == ActionResult.ok; // Possession Transfer
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == charmShivan)
            me.deathPrevention(on: false);
    }
}

/// The Eye of Shartuul: Dark Glare with its emote, Disruption Ray, Tongue Lash, Fel Fireball; its fall the event's.
@creature("npc_eye_of_shartuul")
struct EyeOfShartuul
{
    static immutable Ability[] abilities = [
        { label: "glare", spell: 41_936, first: span(60_000), every: span(60_000), say: 22_000 }, // "%s focuses ..."
        { label: "ray", spell: 41_550, first: span(10_000), every: span(30_000) },             // Disruption Ray
        { label: "lash", spell: 42_002, first: span(5000), every: span(5000) },                // Tongue Lash
        { label: "fireball", spell: 40_633, first: span(15_000), every: span(15_000) },        // Fel Fireball
    ];
    Abilities!abilities casts;
    Sending sending;
    void on(ref CreatureContext me, const ref Spawned e) { bossReady(me); spawned(me); }
    void on(ref CreatureContext me, const ref Reset e) { bossReady(me); }
    void on(ref CreatureContext me, const ref Signal e) { sending.send(e); }
    void on(ref CreatureContext me, const ref Evaded e) { bossEvaded(me); }
    private void spawned(ref CreatureContext me) {}

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (ulong(e.amount) < me.healthOf(me.self))
            return;
        me.deathPrevention(on: false); // (the blow kills)
        me.signalDungeon(shartuulBossDown);
    }
}

/// Dreadmaw: Rampaging Charge (its Lacerating Bite and emote by the charge's spell), Growth; its fall the event's.
@creature("npc_dreadmaw")
struct Dreadmaw
{
    static immutable Ability[] abilities = [
        { label: "charge", spell: 41_939, first: span(60_000), every: span(60_000) }, // Rampaging Charge
        { label: "growth", spell: 41_953, aim: Aim.self, first: span(30_000), every: span(60_000) }, // Growth
    ];
    Abilities!abilities casts;
    Sending sending;
    void on(ref CreatureContext me, const ref Spawned e) { bossReady(me); spawned(me); }
    void on(ref CreatureContext me, const ref Reset e) { bossReady(me); }
    void on(ref CreatureContext me, const ref Signal e) { sending.send(e); }
    void on(ref CreatureContext me, const ref Evaded e) { bossEvaded(me); }
    private void spawned(ref CreatureContext me) {}

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (ulong(e.amount) < me.healthOf(me.self))
            return;
        me.deathPrevention(on: false); // (the blow kills)
        me.signalDungeon(shartuulBossDown);
    }
}

/// Rampaging Charge: Dreadmaw's Lacerating Bite at whom it charged, and his emote.
@spell("spell_rampaging_charge")
struct RampagingCharge
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect != 1 || !e.target)
            return;
        s.castSpell(e.caster, 41_940, e.target, triggered: true); // Lacerating Bite
        s.say(e.caster, -1_015_118, e.target); // "%s lashes out, opening a large gash on $n!"
    }
}

/// Shartuul: walks to the fight, faces the demon, his words, and ten seconds on fights it from afar: Shadow Bolt,
/// Shadow Resonance, Immolate, Incinerate; his fall ends the event.
@creature("npc_shartuul")
struct Shartuul
{
    static immutable Ability[] abilities = [
        { label: "incinerate", spell: 41_960, first: span(60_000), every: span(60_000) },
        { label: "immolate", spell: 41_958, first: span(30_000), every: span(30_000) },
        { label: "resonance", spell: 41_961, first: span(15_000), every: span(15_000) }, // Shadow Resonance
        { label: "shadow_bolt", spell: 41_069, first: span(3000), every: span(3000) },
    ];
    Abilities!abilities casts;
    // own timers: his words two seconds after he arrives, his attack ten after.
    enum Step : ubyte { words, attack }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.deathPrevention(on: true);
        me.reactState(Reaction.passive);
        me.rangedMode(on: true, 30);
        me.castSelf(spellShadowform, triggered: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1)
            return;
        if (const demon = me.creatureNearby(ShartuulNpc.shivan, 150))
            me.face(demon);
        steps.after(Step.words, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const demon = me.creatureNearby(ShartuulNpc.shivan, 150);
        if (step == Step.words)
        {
            me.say(-1_015_120); // "Now you shall witness the meaning of true power!"
            steps.after(Step.attack, 10.seconds);
            return;
        }
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
        me.setFaction(ShartuulEvent.factionHostile);
        me.removeAura(me.self, spellShadowform);
        me.reactState(Reaction.aggressive);
        if (demon)
            me.attack(demon);
        else
            me.signalDungeon(shartuulFail);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (ulong(e.amount) < me.healthOf(me.self))
            return;
        me.deathPrevention(on: false); // (the blow kills)
        me.signalDungeon(shartuulBossDown);
    }

    void on(ref CreatureContext me, const ref Evaded e) { me.signalDungeon(shartuulFail); }
}

/// Touch of Madness: the Fel Portal Alarm it strikes opens a Madness Rift.
@spell("spell_touch_of_madness")
struct TouchOfMadness
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target)
            s.castSpell(e.target, 40_824, e.target, triggered: true); // Madness Rift
    }
}

/// Madness Rift: each Fel Eye Stalk it reaches wakes, hostile.
@spell("spell_madness_rift")
struct MadnessRift
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target.entry != ShartuulNpc.eyeStalk)
            return;
        s.castSpell(e.target, 40_826, e.target, triggered: true); // Legion Ring - Eye Stalk Transform
        s.unitFlags(e.target, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
        s.setFaction(e.target, ShartuulEvent.factionHostile);
    }
}

/// The Legion Ring's Stun Field: its ropes' graphics, each attuned to it.
@creature("npc_stun_field")
struct StunField
{
    // own timers: its ropes attuned a moment after their summoning.
    enum Step : ubyte { attune }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
        me.castSelf(40_776, triggered: true); // Summon Stun Zone Graphic
        me.castSelf(40_783, triggered: true); // Summon Stun Zone Graphic
        steps.after(Step.attune, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        EntityRef[8] ropes;
        foreach (rope; ropes[0 .. me.creaturesNearby(ShartuulNpc.stunRope, 40, ropes[])])
            me.castSpell(40_777, rope, triggered: true); // Stun Rope Attunement
    }
}

/// Stun Rope Attunement: the rope's Stun Rope back at the field, and the field's Stun Zone.
@spell("spell_stun_rope_attunement")
struct StunRopeAttunement
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (!e.target)
            return;
        s.castSpell(e.target, 40_778, e.caster, triggered: true); // Stun Rope
        if (!s.hasAura(e.caster, 40_775))
            s.castSpell(e.caster, 40_775, e.caster, triggered: true); // Stun Zone
    }
}

unittest
{
    import dmangos.content.testing : TestInstance;
    import dmangos.content.testhost : Driven, creatureRef;

    // The platform's corners.
    assert(ShartuulEvent.onPlatform(Location(2720, 7118, 365)));
    assert(!ShartuulEvent.onPlatform(Location(2600, 7118, 365))
        && !ShartuulEvent.onPlatform(Location(2720, 7250, 365)));

    // Possessed, eight blows at the shield: the frame, the whispers, the Punisher sent.
    auto host = new TestInstance;
    auto w = WorldMapContext(host);
    ShartuulEvent ev;
    void signal(EntityRef from, uint id, int value = 0)
    {
        auto e = Signal(from, id, value);
        ev.on(w, e);
    }
    host.owners[ShartuulEvent.degrader.guid] = EntityRef(7);
    host.places[ShartuulEvent.degrader.guid] = Location(2720, 7118, 365);
    signal(ShartuulEvent.degrader, shartuulPossessed, 7);
    assert(ev.phase == ShartuulPhase.possessed);
    foreach (_; 0 .. 8)
        signal(ShartuulEvent.degrader, shartuulSmash);
    assert(host.done("world state 3055 1") && host.done("world state 3054 0") && host.done("say 23063 -1015109"));
    assert(ev.phase == ShartuulPhase.degraderBoss && host.done("cast 23116 41918"));
    // The possession passed to the Punisher: its waves; the Shivan with the last.
    signal(ShartuulEvent.punisher, shartuulTransferred, 1);
    host.places[ShartuulEvent.punisher.guid] = Location(2720, 7118, 365);
    foreach (_; 0 .. 30)
        ev.tick(w, 10_000);
    assert(host.done("summon 23220") && host.times("cast 23199 40069") == 12 && host.times("cast 23212 40479") == 3);
    assert(ev.phase == ShartuulPhase.punisherBoss && host.done("say 23063 -1015114"));
    // Out of the platform: all reset.
    host.places[ShartuulEvent.punisher.guid] = Location(2500, 7118, 365);
    ev.tick(w, 1000);
    assert(ev.phase == ShartuulPhase.off && host.done("world state 3055 0"));

    // The Eye: sent, it turns on the Shivan five seconds on; its fall is the event's.
    auto eye = Driven!(dmangos.content.shartuul).make("npc_eye_of_shartuul");
    eye.raise(Spawned());
    eye.host.nearby[ShartuulNpc.shivan] = creatureRef(ShartuulNpc.shivan);
    eye.raise(Signal(EntityRef.init, shartuulAttack, ShartuulNpc.shivan));
    eye.tick(5000);
    assert(eye.host.did("faction 14"));
}
