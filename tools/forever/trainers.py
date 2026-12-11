#!/usr/bin/env python3
"""The Forever ruleset's class trainers: the abilities WoW Forever teaches that 1.12's trainers do not.

Forever's client data says which spells are a class's (SkillLineAbility, learned at a trainer: `AcquireMethod` 0), at
what level (SpellLevels) and, for some, which rank each replaces (`SupercedesSpell`). It does not say which of them
the game teaches: the client shares its data with another season's, whose rune spells are in the same tables. The
trainer-taught ones are those warcraft.wiki.gg's "<Class> abilities (Forever)" pages give as "Trainer"
(`TRAINER_ABILITIES`, fetched 2026-12-11), and the later ranks of Forever's talents, as 1.12 teaches Mortal Strike's.

For each such ability (same name, same skill line), its ranks, Forever's and 1.12's together, are ordered by
`SupercedesSpell`, else by level:
- a talent's own spell (Talent.dbc) heads its chain and is not taught; a talent alone teaches nothing;
- a 1.12 rank at the level of a Forever one gives way, and any at the level of the talent's own spell
  (Counterattack's other spell at 30, beside the talent's: 1.12's, which Forever's tree keeps);
- a 1.12 rank Forever gives no level gives way (Curse of the Elements' 32, 46, 60, under Forever's 20 to 50), and
  1.12's trainers stop teaching it.

The patch (`add`, from patch.py) gives 1.12's client and server what they read: each new rank's SkillLineAbility
row in its class's skill line (its race mask: a priest's racial spell to its race alone), the forward links of each
chain, and a teaching spell (1.12's trainers list a spell whose effect learns the ability: `SPELL_EFFECT_LEARN_SPELL`,
36) for each taught rank without one. OUT_DIR/trainers.csv lists them, for the world database's rows (`main`): each
class trainer teaches each at Forever's level, for 1.12's price for that class at that level (a talent's rank a share
of it: `TALENT_RANK_PRICE`). Every other class ability's trainer level becomes Forever's where Forever moved it
(10: Righteous Fury at 10, Shred at 20, Berserker Rage at 30; the shaman's Cure Disease at 22, where the world
database had 14).

    tools/forever/trainers.py OUT_DIR > forever-trainers.sql
"""
import collections
import csv
import os
import sys

import spells as S
import talents as T

# warcraft.wiki.gg, "<Class> abilities (Forever)": the abilities taught by a trainer that are new to 1.12, by class.
# (Not taught: Teleport: Dalaran, "???"; the racial priest spells' first ranks, a quest's: their later ranks are.)
TRAINER_ABILITIES = {
    1: {"Tactical Mastery", "Victory Rush", "Slam"},
    2: {"Seal of Fury"},
    3: {"Aspect of the Beast"},
    4: {"Shank", "Poised"},
    5: {"Shadow Word: Death", "Contingency Plan", "Divine Grace", "Chastise", "Dark Sacrifice"},
    7: {"Fire Nova", "Call of the Elements", "Call of the Ancestors", "Call of the Spirits", "Totemic Call"},
    8: {"Frostfire Bolt"},
    9: {"Curse of the Elements"},
    11: {"Revive", "Ferocious Bite", "Poised"},
}
# A talent's later rank's price, of the level's (1.12's trainers: Hemorrhage's a quarter, Mana Tide Totem's whole,
# the others' a twentieth: Mortal Strike's, Pyroblast's, Mind Flay's, Insect Swarm's, Conflagrate's).
TALENT_RANK_PRICE = {4: 0.25, 7: 1.0}
TALENT_RANK_PRICE_ELSE = 0.05
# The class's trainer template in 1.12's world database (its class trainers without one have their own lists).
TEMPLATES = {1: 11, 2: 21, 3: 31, 4: 41, 5: 51, 7: 61, 8: 71, 9: 81, 11: 91}
TEACHING_MODEL = 1762  # 1.12's Sinister Strike Rank 2 teaching spell, the record a new one copies
LEARN_SPELL = 36
CLASS_SKILL = "7"  # SkillLine's category of class skill lines
FIELDS = 15  # 1.12's SkillLineAbility.dbc record


def forever_abilities(forever_dir):
    """Forever's class abilities a trainer teaches (`AcquireMethod` 0) by Forever's id: (skill line, class mask,
    race mask, the spell it supersedes), and every spell's level."""
    lines = {row["ID"] for row in T.rows(forever_dir, "SkillLine") if row["CategoryID"] == CLASS_SKILL}
    abilities = {}
    for row in T.rows(forever_dir, "SkillLineAbility"):
        if row["SkillLine"] in lines and row["AcquireMethod"] == "0":
            abilities[int(row["Spell"])] = (int(row["SkillLine"]), int(row["ClassMask"]), int(row["RaceMasks_0"]),
                                            int(row["SupercedesSpell"]))
    levels = {int(row["SpellID"]): int(row["SpellLevel"]) for row in T.rows(forever_dir, "SpellLevels")
              if row["DifficultyID"] == "0"}
    return abilities, levels


def order(members, supersedes):
    """`members` (level, spell) as a chain: by level, a spell that names the one it supersedes after it."""
    chain = [spell for _, spell in sorted(members)]
    for spell, before in supersedes.items():
        if spell in chain and before in chain and chain.index(before) > chain.index(spell):
            chain.remove(before)
            chain.insert(chain.index(spell), before)
    return chain


def add(spell_dbc, talent_records, remap, forever_dir, dbc_dir, out):
    """Adds the teaching spells to `spell_dbc` (its ids the client's, after `patch.renumber`); writes OUT_DIR's
    trainers.csv; returns 1.12's SkillLineAbility.dbc with the new rows and links, and the problems."""
    abilities, levels = forever_abilities(forever_dir)
    back = {client: forever for forever, client in remap.items()}
    by_id = {r[0]: r for r in spell_dbc.records}
    original = {r[0] for r in S.Dbc(os.path.join(dbc_dir, "Spell.dbc")).records}

    def name(spell):
        return spell_dbc.text(by_id[spell][S.INDEX["Name0"]]) if spell in by_id else ""

    def level(spell):
        return levels.get(back.get(spell, spell), 0)

    talent_spells = {s for r in talent_records for s in r[4:13] if s}
    class_of_tab = {r[0]: r[12] for r in S.Dbc(os.path.join(dbc_dir, "TalentTab.dbc")).records}
    teaching = {}
    for record in spell_dbc.records:
        if record[S.INDEX["Effect0"]] == LEARN_SPELL and record[0] in original:
            teaching.setdefault(record[S.INDEX["EffectTriggerSpell0"]], record[0])
    groups = collections.defaultdict(list)
    for forever, (line, class_mask, race_mask, supersedes) in abilities.items():
        spell = remap.get(forever, forever)
        if spell in by_id:
            groups[(line, name(spell))].append((spell, class_mask, race_mask, remap.get(supersedes, supersedes)))

    sla = S.Dbc(os.path.join(dbc_dir, "SkillLineAbility.dbc"))
    rows = {(r[1], r[2]): r for r in sla.records}
    next_row = max(r[0] for r in sla.records) + 1
    free_ids = (i for i in range(max(remap.values()) + 1, 0x10000) if i not in by_id)  # past the renumbered ones
    plan, dropped, problems = [], [], []
    for (line, ability), members in sorted(groups.items()):
        if all(m[0] in original for m in members):
            continue
        talent = [m[0] for m in members if m[0] in talent_spells]
        classes = [c for c in TRAINER_ABILITIES if any(m[1] & (1 << (c - 1)) for m in members)]
        taught = [c for c in classes if ability in TRAINER_ABILITIES[c]]
        if talent:
            tab = [r[1] for r in talent_records if talent[0] in r[4:13]][0]
            classes = [c for c in TRAINER_ABILITIES if class_of_tab.get(tab, 0) & (1 << (c - 1))]
        elif not taught:
            continue
        ranked = {}
        for spell, *_ in members:
            if spell in talent or level(spell) > 0:
                ranked[spell] = level(spell)
            elif spell in original:
                dropped.append(spell)
        for spell in [s for s in ranked if s in original and s not in talent]:
            if any(other != spell and other not in original and ranked[other] == ranked[spell] for other in ranked):
                del ranked[spell]
                dropped.append(spell)
        for spell in [s for s in ranked if talent and s not in talent and ranked[s] == ranked[talent[0]]]:
            del ranked[spell]
        chain = order([(lv, s) for s, lv in ranked.items()], {m[0]: m[3] for m in members if m[3]})
        if talent and chain[0] != talent[0]:
            problems.append("%s: its talent's spell %d is not its first rank" % (ability, talent[0]))
            continue
        if len(chain) == len(talent):
            continue
        masks = {m[0]: (m[1], m[2]) for m in members}
        for index, spell in enumerate(chain):
            row = rows.get((line, spell))
            if row is None:
                row = [next_row, line, spell, masks[spell][1], masks[spell][0]] + [0] * (FIELDS - 5)
                row[7] = 1  # its skill's least value, as 1.12's class abilities have
                next_row += 1
                sla.records.append(row)
                rows[(line, spell)] = row
            row[8] = chain[index + 1] if index + 1 < len(chain) else 0
            if spell in talent:
                continue
            teach = teaching.get(spell)
            if teach is None:
                teach = next(free_ids, None)
                if teach is None:
                    raise SystemExit("more spells than 16-bit ids")
                record = list(by_id[TEACHING_MODEL])
                record[0] = teach
                record[S.INDEX["EffectTriggerSpell0"]] = spell
                for field in ("Name", "Rank"):
                    for n in range(9):
                        record[S.INDEX["%s%d" % (field, n)]] = by_id[spell][S.INDEX["%s%d" % (field, n)]]
                record[S.INDEX["SpellIconID"]] = by_id[spell][S.INDEX["SpellIconID"]]
                spell_dbc.records.append(record)
                by_id[teach] = record
                teaching[spell] = teach
            for c in classes:
                plan.append((c, teach, spell, ranked[spell], int(bool(talent)), masks[spell][1]))
        for spell in dropped:
            if (line, spell) in rows:
                rows[(line, spell)][8] = 0

    # Every other class ability's level, Forever's where it has one.
    retimed = []
    planned = {p[1] for p in plan}
    class_spells = {remap.get(f, f) for f in abilities}
    for spell, teach in sorted(teaching.items()):
        if teach not in planned and spell in class_spells and level(spell) > 0:
            retimed.append((teach, level(spell)))
    with open(os.path.join(out, "trainers.csv"), "w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["kind", "class", "teaching", "spell", "level", "talent_rank", "race_mask"])
        writer.writerows(("teach",) + p for p in plan)
        writer.writerows(("level", 0, teach, 0, lv, 0, 0) for teach, lv in retimed)
        writer.writerows(("drop", 0, teaching[s], s, 0, 0, 0) for s in sorted(set(dropped)) if s in teaching)
    sla.records.sort(key=lambda r: r[0])
    return sla, problems


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    with open(os.path.join(sys.argv[1], "trainers.csv"), newline="") as f:
        rows = list(csv.DictReader(f))
    print("-- tools/forever/trainers.py: WoW Forever's class trainers")
    # 1.12's price for each class at each level: its trainer template's dearest spell there.
    print("DROP TEMPORARY TABLE IF EXISTS forever_price;")
    print("CREATE TEMPORARY TABLE forever_price AS SELECT trainer_template_id AS template, required_level AS level, "
          "MAX(cost_copper) AS cost FROM trainer_template_spell WHERE trainer_template_id % 10 = 1 "
          "AND trainer_template_id <= 91 GROUP BY 1, 2;")
    for row in rows:
        kind, teach, level = row["kind"], int(row["teaching"]), int(row["level"])
        if kind == "level":  # (a class trainer's: a pet trainer's Growl is the pet's)
            print("UPDATE trainer_spell t JOIN creature_def c ON c.id = t.creature_def_id SET t.required_level = %d "
                  "WHERE t.spell_id = %d AND c.trainer_class > 0 AND c.trainer_type = 0;" % (level, teach))
            print("UPDATE trainer_template_spell SET required_level = %d WHERE spell_id = %d AND trainer_template_id "
                  "%% 10 = 1 AND trainer_template_id <= 91;" % (level, teach))
        elif kind == "drop":
            for table in ("trainer_spell", "trainer_template_spell"):
                print("DELETE FROM %s WHERE spell_id = %d;" % (table, teach))
        else:
            c = int(row["class"])
            template = TEMPLATES[c]
            share = TALENT_RANK_PRICE.get(c, TALENT_RANK_PRICE_ELSE) if row["talent_rank"] == "1" else 1.0
            price = ("(SELECT ROUND(cost * %g) FROM forever_price WHERE template = %d AND level <= %d "
                     "ORDER BY level DESC LIMIT 1)" % (share, template, level))
            print("REPLACE INTO trainer_template_spell (trainer_template_id, spell_id, cost_copper, required_level) "
                  "SELECT %d, %d, %s, %d;" % (template, teach, price, level))
            print("REPLACE INTO trainer_spell (creature_def_id, spell_id, cost_copper, required_level) SELECT id, %d, "
                  "%s, %d FROM creature_def WHERE trainer_class = %d AND trainer_type = 0 AND trainer_template_id = 0;"
                  % (teach, price, level, c))
    print("DROP TEMPORARY TABLE forever_price;")


if __name__ == "__main__":
    main()
