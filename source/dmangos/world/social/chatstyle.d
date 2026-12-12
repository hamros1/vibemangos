/// Color and hyperlink formatting shared by the in-game chat surfaces.
module dmangos.world.social.chatstyle;

import std.format : format;
import dmangos.clientversion : isTbc, isWotlk;

/// The client’s chat color escape sequences.
enum ChatColor : string
{
    plain = "",
    softRed = "|cffff6060",
    sky = "|cff00ccff",
    blue = "|cff0000ff",
    green = "|cff00ff00",
    red = "|cffff0000",
    gold = "|cffffcc00",
    grey = "|cff888888",
    white = "|cffffffff",
    silver = "|cffbbbbbb",
    magenta = "|cffff00ff",
    yellow = "|cffffff00",
    cyan = "|cff00ffff",
    poorItem = "|cff9d9d9d",
    uncommonItem = "|cff1eff00",
    rareItem = "|cff0070dd",
    epicItem = "|cffa335ee",
    legendaryItem = "|cffff8000",
    artifactItem = "|cffe6cc80",
    /// An announcer's name in `.announce` and `.wannounce`: green (40af20; its alpha byte, 1f, the client ignores).
    announcer = "|c1f40af20",
}

private enum reset = "|r";

string colored(ChatColor color, string text) pure @safe
{
    return color == ChatColor.plain ? text : color ~ text ~ reset;
}

/// Fits one system-chat packet while keeping the color reset intact.
string systemChatText(string text, ChatColor color = ChatColor.plain) pure @safe
{
    const limit = color == ChatColor.plain ? 1023 : 1023 - color.length - reset.length;
    return colored(color, text.length > limit ? text[0 .. limit] : text);
}

private string hyperlink(string key, string label)
{
    return "|H" ~ key ~ "|h[" ~ label ~ "]|h";
}

string playerChatLink(string name)
{
    return hyperlink("player:" ~ name, name);
}

/// An item's link: 1.12's `item:id:enchant:suffix:unique`; 2.4.3's with four gems after the enchantment; 3.3.5a's
/// with the linker's level after them (warcraft.wiki.gg "ItemString").
enum string itemLinkZeros = isWotlk ? ":0:0:0:0:0:0:0:0"
    : isTbc ? ":0:0:0:0:0:0:0" : ":0:0:0";

string itemChatLink(uint entry, string name, uint quality)
{
    // Item rarity colors are fixed by the client and are separate from message colors.
    static immutable palette = [ChatColor.poorItem, ChatColor.white, ChatColor.uncommonItem,
        ChatColor.rareItem, ChatColor.epicItem, ChatColor.legendaryItem, ChatColor.artifactItem];
    const color = quality < palette.length ? palette[quality] : ChatColor.white;
    return colored(color, hyperlink(format!"item:%s"(entry) ~ itemLinkZeros, name));
}

unittest
{
    assert(colored(ChatColor.green, "Ready") == "|cff00ff00Ready|r");
    import std.array : replicate;
    const longLine = systemChatText("a".replicate(1100), ChatColor.green);
    assert(longLine.length == 1023 && longLine[$ - 2 .. $] == reset);
    assert(playerChatLink("Jaina") == "|Hplayer:Jaina|h[Jaina]|h");
    assert(itemChatLink(117, "Tough Jerky", 0) == "|cff9d9d9d|Hitem:117" ~ itemLinkZeros ~ "|h[Tough Jerky]|h|r");
    assert(itemChatLink(117, "Tough Jerky", uint.max) == "|cffffffff|Hitem:117" ~ itemLinkZeros ~ "|h[Tough Jerky]|h|r");
    static if (!isTbc)
        assert(itemChatLink(117, "x", 0) == "|cff9d9d9d|Hitem:117:0:0:0|h[x]|h|r");
}

/// A system line in the chat frame's own colour, for a part that delivers it itself (a service's).
auto systemLine(string text)
{
    import dmangos.protocol.chat : chatPacket;
    import dmangos.world.session.opcodes : ChatType, Language;

    return chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, systemChatText(text));
}

/// A light red system line (a refusal), for a part that delivers it itself (`Character.redSystemMessage`'s).
auto redSystemLine(string text)
{
    import dmangos.protocol.chat : chatPacket;
    import dmangos.world.session.opcodes : ChatType, Language;

    return chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, systemChatText(text, ChatColor.softRed));
}
