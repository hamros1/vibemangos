/// Sunwell Plateau (map 580): Kalecgos and Sathrovarr in the spectral realm, and Brutallus with Madrigosa's end.
///
/// Facts from CMaNGOS-tbc's `boss_kalecgos` and `boss_brutallus` (their timers and choices, with its spell code for
/// the spectral realm, the curse and Burn), 2.4.3's Spell.dbc (each spell below is there but two: Kill Myself and Taunt
/// Hit Chance, not cast here) and broadcast_text (each line, by its `script_texts` row).
/// - Kalecgos: Arcane Buffet, Frost Breath, Wild Magic, Tail Lash, and while Sathrovarr holds him Spectral Blast: one
///   player struck, sent to the spectral realm for a minute (then back, and not again for a minute: Spectral
///   Exhaustion); Crazed Rage at 10%; brought to nothing he is banished while Sathrovarr holds him; beyond his hall he
///   goes home.
/// - In the realm: Sathrovarr (Curse of Boundless Agony, doubling each five seconds and passing on at its end, Shadow
///   Bolt Volley, Corrupting Strike; Crazed Rage at 10%) fights Kalec (Revitalize, Heroic Strike, his words at 75%, 50%
///   and 25%), whose death loses the fight; Sathrovarr brought to nothing is banished, the fight won with both:
///   Sathrovarr dies, Kalecgos's thanks and flight, the realm empty, the Protector below walking.
/// - A loss: all out of the realm, all three back half a minute on.
/// - Brutallus: Meteor Slash (its damage shared among those it strikes), Stomp (Burn gone from its target), Burn at a
///   player not his victim (spreading to those beside, harder each eleven seconds), his words now and then; Berserk at
///   six minutes; his death cloud, and half a minute on Felmyst from Madrigosa's body.
/// - His intro at the ice: Madrigosa comes, shuts the Ice Barrier, asks after Anveena and Kalec; their fight (her
///   Frost Breath, Frost Blast and Frostbolts, his Flame Ring and Fel Fireball, her Encapsulate), his Charge and her
///   death, his heal and the Ice Barrier broken; then he may be fought.
/// (Not done: Madrigosa's flight (she keeps the ground); the realm's notice to the bosses (44845) and the curse's tick
/// visuals. Done in the script, as this engine has it not: the realm's coming and going (Spectral Realm, its end),
/// Spectral Blast's single target, the curse's doubling and passing, Crazed Rage's targets, Burn's spread and
/// doubling, Meteor Slash's share.)
module dmangos.content.sunwellkalecgos;

import core.time : Duration;
import dmangos.scripting;
import dmangos.content.sunwell;

/// It says one of its lines at a player it kills.
package void killed(ref CreatureContext me, const ref KilledUnit e, const(uint)[] lines...)
{
    if (e.victim.isPlayer)
        me.sayText(lines[me.random(cast(uint) lines.length)]);
}

// Kalecgos -----------------------------------------------------------------------------------------------------------

@creature("boss_kalecgos")
struct Kalecgos
{
    static immutable Ability[] abilities = [
        { label: "arcaneBuffet", spell: 45_018, aim: Aim.victim, first: span(8000), every: span(10_000) },
        { label: "frostBreath", spell: 44_799, aim: Aim.victim, first: span(24_000), every: span(10_000, 25_000) },
        { label: "spectralBlast", spell: 44_869, aim: Aim.self, first: span(15_000, 18_000),
          every: span(21_000, 26_000), when: { check: "corrupted" } },
        { label: "tailLash", spell: 45_122, aim: Aim.self, first: span(5000), every: span(10_000, 20_000) },
    ];
    Abilities!abilities casts;
    bool held = true; // Sathrovarr holds him (not yet banished)
    bool banished, raging, freed;
    ubyte exitStage;
    // own timers: Wild Magic each six seconds; a look at his hall each second; his flight once freed.
    enum Step : ubyte { wildMagic, leash, exit }
    Schedule!Step steps;

    bool corrupted(ref CreatureContext me) { return held; }

    void on(ref CreatureContext me, const ref Spawned e) { const Reset r; on(me, r); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (freed)
            return; // (his flight follows)
        me.deathPrevention(on: true);
        held = true;
        banished = raging = false;
        me.removeAura(me.self, 44_807);
        steps.clear();
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(-1_580_000); // "Aggh!! No longer will I be a slave to Malygos! ..."
        me.signalDungeon(realmBegins);
        steps.after(Step.wildMagic, 6.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (me.random(5))
            return;
        if (e.spell == 45_018)
            me.say(-1_580_001); // "I will purge you!"
        else if (e.spell == 44_799)
            me.say(-1_580_002); // "Your pain has only begun!"
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 25_499, 25_500); }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!raging && e.after < 10)
        {
            raging = true;
            me.castSelf(44_807, triggered: true); // Crazed Rage
        }
        if (banished || !broughtDown(me, e))
            return;
        if (!held)
            return outro(me);
        banished = true;
        me.castSelf(44_836, triggered: true); // Banish
        me.removeAura(me.self, 44_807);
        me.removeAura(me.self, 44_806);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == sathBanished)
        {
            if (banished)
                outro(me);
            else
                held = false;
        }
        else if (e.id == realmLost && !freed)
            me.evade();
    }

    /// Both brought down: Sathrovarr dies, the realm empties, and he is free.
    private void outro(ref CreatureContext me)
    {
        if (freed)
            return;
        freed = true;
        me.signalDungeon(sathDies);
        me.signalDungeon(ejectRealm);
        if (const kalec = me.creatureNearby(kalecHuman, 250))
            me.despawn(kalec);
        me.signalDungeon(kalecgosWon);
        me.removeAura(me.self, 44_807);
        me.removeAura(me.self, 44_806);
        me.removeAura(me.self, 44_836);
        me.setFaction(Faction.friendly);
        me.evade();
        exitStage = 0;
        steps.clear();
        steps.after(Step.exit, 10.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && freed)
            me.despawn(1000);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wildMagic:
            static immutable uint[6] wild = [44_978, 45_001, 45_002, 45_004, 45_006, 45_010]; // Wild Magic
            if (const who = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(wild[me.random(6)], who, triggered: true);
            steps.after(Step.wildMagic, 6.seconds);
            break;
        case Step.leash:
            Location at;
            if (me.locationOf(me.self, at) && (at.y < 762 || at.y > 1076))
                return me.evade();
            steps.after(Step.leash, 1.seconds);
            break;
        case Step.exit:
            final switch (exitStage++)
            {
            case 0:
                me.emote(254); // liftoff
                me.flying(on: true);
                steps.after(Step.exit, 4.seconds);
                break;
            case 1:
                me.say(-1_580_009); // "I am forever in your debt. ..."
                steps.after(Step.exit, 10.seconds);
                break;
            case 2:
                me.say(-1_580_115); // "The fate of the world hangs in the balance!"
                me.moveTo(Location(1614.355f, 846.9694f, 119.0971f), 1);
                break;
            }
            break;
        }
    }
}

@creature("boss_sathrovarr")
struct Sathrovarr
{
    static immutable Ability[] abilities = [
        { label: "curse", spell: 45_032, aim: Aim.randomPlayer, first: span(40_000), every: span(40_000) },
        { label: "shadowBoltVolley", spell: 45_031, aim: Aim.randomPlayerNotVictim, first: span(10_000),
          every: span(15_000) },
        { label: "corruptingStrike", spell: 45_029, aim: Aim.victim, first: span(5000), every: span(13_000) },
    ];
    Abilities!abilities casts;
    bool greeted, banished, raging;

    void on(ref CreatureContext me, const ref Spawned e) { const Reset r; on(me, r); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!me.hasAura(me.self, 44_801)) // Spectral Invisibility
            me.castSelf(44_801, triggered: true);
        me.removeAura(me.self, 44_807);
        me.deathPrevention(on: true);
        greeted = banished = raging = false;
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (me.random(5))
            return;
        if (e.spell == 45_031)
            me.say(-1_580_012); // "Your misery is my delight!"
        else if (e.spell == 45_029)
            me.say(-1_580_013); // "I will watch you bleed!"
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 25_508, 25_509); }
    void on(ref CreatureContext me, const ref Died e) { me.say(-1_580_011); } // "I'm never on the... losing... side!"

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!raging && e.after < 10)
        {
            raging = true;
            me.castSelf(44_807, triggered: true); // Crazed Rage
        }
        if (banished || !broughtDown(me, e))
            return;
        banished = true;
        me.castSelf(44_836, triggered: true); // Banish
        me.removeAura(me.self, 44_807);
        me.removeAura(me.self, 44_806);
        me.signalDungeon(sathBanished);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == realmEntered && !greeted)
        {
            greeted = true;
            me.say(-1_580_010); // "There will be no reprieve! My work here is nearly finished!"
        }
        else if (e.id == sathDies)
        {
            me.castSelf(45_050, triggered: true); // Curse of Boundless Agony Removal
            me.removeAura(me.self, 44_836);
            me.deathPrevention(on: false);
            me.die();
        }
    }
}

@creature("boss_kalecgos_humanoid")
struct KalecHuman
{
    static immutable Ability[] abilities = [
        { label: "revitalize", spell: 45_027, aim: Aim.self, first: span(30_000), every: span(30_000) },
        { label: "heroicStrike", spell: 45_026, aim: Aim.victim, first: span(8000), every: span(30_000) },
    ];
    Abilities!abilities casts;
    ubyte said; // his words at 75%, 50%, 25% said

    void on(ref CreatureContext me, const ref Spawned e) { const Reset r; on(me, r); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!me.hasAura(me.self, 44_801)) // Spectral Invisibility
            me.castSelf(44_801, triggered: true);
        said = 0;
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == realmBegins)
            if (const sath = me.creatureNearby(sathrovarr, 100))
                me.attack(sath);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        static immutable ubyte[3] at = [75, 50, 25];
        static immutable int[3] lines = [-1_580_006, -1_580_007, -1_580_008]; // "I need... your help! ...", ...
        if (said < 3 && e.after < at[said])
            me.say(lines[said++]);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.signalDungeon(ejectRealm);
        me.signalDungeon(realmLost);
    }

    void on(ref CreatureContext me, const ref Evaded e) { me.despawn(); }
}

/// Spectral Blast (44869): one player not in the realm nor just out of it (nor its caster's victim, if it fights
/// others), struck and sent to the realm.
@spell("spell_spectral_blast")
struct SpectralBlast
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (!e.target.isPlayer || s.hasAura(e.target, 44_867) || s.hasAura(e.target, 46_021))
            return s.exclude();
        if (e.target == s.victimOf(e.caster))
            return s.exclude();
        s.keepAtMost(1);
    }

    void on(ref SpellContext s, const ref EffectHit e)
    {
        s.modifyThreat(e.caster, e.target, -100);
        s.castSpell(e.target, 44_866, e.target, triggered: true); // Spectral Blast (its portal, its blow)
        s.castSpell(e.caster, 46_648, e.target, triggered: true); // (its beam)
        s.castSpell(e.caster, 44_811, e.target, triggered: true); // Spectral Realm
    }
}

/// Spectral Realm (44811): into the realm (its teleport, its sight, set against the realm's), unless just out of it.
@spell("spell_spectral_realm")
struct SpectralRealm
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (!e.target.isPlayer || s.hasAura(e.target, 44_867)) // Spectral Exhaustion
            return;
        s.castSpell(e.target, 46_019, e.target, triggered: true); // Teleport: Spectral Realm
        s.castSpell(e.target, 46_021, e.target, triggered: true); // Spectral Realm
        s.castSpell(e.target, 44_852, e.target, triggered: true); // (set against the realm's)
        if (const sath = s.creatureNearby(e.caster, sathrovarr, 250))
            s.signal(sath, realmEntered);
    }
}

/// Spectral Realm's aura (46021): at its end, back to the world and exhausted for a minute.
@spell("spell_spectral_realm_aura") @spellIds(46_021)
struct SpectralRealmAura
{
    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect != 0)
            return;
        s.removeAura(e.target, 44_852);
        s.castSpell(e.target, 46_020, e.target, triggered: true); // Teleport: Normal Realm
        s.castSpell(e.target, 44_867, e.target, triggered: true); // Spectral Exhaustion
    }
}

/// Curse of Boundless Agony (45032, and its passing 45034): never on one cursed; its damage doubling each five ticks;
/// at its end on to another, while Sathrovarr lives.
@spell("spell_curse_of_boundless_agony")
struct CurseOfBoundlessAgony
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (s.hasAura(e.target, 45_032) || s.hasAura(e.target, 45_034))
            s.exclude();
    }

    void on(ref SpellContext s, const ref AuraTicked e)
    {
        if (e.tick > 1)
            s.setAmount(e.amount << ((e.tick - 1) / 5));
    }

    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect == 0 && s.health(e.caster) > 0 && s.health(e.target) > 0)
            s.castSpell(e.target, 45_034, e.target, triggered: true);
    }
}

/// Curse of Boundless Agony Removal (45050): the curses go, passing on to nobody.
@spell("spell_curse_of_boundless_agony_removal")
struct CurseRemoval
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        s.removeAura(e.target, 45_032);
        s.removeAura(e.target, 45_034);
    }
}

/// Crazed Rage (44807's 44806): only on Kalecgos and Sathrovarr, unless banished.
@spell("spell_crazed_rage") @spellIds(44_806)
struct CrazedRage
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if ((e.target.entry != kalecgosDragon && e.target.entry != sathrovarr) || s.hasAura(e.target, 44_836))
            s.exclude();
    }
}

// Brutallus ----------------------------------------------------------------------------------------------------------

@creature("boss_brutallus")
struct Brutallus
{
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(360_000), say: 25_635,
            when: { check: "fighting" } },
        { label: "meteorSlash", spell: 45_150, aim: Aim.self, first: span(11_000), every: span(11_000),
          when: { check: "fighting" } },
        { label: "stomp", spell: 45_185, aim: Aim.victim, first: span(30_000), every: span(30_000),
          when: { check: "fighting" } },
        { label: "burn", spell: 45_141, aim: Aim.randomPlayerNotVictim, first: span(20_000), every: span(20_000),
          when: { check: "fighting" } },
    ];
    Abilities!abilities casts;
    static immutable Beat[] intro = [
        { at: 0, call: "madrigosaComes" },
        { at: 6000, call: "iceBarrier" },
        { at: 13_000, call: "madrigosaAsks" },
        // "Puny lizard! Death is the only answer you'll find here!"
        { at: 20_000, say: -1_580_017, call: "fightHer" },
        { at: 26_000, call: "frostBreath" },
        { at: 32_000, call: "iceBlock" },
        { at: 37_000, call: "frostBlast" },
        { at: 44_000, spell: 34_098, call: "flameRing" },    // ClearAllDebuffs
        { at: 45_000, say: -1_580_018, call: "ringEnds" },    // "Bagh! Your magic is weak!"
        { at: 49_000, call: "felFireball" },
        { at: 54_000, call: "madrigosaLands" },
        { at: 57_000, call: "encapsulate" },
        { at: 64_000, call: "lifted" },
        { at: 66_000, say: -1_580_019, call: "falls" },       // "I will crush you!"
        { at: 71_000, call: "charge" },
        { at: 72_000, call: "madrigosaDies" },
        { at: 77_000, call: "feignDeath" },
        { at: 85_000, say: -1_580_020, spell: 17_683 },        // "That was fun, but I still await a true challenge!"
        { at: 93_000, say: -1_580_021, call: "breakIce" },    // "Come try your luck!"
    ];
    Sequence!(intro, "intro") scene;
    EntityRef madrigosaRef;
    bool introStarted, introDone;
    // own timers: his words now and then in a fight; Madrigosa's Frostbolts in the intro, her life kept while they
    // fight (her death prevented, as CMaNGOS-tbc's).
    enum Step : ubyte { love, frostbolt, spared }
    Schedule!Step steps;

    bool fighting(ref CreatureContext me) { return introDone; }

    void on(ref CreatureContext me, const ref Spawned e) { const Reset r; on(me, r); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!me.hasAura(me.self, 42_459)) // Dual Wield
            me.castSelf(42_459, triggered: true);
        steps.cancel(Step.love);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (e.enemy.entry == madrigosa)
            return;
        me.say(-1_580_022); // "Ah, more lambs to the slaughter!"
        steps.after(Step.love, (10_000 + me.random(7001)).msecs);
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 25_629, 25_630, 25_631); }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.say(-1_580_030); // "Agghh! Well done! Now this gets... interesting..."
        me.castSelf(45_884, triggered: true); // Summon Brutallus Death Cloud
        steps.clear();
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == brutallusIntro && !introStarted && !me.inCombat)
        {
            introStarted = true;
            scene.start();
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.love:
            static immutable int[3] love = [-1_580_026, -1_580_027, -1_580_028]; // "Bring the fight to me!", ...
            const roll = me.random(5);
            if (roll < 3)
                me.say(love[roll]);
            steps.after(Step.love, (15_000 + me.random(8001)).msecs);
            break;
        case Step.spared:
            if (madrigosaRef && me.alive(madrigosaRef) && scene.busy)
            {
                if (me.healthPercentOf(madrigosaRef) < 50)
                    me.setHealthPercent(100, madrigosaRef);
                steps.after(Step.spared, 500.msecs);
            }
            break;
        case Step.frostbolt:
            if (madrigosaRef)
                me.castAs(madrigosaRef, 44_843, me.self, triggered: true); // Frostbolt
            steps.after(Step.frostbolt, (1000 + me.random(1001)).msecs);
            break;
        }
    }

    // The intro's beats.
    void madrigosaComes(ref CreatureContext me)
    {
        madrigosaRef = me.summon(madrigosa, Location(1470.362f, 738.1818f, 64.16677f, 4.625123f));
        if (madrigosaRef)
            me.moveCreature(madrigosaRef, Location(1463.82f, 661.212f, 39.234f), 0, run: true);
    }

    void iceBarrier(ref CreatureContext me)
    {
        if (!madrigosaRef)
            return;
        me.sayOther(madrigosaRef, -1_580_031); // "Hold, friends! There is information to be had ..."
        me.castAs(madrigosaRef, 46_609, madrigosaRef, triggered: true); // Freeze
        me.signalDungeon(iceBarrierShut, 1);
    }

    void madrigosaAsks(ref CreatureContext me)
    {
        if (!madrigosaRef)
            return;
        me.sayOther(madrigosaRef, -1_580_032); // "Where is Anveena, demon? What has become of Kalec?"
        me.moveCreature(madrigosaRef, felmystAt, 0, run: true);
    }

    void fightHer(ref CreatureContext me)
    {
        if (!madrigosaRef)
            return;
        me.unitFlagsOf(madrigosaRef, UnitFlag.immuneToNpc, set: false);
        me.attack(madrigosaRef);
        steps.after(Step.spared, 500.msecs);
    }

    void frostBreath(ref CreatureContext me)
    {
        if (madrigosaRef)
            me.castAs(madrigosaRef, 45_065, me.self, triggered: true); // Frost Breath
    }

    void iceBlock(ref CreatureContext me)
    {
        me.melee(on: false);
        me.rooted(on: true);
        if (madrigosaRef)
            me.moveCreature(madrigosaRef, Location(1463.82f, 661.212f, 39.234f), 2, run: true);
    }

    void frostBlast(ref CreatureContext me)
    {
        if (!madrigosaRef)
            return;
        me.sayOther(madrigosaRef, -1_580_033); // "You will tell me where they are!"
        me.castAs(madrigosaRef, 45_203, me.self, triggered: true); // Frost Blast
        steps.after(Step.frostbolt, 2.seconds);
    }

    void flameRing(ref CreatureContext me) { me.castSelf(44_874, triggered: true); } // Flame Ring
    void ringEnds(ref CreatureContext me) { me.removeAura(me.self, 44_874); }

    void felFireball(ref CreatureContext me)
    {
        if (madrigosaRef)
            me.castSpell(44_844, madrigosaRef, triggered: true); // Fel Fireball
    }

    void madrigosaLands(ref CreatureContext me)
    {
        steps.cancel(Step.frostbolt);
        if (madrigosaRef)
            me.moveCreature(madrigosaRef, Location(1464.6943f, 652.1426f, 20.81918f), 4);
    }

    void encapsulate(ref CreatureContext me)
    {
        me.rooted(on: false);
        me.combatMovement(on: false);
        if (!madrigosaRef)
            return;
        me.sayOther(madrigosaRef, -1_580_034); // "Speak! I grow weary of asking!"
        me.castAs(madrigosaRef, 44_883, me.self, triggered: true); // Encapsulate
        me.removeAura(madrigosaRef, 44_844);
    }

    void lifted(ref CreatureContext me) { me.moveNow(Location(1463.13f, 578.7533f, 44.51308f), 3, run: true); }
    void falls(ref CreatureContext me) { me.removeAura(me.self, 44_883); }

    void charge(ref CreatureContext me)
    {
        me.melee(on: true);
        me.combatMovement(on: true);
        if (madrigosaRef)
            me.castSpell(44_884, madrigosaRef, triggered: true); // Charge
    }

    void madrigosaDies(ref CreatureContext me)
    {
        if (!madrigosaRef)
            return;
        me.sayOther(madrigosaRef, -1_580_035); // "Malygos, my lord... I did my... best."
        foreach (aura; [44_883u, 45_203u, 44_844u])
            me.removeAura(madrigosaRef, aura);
        me.unitFlagsOf(madrigosaRef, UnitFlag.uninteractible | UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer);
        me.castAs(madrigosaRef, 45_066, madrigosaRef, triggered: true); // Self Stun
        me.evade();
    }

    void feignDeath(ref CreatureContext me)
    {
        if (!madrigosaRef)
            return;
        me.removeAura(madrigosaRef, 45_066);
        me.castAs(madrigosaRef, 29_266, madrigosaRef, triggered: true); // Permanent Feign Death
    }

    void breakIce(ref CreatureContext me)
    {
        introDone = true;
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.castSelf(46_637, triggered: true); // Break Ice
        me.signalDungeon(iceBarrierShut, 0);
    }
}

/// Burn (45141, and its spread 45151): on one not already burning, who burns (46394).
@spell("spell_burn_brutallus")
struct BurnBrutallus
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (s.hasAura(e.target, 46_394))
            s.exclude();
    }

    void on(ref SpellContext s, const ref EffectHit e)
    {
        s.castSpell(e.target, 46_394, e.target, triggered: true); // Burn
    }
}

/// Burn's fire (46394): doubling each eleven ticks.
@spell("spell_burn_damage_brutallus") @spellIds(46_394)
struct BurnDamage
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        if (e.effect == 0 && e.tick > 1)
            s.setAmount(e.amount << ((e.tick - 1) / 11));
    }
}

/// Stomp (45185): Burn goes from its target.
@spell("spell_stomp_brutallus")
struct StompBrutallus
{
    void on(ref SpellContext s, const ref EffectHit e) { s.removeAura(e.target, 46_394); }
}

/// Meteor Slash (45150; Kaz'rogal's Malevolent Cleave, 31436): its damage shared among those it strikes.
@spell("spell_split_damage")
struct SplitDamage
{
    void on(ref SpellContext s, const ref EffectDamage e)
    {
        if (e.targets > 1)
            s.setAmount(e.value / cast(int) e.targets);
    }
}
