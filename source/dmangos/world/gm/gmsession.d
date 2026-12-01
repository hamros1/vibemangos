/**
 * A GM's session state: its toggles (the tag, visibility, whispers, ...), kept across a handoff and a crash.
 */
module dmangos.world.gm.gmsession;


final class GmSession
{
    import dmangos.world.character.player : PlayerFlags;
    import dmangos.log : warning;
    import dmangos.world.character : Character;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;

    ///
    this(Character me, WorldEnvironment env)
    {
        this.me = me;
        this.env = env;
    }

    /// The toggles, a bit each (`gmToggles`), and what the account's staff role must allow to have each restored.
    private static immutable string[9] gmToggleCapabilities = [
        "testing.cheats", // `.cheat triggerpass`
        "testing.cheats", // `.cheat cooldown`
        "testing.cheats", // `.cheat casttime`
        "testing.cheats", // `.cheat god`
        "testing.cheats", // `.cheat power`
        "staff.presence", // `.invincible` (and `.invisible`'s invincibility)
        "staff.tag",      // the GM tag: `.gm on`, `.gm whisperblock`
        "staff.tag",      // the <GM> flag shown with it: `.gm on`
        "staff.presence", // `.invisible`
    ];

    private enum ubyte gmSessionVersion = 1;

    package(dmangos.world) string gmSessionWritten;  // a gateway's login: its `dmangos_gm_session` row, as this node last wrote it

    package(dmangos.world) ushort gmTogglesWritten;  // ditto, the toggles in it

    /// This session's GM toggles, a bit each, in `gmToggleCapabilities`' order.
    package(dmangos.world) ushort gmToggles() const
    {
        ushort bits;
        void flag(uint bit, bool on)
        {
            if (on)
                bits |= 1 << bit;
        }

        flag(0, me.triggerpassCheat);
        flag(1, me.cooldownCheat);
        flag(2, me.castTimeCheat);
        flag(3, me.godModeCheat);
        flag(4, me.powerCheat);
        flag(5, me.invincible);
        flag(6, me.player.gmTagOn);
        flag(7, me.player.hasFlag(PlayerFlags.gm));
        flag(8, me.player.gmInvisible);
        return bits;
    }

    package(dmangos.world) void writeGmSession(ref ByteWriter state) const
    {
        state.put(gmToggles());
        state.put(cast(uint) me.gmTargets.length);
        foreach (guid; me.gmTargets.byKey)
            state.put(guid);
    }

    /**
     * The toggles `writeGmSession` wrote. `allowedOnly`, only those the account's staff role allows now, and
     * `.gm allowwhispers`' players only with `staff.support`: a checkpoint read back never grants a cheat.
     */
    package(dmangos.world) void readGmSession(ref ByteReader state, bool allowedOnly)
    {
        import dmangos.bytes : PacketException;

        const bits = state.read!ushort;
        if (bits >> gmToggleCapabilities.length)
            throw new PacketException("unknown GM session toggle");
        bool on(uint bit)
        {
            return (bits & (1 << bit)) && (!allowedOnly || me.allowsStaff(gmToggleCapabilities[bit]));
        }

        me.triggerpassCheat = on(0);
        me.cooldownCheat = on(1);
        me.castTimeCheat = on(2);
        me.godModeCheat = on(3);
        me.powerCheat = on(4);
        me.invincible = on(5);
        me.player.gmTagOn = on(6);
        me.player.setFlag(PlayerFlags.gm, on(7));
        me.player.gmInvisible = on(8);
        const allowed = state.read!uint;
        if (allowed > state.remaining / ulong.sizeof)
            throw new PacketException("invalid GM whisper list");
        me.gmTargets = null;
        foreach (_; 0 .. allowed)
        {
            const guid = state.read!ulong;
            if (!allowedOnly || me.allowsStaff("staff.support"))
                me.gmTargets[guid] = true;
        }
    }

    /**
     * A gateway's login: its GM toggles, written as they change (checked each tick, the whisper list at each save),
     * so that the login restored from its checkpoint after a crash keeps them (`restoreGmSession`). `full` compares
     * the whole state, not only the toggles.
     */
    package(dmangos.world) void checkpointGmSession(bool full)
    {
        import dmangos.world.instances.scripthost : toHex;

        const home = me.connection.gatewayHome;
        if (!home.node || me.player is null)
            return;
        const toggles = gmToggles();
        if (me.gmSessionKnown && !full && toggles == gmTogglesWritten)
            return;
        string state;
        if (toggles || me.gmTargets.length)
        {
            ByteWriter checkpoint;
            checkpoint.put(gmSessionVersion);
            checkpoint.put(home.node);
            checkpoint.put(home.incarnation);
            writeGmSession(checkpoint);
            state = toHex(checkpoint.data);
        }
        if (me.gmSessionKnown && state == gmSessionWritten)
        {
            gmTogglesWritten = toggles;
            return;
        }
        if (!env.canWrite())
            return;
        env.worldDatabase.saveGmSession(me.player.data.guid, state);
        gmSessionWritten = state;
        gmTogglesWritten = toggles;
        me.gmSessionKnown = true;
    }

    /**
     * Entering the world: a gateway's login restored after a crash gets the GM toggles its checkpoint holds, as far
     * as the account's staff role allows them now. Before the player is shown: the GM flag and `.invisible` are part
     * of what others see. Any other login starts without, and the first tick writes that.
     */
    package(dmangos.world) void restoreGmSession(scope const(imported!"dmangos.world.session".GatewayRecoveryCheckpoints)* checkpoints)
    {
        import dmangos.world.instances.scripthost : fromHex;

        me.gmSessionKnown = false;
        if (checkpoints is null || !checkpoints.gmSession.length)
            return;
        try
        {
            auto state = ByteReader(fromHex(checkpoints.gmSession));
            const home = me.connection.gatewayHome;
            if (state.read!ubyte == gmSessionVersion && state.read!ushort == home.node
                && state.read!ulong == home.incarnation)
                readGmSession(state, true);
        }
        catch (Exception error)
            warning!"%s: could not restore the GM toggles of '%s': %s"(me.remoteAddress, me.player.data.name, error.msg);
    }
}
