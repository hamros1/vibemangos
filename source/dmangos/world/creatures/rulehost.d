/// What a script that lives by the database's rules (`dmangos.scripting.ruledriven`) asks of its creature. Mixed into
/// `dmangos.world.creatures.ai.CreatureAI`, beside `CreatureScripting`.
module dmangos.world.creatures.rulehost;

/// See the module documentation.
mixin template RuleHosting()
{
    import dmangos.scripting.api : EntityRef;
    import dmangos.scripting.rulebook : RuleBook;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.spelllinks : linkedHits;

    package(dmangos.world.creatures) RuleBook eventRules;

    RuleBook hostRules()
    {
        if (eventRules !is null)
            return eventRules;
        return lore is null ? null : lore.worldData.creatureRules;
    }

    EntityRef hostWoundedFriend(float range, uint percent)
    {
        bool selectedChannelTarget;
        if (world_ is null || percent >= 100)
            return EntityRef.init;
        return EntityRef(lowestHpFriendly(range, 99 - percent, percent: true, null, selectedChannelTarget));
    }

    EntityRef hostNearestUnit(float range, bool enemy, bool playersOnly)
    {
        import dmangos.world.combat.relations : canAttack, isEnemy, isFriend;
        import dmangos.world.combat.unit : UnitRef;

        if (world_ is null)
            return EntityRef.init;
        ulong best;
        float least = range * range;
        void consider(UnitRef unit)
        {
            if (!unit || unit.combatGuid == me.guid)
                return;
            // (an enemy is one it is hostile to, as TrinityCore's NearestHostileUnitCheck has it: not a neutral player it
            // merely could attack: Zaza and the other Cenarion Expedition druids in the Borean Tundra)
            const related = enemy ? isEnemy(relating, unit.relating, me.client) && canAttack(relating, unit.relating, me.client)
                : isFriend(relating, unit.relating, me.client);
            const d = me.position.distanceSq(unit.position);
            if (related && d <= least)
            {
                least = d;
                best = unit.combatGuid;
            }
        }
        foreach (player; world_.playersNear(me.position, range))
            if (player.alive && !player.untouchable)
                consider(player);
        if (!playersOnly)
            foreach (other; world_.creaturesNear(me.position, range))
                if (other.alive)
                    consider(world_.unitOf(other));
        return EntityRef(best);
    }

    void hostEvadeHome()
    {
        if (lore is null || world_ is null || !me.alive || inCombat_)
            return;
        lore.sendCreatureHome(world_, me);
        evadingHome = true; // (arriving, `reachedHome`)
    }

    uint hostTemplateNpcFlags()
    {
        return me.template_.npcFlags;
    }

    void hostCallForHelp(float range)
    {
        if (world_ !is null)
            scriptCallForHelp(range);
    }

    bool hostFlee()
    {
        return world_ !is null && scriptFlee();
    }

    void hostPhasesOf(EntityRef creature, uint phases)
    {
        if (auto who = world_ is null ? null : world_.creatureAt(creature.guid))
            who.map.setCreaturePhase(who, phases);
    }

    void hostHealthRegeneration(bool on)
    {
        healthStays = !on;
    }

    void hostBossFrame(bool shown, ubyte order)
    {
        import dmangos.clientversion : isWotlk;

        static if (isWotlk)
        {
            import dmangos.world.creatures.bossframes : sendBossFrame;

            sendBossFrame(me, shown, order);
        }
    }

    void hostCorpseSeconds(uint seconds)
    {
        me.corpseSeconds = seconds;
    }

    private bool healthStays; // out of combat too, its health does not come back

    /// What the world knows, for the rules of its spells elsewhere (`petrules`).
    package(dmangos.world) inout(CreatureLore) known() inout
    {
        return lore;
    }

    /// Its fighter for a strike at `target` with `hand` (`strikeFactor`).
    private auto fighterAt(UnitRef target, AttackType hand)
    {
        import dmangos.world.creatures.petrules : strikeFactor;

        auto self = me.fighter;
        self.damageDone[hand] *= strikeFactor(me, target);
        return self;
    }

    /// Its own `spell` hit `target`: its AI events and its script hear of it.
    private void tellSpellHit(ulong target, const(SpellInfo)* spell)
    {
        import dmangos.world.creatures.petrules : petSpellLanded;

        if (me.petOwner && world_ !is null)
            petSpellLanded(me, spell, world_.unit(target));
        if (spell.links.length && world_ !is null)
            if (auto unit = world_.unit(target))
                linkedHits(lore.worldData.spells, world_.unitOf(me), unit, spell);
        import dmangos.scripting.api : SpellHitTarget;

        if (!me.alive)
            return;
        if (script !is null)
            script.spellHitTarget(this, target, spell.id, 1u << spell.casting.school);
        raiseScript(SpellHitTarget(EntityRef(target), spell.id));
    }

    void hostNoticePlayers(EntityRef creature)
    {
        auto who = world_ is null ? null : world_.creatureAt(creature.guid);
        if (who !is null && who.ai !is null)
            who.ai.noticePlayersNear();
    }

    /// Each living player near, as if they came into sight.
    package(dmangos.world) void noticePlayersNear()
    {
        import dmangos.world.core.map : Map;

        if (inCombat_ || evadingHome || me.map is null)
            return;
        foreach (player; me.map.playersNear(me.position, Map.noticeDistance))
            if (me.alive && !inCombat_ && player.alive)
                moveInLineOfSight(player);
    }
}
