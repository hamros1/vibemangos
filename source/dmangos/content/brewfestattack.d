/// The Dark Iron attack at the two Brewfest camps. The attack follows game event 86, a child of Brewfest.
module dmangos.content.brewfestattack;

import dmangos.scripting;

private enum uint guzzler = 23_709, spawnBunny = 23_894;
private enum Tag mugHit = tag!"brewfestattack.mug";
private immutable uint[3][2] campKegs = [[23_700, 23_702, 23_706], [24_372, 24_373, 23_706]];

@creature("npc_brewfest_attack")
struct DarkIronAttack
{
    enum Step : ubyte { watch, sendWave, retreat }
    Schedule!Step steps;
    EntityRef[16] attackers;
    bool active, sawEvent;
    bool horde;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        const spawn = cast(uint)(me.self.guid & 0xFF_FFFF);
        // The world database has multiple event generators in each camp. One owns each attack.
        if (spawn != 101_311 && spawn != 101_375)
            return;
        horde = spawn == 101_375;
        steps.every(Step.watch, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.watch:
            watchEvent(me);
            break;
        case Step.sendWave:
            sendWave(me);
            break;
        case Step.retreat:
            endAttack(me, hasLivingKeg(me));
            break;
        }
    }

    private void watchEvent(ref CreatureContext me)
    {
        const event = me.gameEventActive(86);
        if (event && !sawEvent)
        {
            active = hasLivingKeg(me);
            if (active)
            {
                me.summonObject(186_685, me.location, 12);
                steps.every(Step.sendWave, 2.seconds, 12.seconds);
                steps.after(Step.retreat, 5 * 60.seconds);
            }
        }
        else if (!event && active)
            endAttack(me, defended: false);
        sawEvent = event;
    }

    private bool hasLivingKeg(ref CreatureContext me)
    {
        foreach (entry; campKegs[horde])
            if (me.creatureNearby(entry, 100))
                return true;
        return false;
    }

    private void sendWave(ref CreatureContext me)
    {
        if (!hasLivingKeg(me))
        {
            endAttack(me, defended: false);
            return;
        }
        EntityRef[32] bunnies;
        const count = me.creaturesNearby(spawnBunny, 45, bunnies[]);
        if (!count)
            return;
        uint sent;
        foreach (ref attacker; attackers)
        {
            Location at;
            if (attacker && me.locationOf(attacker, at) && me.alive(attacker))
                continue;
            const bunny = bunnies[me.random(cast(uint) count)];
            if (me.locationOf(bunny, at))
                attacker = me.summon(guzzler, at, 45_000);
            if (++sent == 4)
                break;
        }
    }

    private void endAttack(ref CreatureContext me, bool defended)
    {
        steps.cancel(Step.sendWave);
        steps.cancel(Step.retreat);
        active = false;
        foreach (ref attacker; attackers)
        {
            if (attacker)
                me.despawn(attacker);
            attacker = EntityRef.init;
        }
        if (defended)
            me.summonObject(horde ? 189_990 : 189_989, me.location, 5 * 60);
    }
}

@creature("npc_brewfest_guzzler")
struct DarkIronGuzzler
{
    // own timers: search again when a keg is destroyed while the guzzler is still alive.
    enum Step : ubyte { findKeg }
    Schedule!Step steps;
    EntityRef keg;
    bool knockedOut;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.immuneToPlayer);
        steps.every(Step.findKeg, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (keg && me.alive(keg))
        {
            if (me.distanceTo(keg) < 6)
                me.castSelf(42_393, triggered: true); // Attack Keg, aimed at the nearby festival kegs.
            else if (!me.moving)
                approachKeg(me);
            return;
        }
        keg = EntityRef.init;
        float distance = float.infinity;
        foreach (ref camp; campKegs)
            foreach (entry; camp)
                if (const candidate = me.creatureNearby(entry, 100))
                {
                    const near = me.distanceTo(candidate);
                    if (near < distance)
                    {
                        keg = candidate;
                        distance = near;
                    }
                }
        if (keg)
            approachKeg(me);
    }

    private void approachKeg(ref CreatureContext me)
    {
        Location at;
        if (me.locationOf(keg, at))
            me.moveNow(at, 1);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != mugHit || knockedOut || !e.from.isPlayer)
            return;
        knockedOut = true;
        steps.clear();
        me.killCredit(e.from, guzzler);
        me.castAs(e.from, 42_518, e.from, triggered: true); // Complimentary Brewfest Sampler
        me.emote(64);
        me.despawn(600);
    }
}

@spell("spell_brewfest_throw_mug") @spellIds(42_300)
struct ThrowBrewfestMug
{
    void on(ref SpellContext it, const ref DestinationChosen e)
    {
        if (!e.caster.isPlayer)
            return;
        EntityRef[24] attackers;
        EntityRef closest;
        float distance = 8 * 8;
        foreach (enemy; attackers[0 .. it.creaturesNearby(e.caster, guzzler, 30, attackers[])])
        {
            const square = it.location(enemy).distanceSq(e.at);
            if (square < distance)
            {
                closest = enemy;
                distance = square;
            }
        }
        if (closest)
            it.signal(closest, mugHit);
    }
}
