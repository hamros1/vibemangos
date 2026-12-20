/// Auchenai Crypts on builds 8606 and 12340. The ordinary dungeon records both boss kills.
module dmangos.content.auchenai;

import core.time : Duration, minutes;
import dmangos.scripting;
import dmangos.scripting.encounter : where, retry;

private enum : uint { focus = 18_374, stolenSoul = 18_441, avatar = 18_478, dore = 19_412 }
enum Tag copyDisplay = tag!"auchenai.copy_display", releaseSoul = tag!"auchenai.release_soul";

@tunables("boss_shirrak")
struct ShirrakNumbers
{
    @source("estimate between pulses of the four-second Inhibit Magic debuff") Duration inhibitEvery = 2.seconds;
    @source("estimate cross-checked with ScriptDev2: each 15 yards costs one stack") float bandWidth = 15;
    @source("Ten Ton Hammer, 2007: three blasts at the marked spot") uint blastCount = 3;
    @source("estimate: one second between the three blasts") Duration blastEvery = 1.seconds;
}

private uint inhibitStacks(float yards)
{
    const width = tuned!ShirrakNumbers.bandWidth;
    if (width <= 0 || yards > 3 * width) return 1;
    if (yards > 2 * width) return 2;
    return yards > width ? 3 : 4;
}

immutable SpellRule[] spellRules = [SpellRule(32_264, auraStacksAtDistance: &inhibitStacks)];

@creature("boss_shirrak")
struct Shirrak
{
    enum Step : ubyte { inhibit, focusFire, blast }
    Schedule!Step steps;
    EntityRef marker;
    uint left;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.inhibit, 100.msecs);
        // Both database spell lists schedule server spell 32291 every 15 seconds.
        steps.after(Step.focusFire, 15.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        auto n = tuned!ShirrakNumbers;
        final switch (step)
        {
        case Step.inhibit:
            me.castSelf(32_264, triggered: true); // SpellRadius.dbc: 55 yards.
            steps.after(step, n.inhibitEvery);
            break;
        case Step.focusFire:
            auto who = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            if (!who) who = me.victim;
            if (who)
            {
                me.sayText(19_321, who);
                marker = me.summon(focus, where(me, who));
                left = n.blastCount;
                // Focus Target Visual (32286) lasts five seconds.
                if (marker && left) steps.after(Step.blast, 5.seconds);
            }
            steps.after(step, 15.seconds);
            break;
        case Step.blast:
            if (!marker || !me.alive(marker) || !left) return;
            me.castAs(marker, me.entryOf(me.self) == 20_318 ? 38_382 : 32_302, marker, triggered: true);
            if (--left) steps.after(step, n.blastEvery);
            else { me.despawn(marker); marker = EntityRef.init; }
            break;
        }
    }
    private void reset(ref CreatureContext me)
    {
        steps.clear();
        if (marker) me.despawn(marker);
        marker = EntityRef.init;
    }
    void on(ref CreatureContext me, const ref Evaded e) { reset(me); }
    void on(ref CreatureContext me, const ref Died e) { reset(me); }
}

@tunables("boss_exarch_maladaar")
struct MaladaarNumbers
{
    @source("Ten Ton Hammer normal-mode account: 15 percent") uint avatarHealth = 15;
    @source("May 2007 heroic account: around 25 percent; also ScriptDev2") uint heroicAvatarHealth = 25;
    @source("ScriptDev2 estimate for D'ore's quest window after the kill") Duration doreLifetime = 10.minutes;
}

@creature("boss_exarch_maladaar")
struct Maladaar
{
    enum Step : ubyte { summonAvatar }
    Schedule!Step steps;
    bool called;
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(17_647 + me.random(3)); }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        auto n = tuned!MaladaarNumbers;
        const threshold = me.entryOf(me.self) == 20_306 ? n.heroicAvatarHealth : n.avatarHealth;
        if (!called && e.after && e.after <= threshold)
        { called = true; steps.after(Step.summonAvatar, 100.msecs); }
    }
    void on(ref CreatureContext me, Step step)
    {
        if (me.castSelf(32_424) == ActionResult.ok) me.sayText(15_466);
        else steps.after(step, retry);
    }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 32_346) me.sayText(17_645);
        if (e.spell == 32_421) me.sayText(17_644);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_650 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.sayText(17_646);
        me.summon(dore, me.location, cast(uint) tuned!MaladaarNumbers.doreLifetime.total!"msecs");
    }
    void on(ref CreatureContext me, const ref Evaded e)
    {
        called = false;
        steps.clear();
        EntityRef[16] found;
        foreach (s; found[0 .. me.creaturesNearby(stolenSoul, 150, found[])]) me.signal(s, releaseSoul);
        foreach (s; found[0 .. me.creaturesNearby(avatar, 150, found[])]) me.despawn(s);
    }
}

@spell("spell_maladaar_stolen_soul") @spellIds(32_346)
struct StealSoul
{
    void on(ref SpellContext it, const ref EffectDamage e)
    {
        if (!e.target.isPlayer || e.effect != 0) return;
        auto soul = it.summon(stolenSoul, it.location(e.target), 0, e.target);
        if (soul) it.signal(soul, copyDisplay, cast(int) it.nativeDisplay(e.target));
    }
}

@creature("mob_stolen_soul")
struct StolenSoul
{
    EntityRef copied;
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (copied || !e.enemy.isPlayer) return;
        copied = e.enemy;
        me.spellList(1_844_100 + me.classOf(copied)); // Nine class-specific lists in the world database.
        me.castSelf(32_395, triggered: true);
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == copyDisplay) me.display(e.value);
        if (e.id == releaseSoul) { release(me); me.despawn(); }
    }
    private void release(ref CreatureContext me)
    {
        if (copied) me.removeAura(copied, 32_346);
    }
    void on(ref CreatureContext me, const ref Died e) { release(me); }
    void on(ref CreatureContext me, const ref Evaded e) { release(me); me.despawn(); }
}
