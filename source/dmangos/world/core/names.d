/**
 * Character name rules: normalizing a name's case, and checking a new
 * character's name for length and the realm's alphabets.
 */
module dmangos.world.core.names;

import std.algorithm.searching : all;
import std.utf : toUTF32, toUTF8, UTFException, validate;

import dmangos.world.data.worlddata : wcharToLower, wcharToUpper;

/// The longest name the client accepts.
enum maxPlayerName = 12;
/// The longest name normalization accepts.
enum maxInternalPlayerName = 15;

/// The character creation response codes for names (2.4.3 renumbered them: CMaNGOS-tbc `ResponseCodes`).
enum CharNameResult : ubyte
{
    CHAR_NAME_SUCCESS = isWotlk ? 0x57 : isTbc ? 0x4A : 0x50,
    CHAR_NAME_FAILURE = isWotlk ? 0x58 : isTbc ? 0x4B : 0x4F,
    CHAR_NAME_NO_NAME = isWotlk ? 0x59 : isTbc ? 0x4C : 0x43,
    CHAR_NAME_TOO_SHORT = isWotlk ? 0x5A : isTbc ? 0x4D : 0x44,
    CHAR_NAME_TOO_LONG = isWotlk ? 0x5B : isTbc ? 0x4E : 0x45,
    CHAR_NAME_INVALID_CHARACTER = isWotlk ? 0x5C : isTbc ? 0x4F : 0x46,
    CHAR_NAME_MIXED_LANGUAGES = isWotlk ? 0x5D : isTbc ? 0x50 : 0x47,
    CHAR_NAME_PROFANE = isWotlk ? 0x5E : isTbc ? 0x51 : 0x48,
    CHAR_NAME_RESERVED = isWotlk ? 0x5F : isTbc ? 0x52 : 0x49,
    CHAR_NAME_THREE_CONSECUTIVE = isWotlk ? 0x62 : isTbc ? 0x55 : 0x4C,
}

private enum isTbc = imported!"dmangos.clientversion".isTbc;
private enum isWotlk = imported!"dmangos.clientversion".isWotlk;

/**
 * `normalizePlayerName`: first letter upper case, the rest lower case.
 * Returns false for an empty, invalid or overlong (> 15 characters) name.
 */
bool normalizePlayerName(ref string name, size_t maxLength = maxInternalPlayerName) @safe
{
    if (name.length == 0)
        return false;
    try
        validate(name);
    catch (UTFException)
        return false;
    auto text = name.toUTF32.dup;
    if (text.length > maxLength)
        return false;
    text[0] = wcharToUpper(text[0]);
    foreach (ref c; text[1 .. $])
        c = wcharToLower(c);
    name = text.toUTF8;
    return true;
}

/// `name` as `normalizePlayerName` makes it, or null if it cannot be a player's name.
string normalizedName(string name) @safe
{
    return normalizePlayerName(name) ? name : null;
}

/// Checks a new character's name: valid UTF-8, its length, and its letters.
CharNameResult checkPlayerName(string name, uint minLength, uint strictMask, uint realmZone) @safe
{
    dstring text;
    try
        text = name.toUTF32;
    catch (UTFException)
        return CharNameResult.CHAR_NAME_INVALID_CHARACTER;
    if (text.length > maxPlayerName)
        return CharNameResult.CHAR_NAME_TOO_LONG;
    if (text.length < minLength)
        return CharNameResult.CHAR_NAME_TOO_SHORT;
    // As the client's `ValidateName` (3.3.5a, baaronz/decomp): a character of no alphabet (a digit, an apostrophe) is
    // invalid; letters of more than one, or of one the realm does not allow, are mixed; and no letter three times.
    if (!all!(c => isExtendedLatin(c) || isCyrillic(c) || isEastAsian(c))(text))
        return CharNameResult.CHAR_NAME_INVALID_CHARACTER;
    if (!isValidName(text, strictMask, realmZone))
        return CharNameResult.CHAR_NAME_MIXED_LANGUAGES;
    if (hasThreeInARow(text))
        return CharNameResult.CHAR_NAME_THREE_CONSECUTIVE;
    return CharNameResult.CHAR_NAME_SUCCESS;
}

/**
 * Whether `name` would do for a guild or an arena team, as the client's `ValidateGuildName` holds it (3.3.5a,
 * baaronz/decomp; the 1.12 and 2.4.3 clients' guild-name rules alike): 2 to 24 characters, the letters of one
 * alphabet and spaces, no space first, last or twice in a row, and no letter three times in a row.
 */
bool isValidGuildName(string name) @safe
{
    import std.algorithm.searching : canFind;

    dstring text;
    try
        text = name.toUTF32;
    catch (UTFException)
        return false;
    if (text.length < 2 || text.length > 24 || text[0] == ' ' || text[$ - 1] == ' ' || text.canFind("  "d))
        return false;
    import std.algorithm.iteration : filter;
    import std.array : array;

    const word = text.filter!(c => c != ' ').array;
    if (!(all!isExtendedLatin(word) || all!isCyrillic(word) || all!isEastAsian(word)))
        return false;
    return !hasThreeInARow(text);
}

@safe unittest
{
    assert(isValidGuildName("Knights of the Ebon Blade"[0 .. 24]));
    assert(isValidGuildName("Ab"));
    assert(!isValidGuildName("A"));
    assert(!isValidGuildName(" Leading"));
    assert(!isValidGuildName("Trailing "));
    assert(!isValidGuildName("Two  Spaces"));
    assert(!isValidGuildName("Guild 42"));
    assert(!isValidGuildName("Guild|cff"));
    assert(!isValidGuildName("Booorn"));
    assert(!isValidGuildName("Thе Latin"), "a Cyrillic 'е' among Latin letters");
    assert(isValidGuildName("Ärger und Öl"));
    assert(!isValidGuildName("Abcdefghijklmnopqrstuvwxy"), "25 characters");
}

/// Whether a letter comes three times in a row, whatever its case ("Aaaron").
bool hasThreeInARow(const(dchar)[] text) @safe
{
    foreach (i; 2 .. text.length)
    {
        const c = wcharToLower(text[i]);
        if (wcharToLower(text[i - 1]) == c && wcharToLower(text[i - 2]) == c)
            return true;
    }
    return false;
}

private enum : uint
{
    ltBasicLatin = 0x00,
    ltExtendedLatin = 0x01,
    ltCyrillic = 0x02,
    ltEastAsia = 0x04,
    ltAny = 0xFFFF,
}

/// The alphabets a new name may use on a realm of `realmZone`.
private uint realmLanguageType(uint realmZone) pure nothrow @nogc @safe
{
    switch (realmZone)
    {
    case 0, 1, 26, 28: // unknown, development, test, QA
        return ltAny;
    case 2, 3, 4, 8, 9, 10, 11: // US, oceanic, Latin America, English, German, French, Spanish
        return ltExtendedLatin;
    case 6, 14, 16: // Korea, Taiwan, China
        return ltEastAsia;
    case 12: // Russian
        return ltCyrillic;
    default:
        return ltBasicLatin;
    }
}

/// `isValidString` without the numeric-or-space allowance (names never allow it).
private bool isValidName(dstring text, uint strictMask, uint realmZone) pure nothrow @nogc @safe
{
    if (strictMask == 0)
        return all!isExtendedLatin(text) || all!isCyrillic(text) || all!isEastAsian(text);
    if (strictMask & 0x2)
    {
        const language = realmLanguageType(realmZone);
        if ((language & ltExtendedLatin) && all!isExtendedLatin(text))
            return true;
        if ((language & ltCyrillic) && all!isCyrillic(text))
            return true;
        if ((language & ltEastAsia) && all!isEastAsian(text))
            return true;
    }
    if (strictMask & 0x1)
        return all!isBasicLatin(text);
    return false;
}

/// `isBasicLatinCharacter`
bool isBasicLatin(dchar c) pure nothrow @nogc @safe
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

/// `isExtendedLatinCharacter`
bool isExtendedLatin(dchar c) pure nothrow @nogc @safe
{
    return isBasicLatin(c) || (c >= 0x00C0 && c <= 0x00D6) || (c >= 0x00D8 && c <= 0x00DF)
        || (c >= 0x00E0 && c <= 0x00F6) || (c >= 0x00F8 && c <= 0x00FE) || (c >= 0x0100 && c <= 0x012F)
        || c == 0x1E9E;
}

/// `isCyrillicCharacter`
bool isCyrillic(dchar c) pure nothrow @nogc @safe
{
    return (c >= 0x0410 && c <= 0x044F) || c == 0x0401 || c == 0x0451;
}

/// `isEastAsianCharacter`
bool isEastAsian(dchar c) pure nothrow @nogc @safe
{
    return (c >= 0x1100 && c <= 0x11F9) || (c >= 0x3041 && c <= 0x30FF) || (c >= 0x3131 && c <= 0x318E)
        || (c >= 0x31F0 && c <= 0x31FF) || (c >= 0x3400 && c <= 0x4DB5) || (c >= 0x4E00 && c <= 0x9FC3)
        || (c >= 0xAC00 && c <= 0xD7A3) || (c >= 0xFF01 && c <= 0xFFEE);
}

@safe unittest
{
    string name = "tHRALL";
    assert(normalizePlayerName(name) && name == "Thrall");
    string german = "äRGER";
    assert(normalizePlayerName(german) && german == "Ärger");
    string empty;
    assert(!normalizePlayerName(empty));
    string overlong = "Abcdefghijklmnop";
    assert(!normalizePlayerName(overlong));

    with (CharNameResult)
    {
        assert(checkPlayerName("Thrall", 2, 0, 1) == CHAR_NAME_SUCCESS);
        assert(checkPlayerName("A", 2, 0, 1) == CHAR_NAME_TOO_SHORT);
        assert(checkPlayerName("Abcdefghijklm", 2, 0, 1) == CHAR_NAME_TOO_LONG);
        assert(checkPlayerName("Thr4ll", 2, 0, 1) == CHAR_NAME_INVALID_CHARACTER);
        assert(checkPlayerName("Aaaron", 2, 0, 1) == CHAR_NAME_THREE_CONSECUTIVE);
        assert(checkPlayerName("Aaron", 2, 0, 1) == CHAR_NAME_SUCCESS);
        assert(checkPlayerName("Thrаll", 2, 0, 1) == CHAR_NAME_MIXED_LANGUAGES, "a Cyrillic 'а' among Latin letters");
        assert(checkPlayerName("Дмитрий", 2, 0, 1) == CHAR_NAME_SUCCESS);
        assert(checkPlayerName("Ärger", 2, 1, 1) == CHAR_NAME_MIXED_LANGUAGES, "strict basic Latin rejects umlauts");
        assert(checkPlayerName("Ärger", 2, 2, 9) == CHAR_NAME_SUCCESS, "a German realm allows extended Latin");
        assert(checkPlayerName("Дмитрий", 2, 2, 9) == CHAR_NAME_MIXED_LANGUAGES);
    }
}
