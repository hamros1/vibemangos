/**
 * What a script has its creature, or another here, say, emote and play (`CreatureSpeechHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.speech;

/// See the module documentation.
mixin template ScriptSpeech()
{
    import dmangos.scripting.api;

    ActionResult hostSay(int entry, EntityRef target)
    {
        if (lore is null || world_ is null)
            return ActionResult.notHere;
        const text = lore.scriptText(entry);
        if (text is null)
            return ActionResult.failed;
        speak(text, target.guid);
        if (const sound = lore.scriptTextSound(entry))
            scriptSound(sound);
        return ActionResult.ok;
    }

    ActionResult hostSayBroadcast(EntityRef speaker, uint text, EntityRef target)
    {
        if (lore is null || world_ is null || lore.broadcastText(text) is null)
            return ActionResult.failed;
        if (speaker.guid == me.guid)
        {
            scriptText(text, target.guid);
            return ActionResult.ok;
        }
        auto other = world_.creatureAt(speaker.guid);
        if (other is null)
            return ActionResult.notHere;
        other.ai.sayFor(text, target.guid);
        return ActionResult.ok;
    }

    /// Another creature's script has it say `broadcast_text` `text`.
    void sayFor(uint text, ulong target)
    {
        scriptText(text, target);
    }

    void hostEmote(uint emote)
    {
        if (world_ !is null)
            scriptEmote(emote);
    }

    ActionResult hostSayOther(EntityRef speaker, int entry, EntityRef target)
    {
        if (speaker.guid == me.guid)
            return hostSay(entry, target);
        auto other = world_ is null ? null : world_.creatureAt(speaker.guid);
        if (other is null || other.ai is null)
            return ActionResult.notHere;
        return other.ai.hostSay(entry, target);
    }

    /// Something else's script (an area trigger's) has it say `script_texts` row `entry`.
    ActionResult sayScriptFor(int entry, EntityRef target)
    {
        return hostSay(entry, target);
    }

    ActionResult hostEmoteOf(EntityRef creature, uint emote)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive || who.ai is null)
            return ActionResult.notHere;
        who.ai.scriptEmote(emote);
        return ActionResult.ok;
    }

    void hostPlaySound(uint sound, bool music)
    {
        import dmangos.protocol.worldstate : playMusic, playSound;

        if (world_ !is null)
            world_.sendToObservers(me.guid, music ? playMusic(sound) : playSound(sound));
    }

    void hostEmoteState(uint emote)
    {
        import dmangos.protocol.updatefields : UNIT_NPC_EMOTESTATE;

        me.values.set!UNIT_NPC_EMOTESTATE(emote);
        if (world_ !is null)
            world_.flushCreature(me);
    }

    ActionResult hostYellToZone(EntityRef speaker, uint text)
    {
        import dmangos.protocol.chat : monsterChatPacket;
        import dmangos.protocol.worldstate : playSound;
        import dmangos.protocol.opcodes : ChatType;

        const said = lore is null || world_ is null ? null : lore.broadcastText(text);
        auto who = speaker.guid == me.guid ? me : said is null ? null : world_.creatureAt(speaker.guid);
        if (said is null || who is null)
            return ActionResult.notHere;
        const zone = lore.zoneAndAreaAt(who.spawn.map, who.position)[0];
        const packet = monsterChatPacket(ChatType.CHAT_MSG_MONSTER_YELL, who.guid, who.template_.name,
            said.text(female: false));
        foreach (player; world_.playersNow()) // the copy, or on a continent the players in its zone
            if (me.instanceId || (player.state !is null && player.state.zone == zone))
            {
                player.deliver(packet);
                if (said.sound)
                    player.deliver(playSound(said.sound));
            }
        return ActionResult.ok;
    }

    ActionResult hostWhisper(uint text, EntityRef player)
    {
        import dmangos.protocol.chat : monsterChatPacket;
        import dmangos.protocol.opcodes : ChatType, Language;

        const row = lore is null || world_ is null ? null : lore.broadcastText(text);
        if (row is null)
            return ActionResult.failed;
        auto other = world_.unit(player.guid);
        if (!other)
            return ActionResult.notHere;
        other.tell(monsterChatPacket(ChatType.CHAT_MSG_MONSTER_WHISPER, me.guid, me.template_.name, row.text(female: false),
            Language.LANG_UNIVERSAL, player.guid));
        return ActionResult.ok;
    }
}
