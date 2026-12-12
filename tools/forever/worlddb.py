#!/usr/bin/env python3
"""The Forever realm's spells in its world database: `spell_override` rows from the client patch's Spell.dbc.

The 1.12 server reads its spells from the world database's `spell_override` (`tools/world/schema.py` names each
column's Spell.dbc field), not from the client's files. A Forever realm's world database is a classic one with
the patch's changes. For each spell whose record in the patch's Spell.dbc differs from 1.12's, this writes SQL:
- an UPDATE of the columns whose fields changed; the server-only columns (FacingCasterFlags, MiscValueB,
  AttributesServerside) are left as they are
- an INSERT for a spell 1.12 lacks
The server's rows of the ground area spells Forever moved onto area triggers are 1.12's persistent area auras with
Forever's numbers (`ground_area`), and where Forever has a dummy for 1.12's effect, the server's row has 1.12's
(`kept_effects`).

    tools/forever/worlddb.py ONE_TWELVE_DBC_DIR PATCH_DBC_DIR > forever-spells.sql
"""

import os
import re
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "world"))
import schema  # noqa: E402
import spells as S  # noqa: E402

# Upstream (spell_template) names that are not our field names: 1-based effects, the attribute words, ...
RENAMES = {"Attributes": "Attributes0", "AttributesEx": "Attributes1", "AttributesEx2": "Attributes2",
           "AttributesEx3": "Attributes3", "AttributesEx4": "Attributes4", "ManaCostPerlevel": "ManaCostPerLevel",
           "SpellName": "Name0"}
EFFECT_FIELDS = ("Effect", "EffectDieSides", "EffectBaseDice", "EffectDicePerLevel", "EffectRealPointsPerLevel",
                 "EffectBasePoints", "EffectMechanic", "EffectImplicitTargetA", "EffectImplicitTargetB",
                 "EffectRadiusIndex", "EffectApplyAuraName", "EffectAmplitude", "EffectMultipleValue",
                 "EffectChainTarget", "EffectItemType", "EffectMiscValue", "EffectTriggerSpell",
                 "EffectPointsPerComboPoint", "DmgMultiplier")
SERVER_ONLY = {"FacingCasterFlags", "AttributesServerside"} | {"EffectMiscValueB%d" % i for i in (1, 2, 3)}


def field_of(upstream):
    """Our Spell.dbc field for an upstream column name, or None."""
    if upstream in RENAMES:
        return RENAMES[upstream]
    # An array's upstream names count from 1, ours from 0 (EffectBasePoints1 is our EffectBasePoints0).
    if upstream[-1:].isdigit() and upstream[-1] != "0" and upstream[:-1] + "0" in S.INDEX:
        return upstream[:-1] + str(int(upstream[-1]) - 1)
    return upstream if upstream in S.INDEX else None


def value(record, dbc, column):
    """The SQL value of `column` (a schema column) for `record`."""
    upstream = column["src"][0]
    if upstream == "School":
        return str(1 << record[S.INDEX["School"]])
    if upstream == "SpellFamilyFlags":
        return str(record[S.INDEX["SpellFamilyFlags0"]] | record[S.INDEX["SpellFamilyFlags1"]] << 32)
    field = field_of(upstream)
    word = record[S.INDEX[field]]
    if field.rstrip("0123") in S.STRINGS:
        return "'%s'" % dbc.text(word).replace("\\", "\\\\").replace("'", "''")
    if field in S.FLOATS:
        return repr(round(struct.unpack("<f", struct.pack("<I", word))[0], 6))
    if column["sql"].startswith("int") and "unsigned" not in column["sql"]:
        return str(word - (1 << 32) if word >> 31 else word)
    return str(word)


AREA_TRIGGER, PERSISTENT_AREA_AURA, SCHOOL_DAMAGE, APPLY_AURA, DUMMY = 179, 27, 2, 6, 3
PERIODIC_DAMAGE, PERIODIC_DUMMY, DUMMY_AURA = 3, 226, 4
TICK = re.compile(r"\$(\d{5,7})[ms]1")


def ground_area(record, before, by_id, dbc):
    """The server's record of a ground area spell Forever moved onto an area trigger, or None for any other.

    Forever's Blizzard, Volley, Rain of Fire, Hurricane, Flamestrike and Consecration create an area trigger (179) and
    put a periodic dummy aura (226) on the caster, its period the tick; the tooltip quotes the tick's own spell
    (`$1279976m1`: Blizzard's frost damage a second). 1.12 has the same spells as a persistent area aura of periodic
    damage (27 with aura 3), which the server has: their 1.12 effects, with Forever's tick (the quoted spell's first
    damage, its per-level growth), its period, and Forever's direct damage where 1.12 has some (Flamestrike's).
    One with no tick to take (Flare) keeps 1.12's effects whole."""
    effects = [record[S.INDEX["Effect%d" % n]] for n in range(3)]
    if before is None or AREA_TRIGGER not in effects:
        return None
    area = [n for n in range(3) if before[S.INDEX["Effect%d" % n]] == PERSISTENT_AREA_AURA
            and before[S.INDEX["EffectApplyAuraName%d" % n]] == PERIODIC_DAMAGE]
    period = [record[S.INDEX["EffectAmplitude%d" % n]] for n in range(3)
              if record[S.INDEX["EffectApplyAuraName%d" % n]] == PERIODIC_DUMMY]
    tick = TICK.search(dbc.text(record[S.INDEX["Description0"]]))
    tick = by_id.get(int(tick.group(1))) if tick else None
    damage = [n for n in range(3) if tick and tick[S.INDEX["Effect%d" % n]] == SCHOOL_DAMAGE]
    server = list(record)
    for n in range(3):
        for field in EFFECT_FIELDS:
            server[S.INDEX["%s%d" % (field, n)]] = before[S.INDEX["%s%d" % (field, n)]]
        if before[S.INDEX["Effect%d" % n]] == SCHOOL_DAMAGE and record[S.INDEX["Effect%d" % n]] == SCHOOL_DAMAGE:
            for field in ("EffectBasePoints", "EffectDieSides", "EffectBaseDice", "EffectRealPointsPerLevel"):
                server[S.INDEX["%s%d" % (field, n)]] = record[S.INDEX["%s%d" % (field, n)]]
    if area and period and damage:
        for field in ("EffectBasePoints", "EffectDieSides", "EffectBaseDice", "EffectRealPointsPerLevel"):
            server[S.INDEX["%s%d" % (field, area[0])]] = tick[S.INDEX["%s%d" % (field, damage[0])]]
        server[S.INDEX["EffectAmplitude%d" % area[0]]] = period[0]
    return server


# The spells that keep Forever's dummies, not 1.12's effect in their slots: those a Forever rule reads
# (dmangos.world.spells.foreverrules), Hack and Slash's five ranks on 1.12's Sword Specialization's ids, whose first
# effect is a dagger's crit, not 1.12's extra attack; and Improved Starfire's two, whose own second effect is the stun
# proc 1.12's first was (both kept, Starfire stunned twice); Improved Tactical Mastery's three (its "additional $s1
# Rage", on 1.12's Tactical Mastery's first rank, whose script would keep 1.12's 5 a rank); Fire Power's three ("$s1%
# per your Fire effects on the target", not 1.12's flat percent).
RULE_DUMMIES = frozenset(list(range(13960, 13965)) + [16850, 34605, 12295, 34815, 34816, 11124, 34724, 34725])


def kept_effects(record, before):
    """`record` with 1.12's effect in each slot where Forever has a dummy (effect 3, or aura 4) and 1.12 had something
    else, or None if there is none.

    Blizzard's modern server runs many spells in code: Forever's data has a dummy where 1.12's has a proc (Flurry,
    Enrage, Improved Shadow Bolt, Reckoning), a class script (Improved Tactical Mastery, Nightfall), an energize
    (Relentless Strikes) or a plain aura (Songflower Serenade, the Dire Maul buffs). On our server a dummy does
    nothing, so the slot is 1.12's whole: its numbers too, where Forever's are in Blizzard's code. The rest of the
    record (proc chance and flags, costs, cooldowns) is Forever's. A spell whose dummies a Forever rule reads
    (`RULE_DUMMIES`) keeps them."""
    if before is None or record[0] in RULE_DUMMIES:
        return None
    slots = [n for n in range(3)
             if (record[S.INDEX["Effect%d" % n]] == DUMMY or record[S.INDEX["Effect%d" % n]] == APPLY_AURA
                 and record[S.INDEX["EffectApplyAuraName%d" % n]] == DUMMY_AURA)
             and before[S.INDEX["Effect%d" % n]]
             and before[S.INDEX["Effect%d" % n]] != DUMMY
             and (before[S.INDEX["Effect%d" % n]], before[S.INDEX["EffectApplyAuraName%d" % n]]) != (APPLY_AURA,
                                                                                                   DUMMY_AURA)]
    if not slots:
        return None
    server = list(record)
    for n in slots:
        for field in EFFECT_FIELDS:
            server[S.INDEX["%s%d" % (field, n)]] = before[S.INDEX["%s%d" % (field, n)]]
    return server


# Forever's numbers where its server code has them and 1.12's kept effect has its own (`kept_effects`):
# - Relentless Strikes: its 5 ranks' "$m1% chance per Combo Point" (4% to 20%), 1.12's 20% a point in each
#   (`PER_POINT_FROM_DUMMY`: the talent's first rank, the dummy's effect)
# - A talent whose ranks' kept proc each trigger 1.12's buff of that rank, where Forever has one buff taking the
#   talent's amount (`BUFF_FROM_RANK`: the talent's first rank, its effect, the buff's effect): each buff its rank's
#   "$m1": Remorseless Attacks' "$m1% increased critical strike chance" (20, 40: Forever's 14143 says 40; rank 2's,
#   1.12's 14149, takes 14143's mask: `patch.py`'s `MASK_STAND_INS`), Enrage's "$m1% increased Physical damage"
#   (2% to 10%, 1.12's 5% to 25%), the shaman's Flurry's "$m1%" attack speed (6% to 30%, 1.12's 10% to 30%) and the
#   warrior's (10%, 20%, 30%: its rank stand-ins' buffs already), Inspiration's and Ancestral Healing's "$m1%" armor
#   (8%, 17%, 25%; 1.12's 16% at rank 2).
# - Shatter: 1.12's script per rank (its crit by script number) and Forever's "$m1%" (17, 33, 50) in its amount, which
#   a Forever realm's rule takes (`AMOUNT_FROM_DUMMY`: the talent's first rank, the effect)
# - Improved Blizzard: its ranks' scripts pick 1.12's chills (12484 to 12486); each takes its rank's "lowers the
#   target's movement speed by $m1%" (15, 25, 40; 1.12's 30, 50, 65) (`SCRIPT_BUFFS`: the talent's first rank, its
#   effect, the buffs' effect, the buff of each rank)
# - Improved Counterspell: rank 1's silence is 2 sec (1.12's both 4): its kept proc triggers `patch.py`'s clone
#   (`TRIGGER_CLONES`: the rank, its effect, the clone's source and changed fields); Entrapment's ranks root for
#   "${$m1/1000} sec", 1 to 5 (1.12's all 5: 19185, rank 5's still)
TRIGGER_CLONES = {11255: (0, 18469, {"DurationIndex": 39}), 19184: (0, 19185, {"DurationIndex": 36}),
                  19387: (0, 19185, {"DurationIndex": 39}), 19388: (0, 19185, {"DurationIndex": 27}),
                  19389: (0, 19185, {"DurationIndex": 35})}
PER_POINT_FROM_DUMMY = {14179: 0}
BUFF_FROM_RANK = {14144: (0, 0), 12317: (0, 0), 12319: (0, 0), 16256: (0, 0), 14892: (0, 0), 16176: (0, 0)}
AMOUNT_FROM_DUMMY = {11170: 0}
SCRIPT_BUFFS = {11185: (0, 0, (12484, 12485, 12486))}


def buff_amounts(patched, old, stand_ins, ranks_of):
    """The base points each buff of `BUFF_FROM_RANK` takes, by its id: (effect, raw base points)."""
    by_id = {r[0]: r for r in patched.records}
    amounts = {}
    for first, (n, k) in BUFF_FROM_RANK.items():
        for spell in ranks_of.get(first, ()):
            server = kept_effects(by_id[spell], old.get(spell) or stand_ins.get(spell))
            if server is not None and server[S.INDEX["EffectTriggerSpell%d" % n]]:
                points = by_id[spell][S.INDEX["EffectBasePoints%d" % n]]
                amounts[server[S.INDEX["EffectTriggerSpell%d" % n]]] = (k, points)
    for first, (n, k, buffs) in SCRIPT_BUFFS.items():
        for spell, buff in zip(ranks_of.get(first, ()), buffs):
            amounts[buff] = (k, by_id[spell][S.INDEX["EffectBasePoints%d" % n]])
    return amounts


# The pet auras of Forever's talents (`spell_pet_aura`): a rank's clone of `patch.py` (its source, changed fields),
# which its pet casts while out. Focused Fire's ranks (34080, 34633).
PET_AURAS = {34080: (24529, 0), 34633: (24529, 1)}


def pet_aura_rows(by_id):
    """`PET_AURAS` as `spell_pet_aura` rows."""
    from patch import FOCUSED_FIRE

    return ["REPLACE INTO spell_pet_aura (spell_id, pet_creature_def_id, aura_spell_id) VALUES (%d, 0, %d);"
            % (rank, clone_of(by_id, source, FOCUSED_FIRE[n])) for rank, (source, n) in sorted(PET_AURAS.items())]


# Forever's talents whose dummy grants a buff of the talent's amount (`VALUE_PROCS`: the first rank, its effect, the
# buff): on the server the effect is 2.4.3's proc trigger with value (231, `Procs`: the buff's first effect takes the
# amount). Rapid Killing: a kill (its proc flag, 0x2) gives "Rapid Killing, increasing the damage of your next Shot
# ability ... by $m2%" (33712: 10, 20; its charge spent by the Shot); "non-trivial" as a kill's proc is (one worth
# experience), and "or it dies while afflicted by your Serpent Sting" is the server's (foreverrules
# `rapidKillingFromSting`). Rapid Recuperation: "Afflicting a target with Serpent Sting allows $s1% of your Mana
# Regeneration to continue while casting" (34151: 25, 50; Serpent Sting alone: `PROC_ROWS`); its "increased to $s2%
# when Rapid Killing is consumed" is the server's too (`rapidRecuperationBoosted`).
VALUE_PROCS = {33711: (1, 33712), 34082: (0, 34151)}
PROC_TRIGGER_WITH_VALUE = 231


def value_procs(server, ranks_of):
    """`server` (a server row) with `VALUE_PROCS`' effect a proc trigger with value, if it is a rank of one."""
    for first, (n, buff) in VALUE_PROCS.items():
        if server[0] in ranks_of.get(first, ()):
            server = list(server)
            server[S.INDEX["EffectApplyAuraName%d" % n]] = PROC_TRIGGER_WITH_VALUE
            server[S.INDEX["EffectTriggerSpell%d" % n]] = buff
    return server


# The proc rows (`spell_proc`) of Forever's new talents whose tooltips name the hits they proc on, by first rank:
# (the hit kinds, PROC_EX_*; the family and its mask, each effect's, 0 for any). Resourcefulness (33969: "your melee
# and ranged ability Critical Strikes"): a crit only (PROC_EX_CRITICAL_HIT); Rapid Recuperation (34082): Serpent
# Sting's (0x4000) hit; Lacerating Strikes (34437): Mongoose Bite's (0x2).
PROC_ROWS = {33969: (2, 0, 0), 34082: (0, 9, 0x4000), 34437: (0, 9, 0x2)}


def proc_rows():
    """`PROC_ROWS` as `spell_proc` rows: any school, the proc flags the spell's own."""
    return ["REPLACE INTO spell_proc (spell_id, school_mask, spell_family_name, spell_family_mask_0, "
            "spell_family_mask_1, spell_family_mask_2, proc_flags, proc_ex, ppm_rate, custom_chance, cooldown_ms) "
            "VALUES (%d, 0, %d, %d, %d, %d, 0, %d, 0, 0, 0);" % (spell, family, mask, mask, mask, ex)
            for spell, (ex, family, mask) in sorted(PROC_ROWS.items())]


# Summon Hawk (1293241, the hunter's: "Command a hawk to dive-bomb your targeted enemy, dealing ${$s1+($rap*($s4/100))}
# Physical damage and continuing its assault for $1293248d. Only $s3 hawks can be active at once."). Forever's hawk
# (creature 264850) is a modern creature; ours is `HAWK`, a carrion bird at the summoner's level (`hawk_rows`). The
# dive's missile summons it at the enemy as a guardian (42, which joins its owner's fight; Forever's summon, 28, is
# one that a pet out forbids) for 1293248's 18 s, without the modern dummy (1312639) between. Its $rap share and its
# cap of two are the server's (foreverrules `summonHawkPower`, `hawksKept`; its blows by it, `hawkBlows`).
HAWK_MISSILE, HAWK_SUMMON = 1312639, 1293248
HAWK = 9100001  # our own creatures (Forever's tools'): from 9,100,001, below the game masters' 10,000,000
HAWK_LOOK = 1194  # Mountain Buzzard's row (a carrion bird, display 410), whose fields the hawk takes but its own
SUMMON_GUARDIAN, CASTER_TARGET_POSITION = 42, 53


# Channels whose ticks land around the channel's target (Mind Sear, 413259: "an explosion of shadow magic around the
# enemy target ... every 1 sec ... to all enemies within $a1 yards around the target"; its tick 413260 aims at
# Blizzard's channel target's place, 76, which 1.12 lacks). On the server, as 1.12's Arcane Missiles: the channel's
# aura on its caster (1), whose ticks go at what it channels at (the player's `castAtChannelled`, at its place), the
# tick 1.12's enemies around the destination (16). The client keeps Forever's: it aims the channel at an enemy.
CHANNEL_AROUND_TARGET = {413259: 413260}
CASTER, ENEMIES_AROUND_DEST = 1, 16


def channel_around_target(server, ids):
    """`server` (a server row) as `CHANNEL_AROUND_TARGET` has it, if it is one's channel or tick."""
    for channel, tick in CHANNEL_AROUND_TARGET.items():
        if server[0] == ids.get(channel):
            server = list(server)
            server[S.INDEX["EffectImplicitTargetA0"]] = CASTER
        elif server[0] == ids.get(tick):
            server = list(server)
            server[S.INDEX["EffectImplicitTargetA0"]] = ENEMIES_AROUND_DEST
            server[S.INDEX["EffectImplicitTargetB0"]] = 0
    return server


def hawk(server, ids):
    """`server` (a server row) as Summon Hawk's chain has it (see `HAWK`), if it is one of its spells: a rank's
    missile (whichever effect triggers the modern dummy) triggers the summon instead."""
    summon, missile = ids.get(HAWK_SUMMON), ids.get(HAWK_MISSILE)
    if summon is None or missile is None:
        return server
    for n in range(3):
        if server[S.INDEX["EffectTriggerSpell%d" % n]] == missile:
            server = list(server)
            server[S.INDEX["EffectTriggerSpell%d" % n]] = summon
    if server[0] == summon:
        server = list(server)
        server[S.INDEX["Effect0"]] = SUMMON_GUARDIAN
        server[S.INDEX["EffectMiscValue0"]] = HAWK
        server[S.INDEX["EffectImplicitTargetA0"]] = CASTER_TARGET_POSITION
    return server


# Transmogrification (Blizzard's deep dive recap, news.blizzard.com/en-us/article/24303313: a transmogrifier "in certain
# cities"; dmangos.world.character.transmog). Ours, of our own names: one in Stormwind's bank and one in Orgrimmar's,
# where players' guides put Blizzard's, each a banker's row (Olivia Burnside, Karus) for its looks and faction, six
# yards in front of a banker, facing the counter. Gossip only: the server gives the menu (npchandlers).
TRANSMOGRIFIERS = [(9100002, 2455, "Aldric Vane", 0, -8929.90, 615.70, 99.606, 3.59),
                   (9100003, 3309, "Groma Threadhook", 1, 1621.58, -4377.83, 11.814, 0.30)]


def transmogrifier_rows():
    """Our transmogrifiers' `creature_def` and `creature_spawn` rows (`TRANSMOGRIFIERS`), each spawn the def's id."""
    rows = []
    for entry, look, name, map_id, x, y, z, facing in TRANSMOGRIFIERS:
        rows += ["DROP TEMPORARY TABLE IF EXISTS transmogrifier;",
                 "CREATE TEMPORARY TABLE transmogrifier AS SELECT * FROM creature_def WHERE id = %d;" % look,
                 "UPDATE transmogrifier SET id = %d, name = '%s', subname = 'Transmogrifier', npc_flags = 1, "
                 "gossip_menu_id = 0, script_name = '';" % (entry, name),
                 "DELETE FROM creature_def WHERE id = %d;" % entry,
                 "INSERT INTO creature_def SELECT * FROM transmogrifier;",
                 "DROP TEMPORARY TABLE transmogrifier;",
                 "DELETE FROM creature_spawn WHERE id = %d;" % entry,
                 "INSERT INTO creature_spawn (id, def_id, map, x, y, z, orientation, wander_distance, movement_type) "
                 "VALUES (%d, %d, %d, %.2f, %.2f, %.3f, %.2f, 0, 0);" % (entry, entry, map_id, x, y, z, facing)]
    return rows


def hawk_rows():
    """Our hawk's `creature_def` row: the carrion bird's, named, of every level (a guardian's is its summoner's,
    clamped to these), lighter (half a creature's damage and health of its level: two at once), worth nothing."""
    return ["DROP TEMPORARY TABLE IF EXISTS hawk;",
            "CREATE TEMPORARY TABLE hawk AS SELECT * FROM creature_def WHERE id = %d;" % HAWK_LOOK,
            "UPDATE hawk SET id = %d, name = 'Hawk', subname = '', min_level = 1, max_level = 60, "
            "health_multiplier = 0.5, damage_multiplier = 0.5, experience_multiplier = 0, loot_id = 0, "
            "skinning_loot_id = 0, pickpocket_loot_id = 0, loot_min_copper = 0, loot_max_copper = 0, "
            "gossip_menu_id = 0, spell_list = 0, script_name = '', npc_flags = 0;" % HAWK,
            "DELETE FROM creature_def WHERE id = %d;" % HAWK,
            "INSERT INTO creature_def SELECT * FROM hawk;",
            "DROP TEMPORARY TABLE hawk;"]


def forever_ids(patched_dir):
    """The patch's Forever ids (its forever-ids.csv, beside its patch/DBFilesClient): Forever's -> the client's."""
    ids = {}
    path = os.path.join(patched_dir, "..", "..", "forever-ids.csv")
    if os.path.exists(path):
        for line in open(path):
            fields = line.strip().split(",")
            if len(fields) == 2 and fields[0].isdigit():
                ids[int(fields[0])] = int(fields[1])
    return ids


def clone_of(by_id, source, fields):
    """The id of `patch.py`'s clone of `source` with `fields`."""
    return [i for i, r in sorted(by_id.items()) if i != source and r[S.INDEX["Name0"]] == by_id[source][S.INDEX[
        "Name0"]] and all(r[S.INDEX[f]] == v for f, v in fields.items())][-1]


def forever_numbers(server, record, by_id, ranks_of, buffs):
    """`server` (a server row) with Forever's numbers where 1.12's kept effect has its own (see above)."""
    for first, n in PER_POINT_FROM_DUMMY.items():
        if record[0] in ranks_of.get(first, ()):
            server[S.INDEX["EffectPointsPerComboPoint%d" % n]] = struct.unpack("<I", struct.pack(
                "<f", record[S.INDEX["EffectBasePoints%d" % n]] + 1))[0]
            server[S.INDEX["EffectBasePoints%d" % n]] = 0xFFFFFFFF  # (-1, its one die: 0 before the points)
            server[S.INDEX["EffectDieSides%d" % n]] = 1
    for first, n in AMOUNT_FROM_DUMMY.items():
        if record[0] in ranks_of.get(first, ()):
            server[S.INDEX["EffectBasePoints%d" % n]] = record[S.INDEX["EffectBasePoints%d" % n]]
    if record[0] in TRIGGER_CLONES:
        n, source, fields = TRIGGER_CLONES[record[0]]
        server[S.INDEX["EffectTriggerSpell%d" % n]] = clone_of(by_id, source, fields)
    if record[0] in buffs:
        k, points = buffs[record[0]]
        server[S.INDEX["EffectBasePoints%d" % k]] = points
    return server


def rank_stand_ins(base_dir, patched_dir, old):
    """For each rank spell of a talent 1.12 lacks (a talent whose rank count Forever changed: Flurry's 3 of 1.12's
    5), the 1.12 rank as far along: rank r of n is 1.12's rank round(r * k / n) of k, its last its last."""
    def talents(directory):
        return [[s for s in t[4:13] if s] for t in S.Dbc(os.path.join(directory, "Talent.dbc")).records]
    before = {ranks[0]: ranks for ranks in talents(base_dir) if ranks}
    stand_ins = {}
    for ranks in talents(patched_dir):
        theirs = before.get(ranks[0]) if ranks else None
        for r, spell in enumerate(ranks, 1):
            if theirs and spell not in old:
                stand_ins[spell] = old[theirs[max(1, round(r * len(theirs) / len(ranks))) - 1]]
    return stand_ins


def server_records(base_dir, patched_dir):
    """The server's record of each spell of the patch (`spell_override`'s source): (1.12's record or None, the
    server's), and the counts of ground areas and kept effects."""
    base = S.Dbc(os.path.join(base_dir, "Spell.dbc"))
    patched = S.Dbc(os.path.join(patched_dir, "Spell.dbc"))
    old = {r[0]: r for r in base.records}
    by_id = {r[0]: r for r in patched.records}
    stand_ins = rank_stand_ins(base_dir, patched_dir, old)
    ranks_of = {t[4]: [s for s in t[4:13] if s] for t in S.Dbc(os.path.join(patched_dir, "Talent.dbc")).records}
    buffs = buff_amounts(patched, old, stand_ins, ranks_of)
    numbered = set(buffs) | set(TRIGGER_CLONES) | {s for f in (*PER_POINT_FROM_DUMMY, *AMOUNT_FROM_DUMMY)
                                                   for s in ranks_of.get(f, ())}
    counts = {"areas": 0, "kept": 0}
    ids = forever_ids(patched_dir)
    out = []
    for record in patched.records:
        before = old.get(record[0])
        server = ground_area(record, before, by_id, patched)
        if server is not None:
            record, counts["areas"] = server, counts["areas"] + 1
        server = kept_effects(record, before or stand_ins.get(record[0]))
        if server is not None:
            record, counts["kept"] = server, counts["kept"] + 1
        if record[0] in numbered:
            record = forever_numbers(list(record), by_id[record[0]], by_id, ranks_of, buffs)
        out.append((before, channel_around_target(hawk(value_procs(record, ranks_of), ids), ids)))
    return base, patched, by_id, out, counts


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    base, patched, by_id, records, counts = server_records(sys.argv[1], sys.argv[2])
    table = [t for t in schema.TABLES if t["name"] == "spell_override"][0]
    columns = [c for c in table["columns"] if c.get("src") and c["src"][0] not in SERVER_ONLY
               and (c["src"][0] in ("School", "SpellFamilyFlags") or field_of(c["src"][0]))]
    updates = inserts = 0
    print("-- tools/forever/worlddb.py: the Forever client patch's spells")
    for before, record in records:
        if before is None:
            names = ", ".join("`%s`" % c["name"] for c in columns)
            print("INSERT INTO spell_override (%s) VALUES (%s);" % (names, ", ".join(value(record, patched, c)
                                                                                      for c in columns)))
            inserts += 1
            continue
        changes = [c for c in columns if c["name"] != "id" and value(record, patched, c) != value(before, base, c)]
        if changes:
            print("UPDATE spell_override SET %s WHERE id = %d;" % (", ".join("`%s` = %s" % (c["name"], value(
                record, patched, c)) for c in changes), record[0]))
            updates += 1
    print("\n".join(pet_aura_rows(by_id) + proc_rows() + hawk_rows() + transmogrifier_rows()))
    sys.stderr.write("%d spells changed, %d added; %d ground areas as 1.12's, %d with 1.12's effect for a dummy\n"
                     % (updates, inserts, counts["areas"], counts["kept"]))


if __name__ == "__main__":
    main()
