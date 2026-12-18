/**
 * A player's client settings the server keeps: account data, tutorials, action buttons and bars, the cloak and helm shown.
 */
module dmangos.world.session.settinghandlers;

import dmangos.protocol.client : updateAccountData;

final class ClientSettings
{
    import dmangos.world.character.roles : PlayerSelf;
    import dmangos.protocol.session : ClientRequestAccountData, ClientUpdateAccountData;
    import dmangos.log : warning;
    import dmangos.world.core.defines : maxActionButtons;
    import dmangos.protocol.updatefields : PLAYER_FIELD_BYTES;
    import dmangos.world.data.worlddata : CreateAction;
    import dmangos.protocol.client : ClientSetActionBarToggles, ClientSetActionButton, ClientTutorialFlag;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.character : Character;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerSelf me;

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;

    ///
    this(Character me, WorldEnvironment env)
    {
        this.me = me;
        this.env = env;
    }

    /// Whether the client's settings of `type` are the character's (else the account's): types 1, 3, 5, 6, 7.
    private static bool perCharacterData(uint type) pure nothrow @nogc @safe
    {
        enum uint perCharacterMask = 0xEA;
        return ((1u << type) & perCharacterMask) != 0;
    }

    /// The client saves its settings of a type (zlib-compressed; an empty size erases them).
    @Handles(Opcode.CMSG_UPDATE_ACCOUNT_DATA, WorldState.inWorld)
    void handleUpdateAccountData(const ClientUpdateAccountData request)
    {
        import std.zlib : uncompress;

        const type = request.type, size = request.size;
        if (type >= 8 || size > 0xFFFF)
            return;
        const perCharacter = perCharacterData(type);
        const owner = perCharacter ? cast(uint) me.state.guid : me.account.id;
        const(ubyte)[] data;
        if (size)
        {
            try
                data = cast(const(ubyte)[]) uncompress(request.data, size);
            catch (Exception e)
                return;
            // Kept as the text it is, without its final NUL.
            while (data.length && data[$ - 1] == 0)
                data = data[0 .. $ - 1];
        }
        env.worldDatabase.saveAccountData(perCharacter, owner, type, env.unixTime, data);
    }

    /// The client asks for its settings of a type: `SMSG_UPDATE_ACCOUNT_DATA`, compressed.
    @Handles(Opcode.CMSG_REQUEST_ACCOUNT_DATA, WorldState.inWorld)
    void handleRequestAccountData(const ClientRequestAccountData request)
    {
        if (request.type >= 8)
            return;
        const perCharacter = perCharacterData(request.type);
        const owner = perCharacter ? cast(uint) me.state.guid : me.account.id;
        const data = env.worldDatabase.accountData(perCharacter, owner, request.type);
        me.deliver(updateAccountData(request.type, data,
            perCharacter ? me.state.guid : 0, env.worldDatabase.accountDataTimes(perCharacter, owner)[request.type]));
    }

    /// The client hides or shows the player's helm, or its cloak.
    @Handles(Opcode.CMSG_TOGGLE_HELM, WorldState.inWorld)
    void handleToggleHelm()
    {
        import dmangos.world.character.player : PlayerFlags;
        import dmangos.protocol.updatefields : PLAYER_FLAGS;

        me.state.values.set!PLAYER_FLAGS(me.state.values.get!PLAYER_FLAGS ^ PlayerFlags.hideHelm);
        me.flushPlayerChanges();
    }

    /// ditto
    @Handles(Opcode.CMSG_TOGGLE_CLOAK, WorldState.inWorld)
    void handleToggleCloak()
    {
        import dmangos.world.character.player : PlayerFlags;
        import dmangos.protocol.updatefields : PLAYER_FLAGS;

        me.state.values.set!PLAYER_FLAGS(me.state.values.get!PLAYER_FLAGS ^ PlayerFlags.hideCloak);
        me.flushPlayerChanges();
    }

    @Handles(Opcode.CMSG_SET_ACTION_BUTTON, WorldState.inWorld)
    void handleSetActionButton(const ClientSetActionButton request)
    {
        if (request.button >= maxActionButtons)
            return;
        const action = request.packed & 0x00FF_FFFF;
        const type = cast(ubyte)(request.packed >> 24);
        if (request.packed != 0 && !env.worldData.isActionButtonDataValid(CreateAction(request.button, action, type)))
        {
            warning!"%s: '%s' tried to put invalid action %s (type %s) on button %s"(me.remoteAddress,
                me.state.name, action, type, request.button);
            return;
        }
        me.state.actionButtons[request.button] = request.packed;
        env.worldDatabase.setActionButton(me.state.lowGuid, request.button, action, type);
    }

    @Handles(Opcode.CMSG_SET_ACTIONBAR_TOGGLES, WorldState.inWorld)
    void handleSetActionBarToggles(const ClientSetActionBarToggles request)
    {
        me.state.values.setByte!PLAYER_FIELD_BYTES(2, request.toggles);
        me.state.values.clearChanges(); // the client already shows it
    }

    @Handles(Opcode.CMSG_TUTORIAL_FLAG, WorldState.inWorld)
    void handleTutorialFlag(const ClientTutorialFlag request)
    {
        if (request.flag >= 32 * me.state.data.tutorials.length)
            return;
        me.state.data.tutorials[request.flag / 32] |= 1u << (request.flag % 32);
        env.worldDatabase.saveTutorials(me.account.id, me.state.data.tutorials);
    }

    /// Marks every tutorial as seen.
    @Handles(Opcode.CMSG_TUTORIAL_CLEAR, WorldState.inWorld)
    void handleTutorialClear()
    {
        me.state.data.tutorials[] = uint.max;
        env.worldDatabase.saveTutorials(me.account.id, me.state.data.tutorials);
    }

    /// Shows every tutorial again.
    @Handles(Opcode.CMSG_TUTORIAL_RESET, WorldState.inWorld)
    void handleTutorialReset()
    {
        me.state.data.tutorials[] = 0;
        env.worldDatabase.saveTutorials(me.account.id, me.state.data.tutorials);
    }
}
