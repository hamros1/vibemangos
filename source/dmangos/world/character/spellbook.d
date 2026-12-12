/**
 * The player's spellbook: a spell learned or forgotten, the one way trainers, talents, pets' teaching, spell
 * effects, scripts and GM commands all go. Each tells the client, saves the row and keeps the player's record of
 * changed rows; a primary profession's first rank takes or gives back a free profession slot (`Player::learnSpell`,
 * `Player::removeSpell`). A trainer's lesson (`learnInWorld`) also learns what comes with the spell (its skill,
 * the ranks it replaces: `CharacterBuilder.learnInWorld`).
 *
 * It holds no `Character`: the player in its online role (its replies, security and staff access), the player's
 * record, the world's data and database, and what the character binds for it at construction.
 */
module dmangos.world.character.spellbook;

import dmangos.clientversion : isWotlk;
import dmangos.protocol.packet : packet;
import dmangos.world.data.clientdata : maskOf;
import dmangos.world.spells : SpellInfo;

/// See the module documentation.
final class Spellbook
{
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : CreationSettings, isPrimaryProfessionFirstRank;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.online : OnlinePlayer;
    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private OnlinePlayer me;
    private PlayerState delegate() player; // the player's record (while in the world)
    private WorldEnvironment env;
    private IdSource ids;                  // (a lesson's builder can make items)
    private void delegate() flush;         // the player's changed fields sent

    ///
    this(OnlinePlayer me, PlayerState delegate() player, WorldEnvironment env, IdSource ids, void delegate() flush)
    {
        this.me = me;
        this.player = player;
        this.env = env;
        this.ids = ids;
        this.flush = flush;
    }

    // Whether `spell` is a primary profession's first rank (it takes a free profession slot).
    private bool primaryProfession(uint spell)
    {
        return isPrimaryProfessionFirstRank(env.worldData, env.clientData, spell);
    }

    // The world's character creation settings (a lesson's builder reads the profession limit).
    private CreationSettings settings()
    {
        return CreationSettings.of(env.settings);
    }

    import dmangos.world.character.playercreate : NewSkill, NewSpell;
    import dmangos.world.objects.updatefields;

    private void send(T)(auto ref const T message)
    {
        me.deliver(packet(message));
    }

package(dmangos.world):
    /// A spell learned (alone): the spellbook, `SMSG_LEARNED_SPELL`, and `character_spell`; false if it was known
    /// or there is no such spell.
    bool learn(uint spell)
    {
        import dmangos.protocol.spell : ServerLearnedSpell;

        auto p = player();
        if (p.knowsSpell(spell) || env.worldData.spells.spell(spell) is null)
            return false;
        p.spells ~= spell;
        send(ServerLearnedSpell(spell));
        learnProficiency(*env.worldData.spells.spell(spell));
        env.worldDatabase.saveSpell(p.data.guid, spell, active: true, disabled: false);
        p.recordSpellRow(NewSpell(spell, true, false));
        const free = p.values.get!PLAYER_CHARACTER_POINTS2;
        if (free && primaryProfession(spell))
            p.values.set!PLAYER_CHARACTER_POINTS2(free - 1);
        return true;
    }

    /// `spell`'s proficiency (Plate Mail's armor, a weapon's), the client told (`SMSG_SET_PROFICIENCY`) if it is new.
    private void learnProficiency(const ref SpellInfo spell)
    {
        import dmangos.protocol.item : ServerSetProficiency;
        import dmangos.world.core.defines : ItemClass;
        import dmangos.world.spells : SpellEffect;

        const mask = spell.equippedItemSubClassMask;
        const slot = spell.equippedItemClass == ItemClass.weapon ? 0
            : spell.equippedItemClass == ItemClass.armor ? 1 : -1;
        auto p = player();
        if (!spell.hasEffect(SpellEffect.proficiency) || slot < 0 || (p.proficiency[slot] & mask) == mask)
            return;
        p.proficiency[slot] |= mask;
        send(ServerSetProficiency(slot == 0 ? 2 : 4, p.proficiency[slot])); // ITEM_CLASS_WEAPON, ITEM_CLASS_ARMOR
    }

    /// The replacements the spellbook `book`'s spells give (`SpellData.overrides`): replaced -> replacement.
    private uint[uint] replacements(const(uint)[] book)
    {
        uint[uint] swap;
        foreach (giver; book)
            if (const pairs = giver in env.worldData.spells.overrides)
                foreach (pair; *pairs)
                    swap[pair[0]] = pair[1];
        return swap;
    }

    /// After spells are forgotten (a talent reset): each replacement whose giver went is its replaced spell again.
    void restoreReplaced()
    {
        import dmangos.protocol.spell : ServerSupercededSpell;

        auto p = player();
        const swap = replacements(p.spells);
        foreach (ref id; p.spells)
            if (const replaced = id in env.worldData.spells.overridden)
                if (swap.get(*replaced, 0) != id)
                {
                    send(ServerSupercededSpell(cast(ushort) id, cast(ushort) *replaced));
                    id = *replaced;
                }
    }

    /// A spell forgotten; false if it was not known. A spell taught by default comes back at the next login.
    bool unlearn(uint spell)
    {
        import std.algorithm.mutation : remove;
        import dmangos.protocol.spell : ServerRemovedSpell;

        auto p = player();
        if (!p.knowsSpell(spell))
            return false;
        p.spells = p.spells.remove!(id => id == spell);
        send(ServerRemovedSpell(cast(typeof(ServerRemovedSpell.spell)) spell));
        env.worldDatabase.deleteSpell(p.data.guid, spell);
        p.forgetSpellRow(spell);
        // A primary profession forgotten gives its slot back, up to the most.
        if (primaryProfession(spell))
        {
            const s = settings();
            const most = cast(uint) me.security < s.gmIgnoreMaxPrimarySkills ? s.maxPrimaryTradeSkill : 10;
            const free = p.values.get!PLAYER_CHARACTER_POINTS2 + 1;
            if (free <= most)
                p.values.set!PLAYER_CHARACTER_POINTS2(free);
        }
        return true;
    }

    /**
     * 3.4.3's account-wide mounts and companions (`classic_changes.account_mounts`): at login, every mount and
     * companion (the Mounts and Companion Pets skill lines') another of the account's characters on the realm knows,
     * that this one's race and class may have, is learned. (A faction's mounts are shared as they are: 3.3.5a has
     * no other faction's look to give them.)
     */
    void learnAccountCollection()
    {
        static if (isWotlk)
        {
            enum mounts = 777, companions = 778; // (SkillLine.dbc)
            if (!env.settings.classicChanges.accountMounts)
                return;
            auto p = player();
            const race = maskOf(p.data.race), classId = maskOf(p.data.classId);
            foreach (spell; env.worldDatabase.accountSpells(p.data.account))
            {
                // (a class's mount is in its class's line too: the Felsteed, the Deathcharger)
                bool collected, barred;
                foreach (ability; env.clientData.abilitiesForSpell(spell))
                {
                    collected |= ability.skillId == mounts || ability.skillId == companions;
                    barred |= (ability.raceMask && !(ability.raceMask & race))
                        || (ability.classMask && !(ability.classMask & classId));
                }
                if (collected && !barred)
                    learn(spell);
            }
        }
    }

    /**
     * A trainer's lesson: the spell and what comes with it are learned, the client is told, and the spells and
     * skills saved.
     */
    void learnInWorld(uint spell)
    {
        import dmangos.protocol.item : ServerSetProficiency;
        import dmangos.protocol.spell : ServerLearnedSpell, ServerSupercededSpell;
        import dmangos.world.character.playercreate : CharacterBuilder, KnownAbilities, LearnEvent;

        auto p = player();
        NewSkill[] currentSkills;
        foreach (skill; p.skillList)
            currentSkills ~= NewSkill(skill[0], skill[1], skill[2]);
        KnownAbilities loaded;
        auto builder = new CharacterBuilder(env.worldData, env.clientData, settings(), &ids.nextItemGuid);
        if (!builder.loadAbilities(p.data.race, p.data.classId, p.data.level, me.security, currentSkills,
            p.data.spells, loaded))
            return;
        const result = builder.learnInWorld(spell);

        // The client knows a replaced spell by its replacement (`SpellData.overrides`: Vanguard's Charge); one just
        // put in place replaces the spell the client has.
        const swap = replacements(result.abilities.spellbook);
        foreach (event; result.events)
            final switch (event.kind)
            {
            case LearnEvent.Kind.learned:
                send(ServerLearnedSpell(swap.get(event.spell, event.spell)));
                break;
            case LearnEvent.Kind.superseded:
                send(ServerSupercededSpell(cast(ushort) swap.get(event.spell, event.spell),
                    cast(ushort) swap.get(event.newSpell, event.newSpell)));
                break;
            }
        foreach (replaced, replacement; swap)
            if (p.knowsSpell(replaced))
                send(ServerSupercededSpell(cast(ushort) replaced, cast(ushort) replacement));
        const guid = p.data.guid;
        foreach (row; result.savedSpells)
        {
            env.worldDatabase.saveSpell(guid, row.spell, row.active, row.disabled);
            p.recordSpellRow(row);
        }
        foreach (id; result.removedSpells)
        {
            env.worldDatabase.deleteSpell(guid, id);
            p.forgetSpellRow(id);
        }
        foreach (row; result.savedSkills)
        {
            env.worldDatabase.saveSkill(guid, row.skill, row.value, row.max);
            p.recordSkillRow(row);
        }
        if (p.applyAbilities(result.abilities, env.worldData, env.clientData))
        {
            send(ServerSetProficiency(2, p.proficiency[0])); // ITEM_CLASS_WEAPON
            send(ServerSetProficiency(4, p.proficiency[1])); // ITEM_CLASS_ARMOR
        }
        if (me.allowsStaff("staff.support"))
            p.learnGmLanguages();
        flush();
    }
}
