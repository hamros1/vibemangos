/**
 * A creature's fight as its script steers it: victim, threat, how it fights, evading (`CreatureCombatHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.combat;

/// See the module documentation.
mixin template ScriptCombat()
{
    import dmangos.scripting.api;

    EntityRef hostVictim() { return EntityRef(victim); }

    bool hostInCombat()
    {
        return inCombat_;
    }

    uint hostEnemiesMeeting(uint variable, uint op, int value)
    {
        import dmangos.world.data.worlddata : UnitCondition;

        if (world_ is null)
            return 0;
        UnitCondition test;
        test.variable[0] = variable, test.op[0] = op, test.value[0] = value;
        uint n;
        foreach (guid; threat.byKey)
            if (auto unit = world_.unit(guid))
                if (unit.alive && test.holds((v, t, out x) => conditionVariable(unit, v, t, x)))
                    ++n;
        return n;
    }

    bool hostInMeleeReach(EntityRef who)
    {
        if (world_ is null)
            return false;
        auto target = world_.unit(who.guid);
        return target && target.alive && !target.untouchable && canReachWithMelee(me.fighter, target.fighter);
    }

    void hostRangedMode(bool on, float distance)
    {
        scriptRangedMode(on, distance);
    }

    void hostMeleeSchool(uint school)
    {
        me.scriptMeleeSchool = school;
    }

    void hostSchoolImmunity(uint schoolMask, bool on)
    {
        me.scriptSchoolImmune = on ? me.scriptSchoolImmune | schoolMask : me.scriptSchoolImmune & ~schoolMask;
    }

    void hostTauntImmunity(bool on) { me.scriptTauntImmune = on; }

    void hostCombatMovement(bool on)
    {
        if (world_ !is null)
            scriptCombatMovement(on);
        else
            combatMovement_ = on;
    }

    void hostMelee(bool on)
    {
        if (world_ !is null)
            scriptMelee(on);
        else
            meleeEnabled = on;
    }

    EntityRef hostRandomTarget()
    {
        import std.random : uniform;

        if (threat.length == 0 || world_ is null)
            return EntityRef.init;
        const who = threat.keys;
        return EntityRef(who[uniform(0, who.length, world_.random)]);
    }

    void hostReactState(Reaction state)
    {
        scriptReactState(cast(uint) state);
    }

    void hostDeathPrevention(bool on)
    {
        scriptDeathPrevention(on);
    }

    void hostHoldCombat(bool on)
    {
        combatHeld = on;
    }

    void hostEvade()
    {
        if (world_ !is null)
            scriptEvade();
    }

    ActionResult hostAttackBy(EntityRef attacker, EntityRef target)
    {
        if (world_ is null)
            return ActionResult.notHere;
        auto victim_ = world_.unit(target.guid);
        if (!victim_ || !victim_.alive)
            return ActionResult.notHere;
        if (attacker.guid == me.guid)
        {
            if (!me.alive)
                return ActionResult.notAllowed;
            attackStart(victim_);
            return ActionResult.ok;
        }
        auto other = world_.creatureAt(attacker.guid);
        if (other is null || other.ai is null)
            return ActionResult.notHere;
        if (!other.alive)
            return ActionResult.notAllowed;
        other.ai.attackStart(victim_);
        return ActionResult.ok;
    }

    void hostAttackTimePercent(uint percent)
    {
        me.scriptAttackTimePercent = percent == 0 ? 100 : percent; // (its next update sets the field)
    }

    float hostThreatOf(EntityRef who)
    {
        return threatOf(who.guid);
    }

    ActionResult hostSendAiEvent(EntityRef creature, uint type)
    {
        auto who = scriptCreature(creature);
        if (who is null || who is me || who.ai is null || !who.alive)
            return ActionResult.notHere;
        who.ai.aiEventFrom(type, me, me.guid);
        return ActionResult.ok;
    }

    ActionResult hostEvadeOf(EntityRef creature)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive || who.ai is null)
            return ActionResult.notHere;
        who.ai.scriptEvade();
        return ActionResult.ok;
    }

    void hostNoThreat(bool on)
    {
        noThreat = on;
    }

    void hostScriptedCharm(bool on)
    {
        scriptedCharm = on;
    }

    EntityRef hostSelectTarget(Pick pick, uint filter, uint skip)
    {
        import std.algorithm.sorting : sort;
        import std.random : uniform;
        import dmangos.world.core.defines : Power;
        import dmangos.world.combat.unit : UnitKind;

        if (world_ is null || threat.length == 0)
            return EntityRef.init;
        const self = me.fighter;
        ulong[] list;
        foreach (guid, _; threat)
        {
            auto who = world_.unit(guid);
            if (!who || !who.alive || who.untouchable)
                continue;
            const isPlayer = who.kind == UnitKind.player;
            if ((filter & PickFilter.player) && !isPlayer)
                continue;
            if ((filter & PickFilter.notVictim) && guid == victim)
                continue;
            if (filter & (PickFilter.manaUser | PickFilter.notManaUser))
            {
                const mana = isPlayer ? who.session.state.powerType == Power.mana
                    : who.creature.values.maxMana > 0;
                if (((filter & PickFilter.manaUser) && !mana) || ((filter & PickFilter.notManaUser) && mana))
                    continue;
            }
            if (filter & (PickFilter.inMelee | PickFilter.notInMelee))
            {
                const near = canReachWithMelee(self, who.fighter);
                if (((filter & PickFilter.inMelee) && !near) || ((filter & PickFilter.notInMelee) && near))
                    continue;
            }
            list ~= guid;
        }
        float distance(ulong guid)
        {
            Position at;
            if (!world_.positionOf(guid, at))
                return float.infinity;
            return at.distanceSq(me.position);
        }
        final switch (pick)
        {
        case Pick.random, Pick.topThreat, Pick.bottomThreat:
            list.sort!((a, b) => threat[a] > threat[b] || (threat[a] == threat[b] && a < b));
            break;
        case Pick.nearest:
            list.sort!((a, b) => distance(a) < distance(b));
            break;
        case Pick.farthest:
            list.sort!((a, b) => distance(a) > distance(b));
            break;
        }
        if (skip >= list.length)
            return EntityRef.init;
        final switch (pick)
        {
        case Pick.random:
            return EntityRef(list[uniform(skip, list.length, world_.random)]);
        case Pick.topThreat, Pick.nearest, Pick.farthest:
            return EntityRef(list[skip]);
        case Pick.bottomThreat:
            return EntityRef(list[$ - 1 - skip]);
        }
    }

    size_t hostThreatList(EntityRef[] into)
    {
        import std.algorithm.sorting : sort;

        auto list = threat.keys;
        list.sort!((a, b) => threat[a] > threat[b] || (threat[a] == threat[b] && a < b));
        size_t n;
        foreach (guid; list)
            if (n < into.length)
                into[n++] = EntityRef(guid);
        return n;
    }

    ActionResult hostModifyThreat(EntityRef target, int percent)
    {
        if (!target)
        {
            foreach (guid, ref amount; threat)
                amount = percent <= -100 ? 0 : amount * (100 + percent) / 100.0f;
            return ActionResult.ok;
        }
        if (target.guid !in threat)
            return ActionResult.notHere;
        modifyThreatPercent(target.guid, percent);
        return ActionResult.ok;
    }

    void hostZoneCombat()
    {
        if (world_ !is null)
            scriptZoneCombatPulse();
    }

    ActionResult hostAddThreatOf(EntityRef creature, EntityRef target, float amount)
    {
        return castHost.hostAddThreat(creature, target, amount);
    }

    void hostFixate(EntityRef who) { fixated = who.guid; }

    void hostAddThreat(EntityRef who, float amount)
    {
        if (world_ is null || !me.alive)
            return;
        if (auto other = world_.unit(who.guid))
            addThreat(other, amount);
    }
}
