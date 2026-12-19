/**
 * A player's spell cooldowns: when each spell, and each cooldown category, can be cast again; those saved with the
 * character; those held until an aura ends; and what the client is told of them. Held by the player's casting part
 * (`Spells.cooldowns`).
 */
module dmangos.world.spells.cooldowns;

import core.time : Duration, MonoTime, msecs, seconds;
import std.algorithm.comparison : max;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.spell : InitialCooldown, clearCooldown, cooldownEvent;
import dmangos.world.core.classicchanges : bloodlust, ClassicChanges, heroism, sated;
import dmangos.world.character : Character;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.modifiers : SpellModOp;
import dmangos.world.spells.spellhandlers : Spells;

/// See the module documentation.
final class SpellCooldowns
{
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.character.itemuse : ItemUse;
    import dmangos.world.character.roles : peer, ConnectedPlayer;
    private ConnectedPlayer me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        GmSession gmSession;
        ItemUse itemUse;
    }
    private Spells spells;
    private WorldEnvironment env;
    private bool delegate() settleWrites; // the context's: wait until the database has what was written

    ///
    this(Character me, Spells spells, WorldEnvironment env, bool delegate() settleWrites)
    {
        this.me = me;
        this.character = me;
        this.spells = spells;
        this.env = env;
        this.settleWrites = settleWrites;
    }

    package(dmangos.world) MonoTime[uint] spellReadyAt;     // when each spell's cooldown ends
    package(dmangos.world) MonoTime[uint] categoryReadyAt;  // ... and by category
    package(dmangos.world) uint[uint] categoryOf;     // spell -> the category its cooldown started (to save and show it)
    package(dmangos.world) uint[uint] itemOf;         // spell -> the item it was cast from

    /// The cooldowns still running, saved, with when they end (Unix time).
    package(dmangos.world) void save()
    {
        import dmangos.world.data.database : CooldownRecord;

        const now = env.now(), unixNow = env.unixTime;
        CooldownRecord[] rows;
        foreach (spellId, category; categoryOf)
        {
            if (spellId in heldForEvent)
                continue;
            CooldownRecord r;
            r.spell = spellId;
            r.item = itemOf.get(spellId, 0);
            if (const at = spellId in spellReadyAt)
                if (*at > now)
                    r.spellExpires = unixNow + (*at - now).total!"seconds" + 1;
            if (category)
                if (const at = category in categoryReadyAt)
                    if (*at > now)
                    {
                        r.category = category;
                        r.categoryExpires = unixNow + (*at - now).total!"seconds" + 1;
                    }
            if (r.spellExpires || r.categoryExpires)
                rows ~= r;
        }
        env.worldDatabase.saveCooldowns(me.state.lowGuid, rows);
    }


    /// The saved cooldowns that have not ended yet, loaded.
    package(dmangos.world) void load()
    {
        const now = env.now(), unixNow = env.unixTime;
        foreach (r; env.worldDatabase.loadCooldowns(me.state.lowGuid))
        {
            if (r.spellExpires > unixNow)
                spellReadyAt[r.spell] = now + (r.spellExpires - unixNow).seconds;
            if (r.category && r.categoryExpires > unixNow)
                categoryReadyAt[r.category] = now + (r.categoryExpires - unixNow).seconds;
            if (r.spellExpires > unixNow || (r.category && r.categoryExpires > unixNow))
            {
                categoryOf[r.spell] = r.categoryExpires > unixNow ? r.category : 0;
                itemOf[r.spell] = r.item;
            }
        }
    }


    /// The cooldowns running, as `SMSG_INITIAL_SPELLS` lists them.
    package(dmangos.world) InitialCooldown[] running()
    {
        const now = env.now();
        InitialCooldown[] list;
        foreach (spellId, category; categoryOf)
        {
            const spellLeft = spellId in spellReadyAt ? spellReadyAt[spellId] - now : Duration.zero;
            const categoryLeft = category && category in categoryReadyAt ? categoryReadyAt[category] - now
                : Duration.zero;
            if ((spellLeft <= Duration.zero && categoryLeft <= Duration.zero) || (!isWotlk && spellId == sated))
                continue;
            InitialCooldown entry;
            entry.spell = cast(ushort) spellId;
            entry.item = cast(ushort) itemOf.get(spellId, 0);
            entry.category = cast(ushort) category;
            // In the initial spell list a category's cooldown is in the second number, the spell's in the first.
            if (categoryLeft > Duration.zero)
                entry.categoryMs = cast(uint) categoryLeft.total!"msecs";
            else
                entry.spellMs = cast(uint) spellLeft.total!"msecs";
            list ~= entry;
        }
        // Held in use until an aura ends (CMaNGOS's permanent cooldown: 1, and the category's high bit).
        foreach (spellId, item; heldForEvent)
        {
            InitialCooldown entry;
            entry.spell = cast(ushort) spellId;
            entry.item = cast(ushort) item;
            if (const info = env.worldData.spells.spell(spellId))
                entry.category = cast(ushort) itemUse.cooldownCategoryOf(info, item);
            entry.spellMs = 1;
            entry.categoryMs = 0x80000000;
            list ~= entry;
        }
        return list;
    }


    /// A spell's cooldown cleared: `SMSG_CLEAR_COOLDOWN`, and the spell ready again.
    package(dmangos.world) void clear(uint spell)
    {
        bool changed = spellReadyAt.remove(spell);
        // The category it started (an item's own, as a potion's), else the spell's.
        if (const category = categoryOf.get(spell, 0))
            changed |= categoryReadyAt.remove(category);
        if (const info = env.worldData.spells.spell(spell))
            if (info.category)
                changed |= categoryReadyAt.remove(info.category);
        if (changed)
            checkpoint();
        me.deliver(clearCooldown(spell, me.state.guid));
    }


    /**
     * 2.4.3 under `classic_changes.raid_wide_bloodlust`: Sated, held as a cooldown of 3.3.5a's Sated spell (saved
     * with the others, never shown: this client does not know it). Bloodlust or Heroism landed starts it.
     */
    package(dmangos.world) void sate()
    {
        enum minutes = 10;
        spellReadyAt[sated] = env.now() + (minutes * 60).seconds;
        categoryOf[sated] = 0;
        longestStarted = minutes * 60_000;
        checkpoint();
    }

    /// An aura begun on the player: Bloodlust or Heroism Sates it (`sate`).
    package(dmangos.world) void auraLanded(const Aura aura)
    {
        if (env.settings.classicChanges.raidWide(aura.spell.id))
            sate();
    }

    /// Whether the player is Sated (`sate`).
    package(dmangos.world) bool isSated()
    {
        const at = sated in spellReadyAt;
        return at !is null && *at > env.now();
    }

    /**
     * A boss killed or wiped on where the player is (`dmangos.world.instances.encounterend`): Sated ends, and
     * Bloodlust and Heroism are ready again (`raid_wide_bloodlust`); 3.3.5a's cooldowns of at least
     * `encounter_reset_cooldown_minutes` end (their own, or their category's).
     */
    package(dmangos.world) void encounterEnded(const ref ClassicChanges rules)
    {
        if (rules.raidWideBloodlust)
        {
            if (spellReadyAt.remove(sated))
                checkpoint();
            foreach (spell; [bloodlust, heroism])
                if (spell in spellReadyAt)
                    clear(spell);
        }
        if (const minutes = rules.encounterResetCooldownMinutes)
        {
            const ms = minutes * 60_000;
            foreach (spell; spellReadyAt.keys)
                if (const info = env.worldData.spells.spell(spell))
                    if (spell !in heldForEvent && (info.recoveryTime >= ms || info.categoryRecoveryTime >= ms))
                        clear(spell);
        }
    }

    /// The cooldowns of spells whose own cooldown and category's are both at most `longest` cleared (2.4.3's arena entry:
    /// 15 minutes).
    package(dmangos.world) void clearUpTo(Duration longest)
    {
        const ms = longest.total!"msecs";
        foreach (spell; spellReadyAt.keys)
            if (const info = env.worldData.spells.spell(spell))
                if (info.recoveryTime <= ms && info.categoryRecoveryTime <= ms)
                    clear(spell);
    }


    /// Clears the cooldowns of the spells known of a skill line, but `calledFrom`.
    package(dmangos.world) void clearOnLine(uint skillLine, uint calledFrom)
    {
        foreach (spell; me.state.spells.dup)
        {
            if (spell == calledFrom)
                continue;
            const abilities = env.clientData.abilitiesForSpell(spell);
            if (abilities.length && abilities[0].skillId == skillLine)
                clear(spell);
        }
    }


    /// The cooldowns of `spell`, not cast from an item, start now: its own and its category's (Reincarnation has
    /// only its category's hour), with the talents' (Improved Reincarnation).
    package(dmangos.world) void start(const(SpellInfo)* spell)
    {
        if (start(spell, 0, env.now()))
            checkpoint();
    }

    /// The cooldowns of a cast of `spell` (from the item `itemEntry`, 0: none) start at `now`: the item's, else the spell's.
    package(dmangos.world) bool start(const(SpellInfo)* spell, uint itemEntry, MonoTime now)
    {
        int recovery = spell.recoveryTime, categoryRecovery = spell.categoryRecoveryTime;
        const category = itemUse.cooldownCategoryOf(spell, itemEntry);
        if (itemEntry)
            if (const proto = itemEntry in env.worldData.items)
                foreach (i, ref use; proto.details.spells)
                    if (use.id == spell.id)
                    {
                        if (use.cooldown >= 0)
                            recovery = use.cooldown;
                        if (use.categoryCooldown >= 0)
                            categoryRecovery = use.categoryCooldown;
                        break;
                    }
        recovery = spells.spellMod(SpellModOp.cooldown, spell, recovery);
        categoryRecovery = spells.spellMod(SpellModOp.cooldown, spell, categoryRecovery);
        if (gmSession.cooldownCheat || (recovery <= 0 && (!category || categoryRecovery <= 0)))
            return false;
        if (recovery > 0)
            spellReadyAt[spell.id] = now + recovery.msecs;
        if (category && categoryRecovery > 0)
            categoryReadyAt[category] = now + categoryRecovery.msecs;
        categoryOf[spell.id] = category && categoryRecovery > 0 ? category : 0;
        itemOf[spell.id] = itemEntry;
        longestStarted = max(recovery, category ? categoryRecovery : 0);
        return true;
    }


    /// How many milliseconds are left of `spell`'s own cooldown; 0 if it is ready.
    package long left(uint spell)
    {
        const at = spell in spellReadyAt;
        return at is null ? 0 : max((*at - env.now()).total!"msecs", 0);
    }

    /// `spell` is ready `ms` from now, whatever was left of its cooldown, and the client knows.
    package void set(uint spell, int ms)
    {
        import dmangos.protocol.spell : spellCooldown, SpellLockout;

        clear(spell);
        spellReadyAt[spell] = env.now() + ms.msecs;
        longestStarted = ms;
        checkpoint();
        me.deliver(spellCooldown(me.state.guid, [SpellLockout(spell, ms)]));
    }

    /// The longest cooldown, in milliseconds, the last `start` started.
    private int longestStarted;

    /// A cooldown at least this long is saved as it starts, for every player (`checkpoint`).
    enum int savedMs = 60_000;

    /**
     * Saves the cooldowns now. A gateway's player's are saved at every change, and settled: its worker can be lost
     * while the client stays. Any other player's are saved when a long cooldown starts (a transmute's day, a
     * hearthstone's hour), queued right after what the cast wrote (its reagents, its item): a crash before the next
     * periodic save does not hand the cooldown back while what it made stays.
     */
    package(dmangos.world) void checkpoint()
    {
        if (!env.canWrite() || character.savedUnread)
            return;
        if (me.gatewayHome.node)
        {
            save();
            settleWrites();
        }
        else if (longestStarted >= savedMs)
            save();
        longestStarted = 0;
    }


    /// `spell` held in use until its aura ends (`eventEnded`), as after a login with the aura on.
    package(dmangos.world) void holdForEvent(const(SpellInfo)* spell)
    {
        if (spell.id !in heldForEvent)
            heldForEvent[spell.id] = 0;
        spellReadyAt[spell.id] = MonoTime.max;
    }


    /// The spells whose cooldown waits for their aura to end, with the item each was cast from.
    package(dmangos.world) uint[uint] heldForEvent;


    /**
     * The aura of a spell whose cooldown starts on an event ended: its cooldown starts now, and the client's
     * (`SMSG_COOLDOWN_EVENT`, CMaNGOS's `SendCooldownEvent`).
     */
    package(dmangos.world) void eventEnded(const(SpellInfo)* spell)
    {
        const item = spell.id in heldForEvent;
        if (item is null)
            return;
        const itemEntry = *item;
        heldForEvent.remove(spell.id);
        spellReadyAt.remove(spell.id);
        if (start(spell, itemEntry, env.now()))
            checkpoint();
        me.deliver(cooldownEvent(spell.id, me.state.guid));
    }

    /// Whether `spell` is off its cooldown: its own, and its category's (Ice Block's, the Hearthstone's).
    package(dmangos.world) bool ready(uint spell)
    {
        const now = env.now();
        if (auto at = spell in spellReadyAt)
            if (now < *at)
                return false;
        if (const info = env.worldData.spells.spell(spell))
            if (info.category)
                if (auto at = info.category in categoryReadyAt)
                    if (now < *at)
                        return false;
        return true;
    }

    /// Until when each school is locked out (by an interrupt).
    package(dmangos.world) MonoTime[7] schoolLockedUntil;

    /**
     * Interrupted: the school of the cast that was going is locked for `ms` (the interrupt's duration); the
     * client sees its spells of the school cooling down (`SMSG_SPELL_COOLDOWN`).
     */
    package(dmangos.world) void lockOutSchool(uint school, int ms)
    {
        import dmangos.protocol.spell : spellCooldown, SpellLockout;

        if (school >= schoolLockedUntil.length || ms <= 0)
            return;
        schoolLockedUntil[school] = env.now() + ms.msecs;
        SpellLockout[] locked;
        foreach (id; me.state.spells)
            if (const s = env.worldData.spells.spell(id))
                if (s.casting.school == school && !s.isPassive)
                    locked ~= SpellLockout(id, cast(uint) ms);
        me.deliver(spellCooldown(me.state.guid, locked));
    }
}
