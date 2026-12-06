/**
 * 3.3.5a's dual talent specialization (patch 3.1.0: "Dual Talent Specialization", from level 40 for 1,000 gold at a
 * class trainer), mixed into `dmangos.world.character.talenthandlers.Talents`. A player has one talent group or two;
 * the one in use is its talents, glyphs and action bars as they are, the other is kept aside: its talent spells,
 * its six glyphs and its 144 buttons. Spell 63624's effect 161 makes two groups (63651's one again); 63644's and
 * 63645's effect 162 swaps to the second or the first: the talents of the one in use are unlearned, the other's
 * learned, the glyphs and the buttons traded, the points left counted again. The second group's buttons begin as
 * a copy of the first's, and a swap needs no trainer (the cores' estimate, TrinityCore 3.3.5
 * `Player::UpdateSpecCount`, `Player::ActivateSpec`). The client is told both groups (`SMSG_TALENTS_INFO`, the
 * client's `ReadTalentGroups`, baaronz/decomp).
 */
module dmangos.world.character.talentgroups;

/// The level and the price of the second group (patch 3.1.0).
enum uint dualSpecLevel = 40;
/// ditto
enum uint dualSpecPrice = 1000 * 10_000;

/// See the module documentation.
mixin template TalentGroups()
{
    private ubyte talentGroupCount = 1; /// one or two
    private ubyte activeGroup;          /// the one in use
    private uint[] otherSpells;         /// the other group's talent spells
    private ushort[6] otherGlyphs;      /// ditto: its glyphs, by slot
    private uint[] otherButtons;        /// ditto: its action buttons, packed

    /// Whether the player may buy a second group (at a trainer of its class).
    package(dmangos.world) bool mayBuyDualSpec() const
    {
        import dmangos.world.character.talentgroups : dualSpecLevel;

        return talentGroupCount < 2 && me.player.data.level >= dualSpecLevel;
    }

    /// The class trainer's option: the second group bought, if the player can pay.
    package(dmangos.world) void buyDualSpec()
    {
        import dmangos.world.character.talentgroups : dualSpecPrice;
        import dmangos.world.core.money : Copper;

        if (!mayBuyDualSpec() || !me.player.canAfford(Copper(dualSpecPrice)))
            return;
        me.player.pay(Copper(dualSpecPrice));
        setTalentGroups(2);
    }

    /// Effect 161: `count` talent groups (one or two).
    package(dmangos.world) void setTalentGroups(int count)
    {
        if (count < 1 || count > 2 || count == talentGroupCount || me.player is null)
            return;
        if (count == 1)
        {
            activateTalentGroup(0);
            otherSpells = null;
            otherGlyphs = otherGlyphs.init;
            otherButtons = null;
        }
        else
            otherButtons = me.player.actionButtons[].dup;
        talentGroupCount = cast(ubyte) count;
        saveTalentGroups();
        me.flushPlayerChanges();
        sendTalentsInfo();
    }

    /// Effect 162: the talent group `group` (0 the first) in use.
    package(dmangos.world) void activateTalentGroup(uint group)
    {
        import dmangos.world.objects.updatefields : PLAYER_CHARACTER_POINTS1, PLAYER_FIELD_GLYPHS_1;

        if (group >= talentGroupCount || group == activeGroup || me.player is null)
            return;
        // Out: the talents, their auras with them, and the glyphs' auras.
        uint[] spells;
        foreach (id; 0 .. env.clientData.talents.idLimit)
            if (const talent = env.clientData.talents.lookup(id))
                foreach (spell; talent.rankId)
                    if (spell && me.player.knowsSpell(spell))
                    {
                        spells ~= spell;
                        if (auto aura = me.player.auras.find(spell))
                            me.auras.removeAura(aura);
                        me.gmActions.unlearn(spell);
                    }
        ushort[6] glyphs = glyphsOf(me.player);
        foreach (slot, glyph; glyphs)
            if (const properties = env.clientData.glyphProperties.lookup(glyph))
                if (auto aura = me.player.auras.find(properties.spellId))
                    me.auras.removeAura(aura);
        // In: the other group's.
        foreach (spell; otherSpells)
        {
            me.gmActions.learn(spell);
            if (const info = env.worldData.spells.spell(spell))
                applyPassive(info);
        }
        foreach (slot, glyph; otherGlyphs)
        {
            me.player.values.set!PLAYER_FIELD_GLYPHS_1(slot, glyph);
            env.worldDatabase.saveGlyph(me.player.data.guid, cast(uint) slot, glyph);
            if (const properties = env.clientData.glyphProperties.lookup(glyph))
                if (const info = env.worldData.spells.spell(properties.spellId))
                    applyPassive(info);
        }
        swapButtons();
        otherSpells = spells;
        otherGlyphs = glyphs;
        activeGroup = cast(ubyte) group;
        uint spent;
        foreach (r; talentRanks(env.clientData, me.player))
            spent += r.rank + 1;
        const earned = me.player.talentPointsEarned(me.player.data.level, env.worldData);
        me.player.values.set!PLAYER_CHARACTER_POINTS1(earned > spent ? earned - spent : 0);
        refreshEquipBoundPassives();
        refreshFormBoundPassives();
        saveTalentGroups();
        me.flushPlayerChanges();
        sendTalentsInfo();
    }

    private void swapButtons()
    {
        import dmangos.protocol.client : ServerActionButtons;
        import dmangos.protocol.packet : packet;

        auto buttons = me.player.actionButtons[].dup;
        foreach (b, ref packed; me.player.actionButtons)
        {
            const now = b < otherButtons.length ? otherButtons[b] : 0;
            if (now == packed)
                continue;
            packed = now;
            env.worldDatabase.setActionButton(me.player.data.guid, cast(ubyte) b, now & 0x00FF_FFFF,
                cast(ubyte)(now >> 24));
        }
        otherButtons = buttons;
        ServerActionButtons message;
        message.buttons = me.player.actionButtons;
        me.deliver(packet(message));
    }

    /// The two groups as `SMSG_TALENTS_INFO` sends them, in order; one if there is one.
    private auto talentGroupsShown()
    {
        import dmangos.protocol.spell : TalentGroup, TalentRank;
        import dmangos.world.data.clientdata : maxTalentRank;

        auto live = TalentGroup(talentRanks(env.clientData, me.player), glyphsOf(me.player));
        if (talentGroupCount < 2)
            return [live];
        TalentRank[] ranks;
        foreach (id; 0 .. env.clientData.talents.idLimit)
            if (const talent = env.clientData.talents.lookup(id))
                foreach_reverse (k; 0 .. maxTalentRank)
                {
                    import std.algorithm.searching : canFind;

                    if (talent.rankId[k] && otherSpells.canFind(talent.rankId[k]))
                    {
                        ranks ~= TalentRank(talent.talentId, cast(ubyte) k);
                        break;
                    }
                }
        auto other = TalentGroup(ranks, otherGlyphs);
        return activeGroup == 0 ? [live, other] : [other, live];
    }

    /// `dmangos_talent_group`'s state: "count active;spells;glyphs;buttons", numbers by spaces (null: one group).
    private string groupsState() const
    {
        import std.format : format;

        if (talentGroupCount < 2)
            return null;
        return format!"%s %s;%(%s %);%(%s %);%(%s %)"(talentGroupCount, activeGroup, otherSpells, otherGlyphs[],
            otherButtons);
    }

    private void saveTalentGroups()
    {
        env.worldDatabase.saveTalentGroups(me.player.data.guid, groupsState());
    }

    /// The groups saved (at login; again after a handoff).
    private void loadTalentGroups()
    {
        import std.algorithm.iteration : filter, map, splitter;
        import std.array : array, split;
        import std.conv : ConvException, to;

        const state = env.worldDatabase.loadTalentGroups(me.player.data.guid);
        if (state.length == 0)
            return;
        try
        {
            const parts = state.split(';');
            if (parts.length != 4)
                return;
            const head = parts[0].split(' ');
            if (head.length != 2)
                return;
            talentGroupCount = head[0].to!ubyte == 2 ? 2 : 1;
            activeGroup = head[1].to!ubyte < talentGroupCount ? head[1].to!ubyte : 0;
            otherSpells = parts[1].splitter(' ').filter!(x => x.length).map!(to!uint).array;
            foreach (slot, g; parts[2].splitter(' ').filter!(x => x.length).map!(to!ushort).array)
                if (slot < otherGlyphs.length)
                    otherGlyphs[slot] = g;
            otherButtons = parts[3].splitter(' ').filter!(x => x.length).map!(to!uint).array;
        }
        catch (ConvException)
            talentGroupCount = 1;
    }
}

unittest
{
    static assert(dualSpecPrice == 10_000_000); // 1,000 gold
}
