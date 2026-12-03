"""Generate 3.3.5a's update field rows from the client decompilation's object data layouts (baaronz/decomp).

Offsets come from the decomp's `/* OFFSET */` member comments; a member's size is the gap to the next member (the
last one's from its type). Names follow our 2.4.3 table where 3.3.5a keeps the field; visibility comes from the
2.4.3 row of that name, else from VIS below (TrinityCore 3.3.5's UpdateFieldFlags).
usage: python3 -I genwotlk.py DECOMP_OBJECT_DIR UPDATEFIELDS_D > rows.d
"""
import re, sys

src, ufd = sys.argv[1], sys.argv[2]

def layout(fname, cls):
    text = open(f"{src}/{fname}").read()
    i = re.search(rf"class {cls}\b[^;{{]*\{{", text).start()
    body = text[i:text.index("};", i)]
    rows = []
    for m in re.finditer(r"/\* ([0-9A-F]{4}) \*/ ([A-Za-z_0-9]+)\s+([A-Za-z_0-9]+)\s*(?:\[\s*([A-Za-z_0-9]+)\s*\])?;", body):
        rows.append((int(m.group(1), 16), m.group(2), m.group(3), m.group(4)))
    return rows

SIZES = {"WOWGUID": 8, "uint32_t": 4, "int32_t": 4, "float": 4, "uint64_t": 8, "uint16_t": 2, "int16_t": 2,
         "uint8_t": 1, "int8_t": 1, "OBJECT_TYPE": 4, "PlayerQuestLogEntry": 20, "VisibleItem_C": 8,
         "PlayerSkillInfo": 12, "ItemEnchantment": 12}
COUNTS = {"NUM_VIRTUAL_MONSTER_SLOTS": 3}

def members(fname, cls, base, end_bytes):
    rows = layout(fname, cls)
    out = []
    for k, (off, typ, name, count) in enumerate(rows):
        nxt = rows[k + 1][0] if k + 1 < len(rows) else end_bytes
        out.append((base + off // 4, (nxt - off) // 4, typ, name, count))
    return out

# The 2.4.3 rows: name -> visibility expression.
tbc = {}
tbctype = {}
text = open(ufd).read()
tbc_part = text[text.index("immutable UpdateField[] tbcUpdateFields"):text.index("immutable UpdateField[] classicUpdateFields")]
for m in re.finditer(r'F\(O\.\w+, "([A-Z0-9_]+)", 0x[0-9A-F]+, \d+, T\.(\w+), (V\.[^)]+)\)', tbc_part):
    tbc[m.group(1)] = m.group(3)
    tbctype[m.group(1)] = m.group(2)

VIS = {  # 3.3.5a's own fields (TrinityCore 3.3.5 UpdateFields.cpp)
    "UNIT_FIELD_CRITTER": "V.private_", "UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER": "V.private_ | V.ownerOnly",
    "UNIT_FIELD_POWER_REGEN_INTERRUPTED_FLAT_MODIFIER": "V.private_ | V.ownerOnly",
    "UNIT_VIRTUAL_ITEM_SLOT_ID": "V.public_", "UNIT_FIELD_HOVERHEIGHT": "V.public_",
    "ITEM_FIELD_CREATE_PLAYED_TIME": "V.public_", "ITEM_FIELD_PAD": "V.none",
    "PLAYER_FIELD_CURRENCYTOKEN_SLOT_1": "V.private_", "PLAYER_FIELD_KNOWN_CURRENCIES": "V.private_",
    "PLAYER_FIELD_MOD_HEALING_PCT": "V.private_", "PLAYER_FIELD_MOD_HEALING_DONE_PCT": "V.private_",
    "PLAYER_SHIELD_BLOCK_CRIT_PERCENTAGE": "V.private_", "PLAYER_RUNE_REGEN_1": "V.private_",
    "PLAYER_NO_REAGENT_COST_1": "V.private_", "PLAYER_FIELD_GLYPH_SLOTS_1": "V.private_",
    "PLAYER_FIELD_GLYPHS_1": "V.private_", "PLAYER_GLYPHS_ENABLED": "V.private_", "PLAYER_PET_SPELL_POWER": "V.private_",
    "PLAYER_FAKE_INEBRIATION": "V.public_",
    "UNIT_FIELD_POWER6": "V.public_", "UNIT_FIELD_POWER7": "V.public_",
    "UNIT_FIELD_MAXPOWER6": "V.public_", "UNIT_FIELD_MAXPOWER7": "V.public_", "GAMEOBJECT_PARENTROTATION": "V.public_", "GAMEOBJECT_DYNAMIC": "V.dynamic",
    "GAMEOBJECT_BYTES_1": "V.public_", "DYNAMICOBJECT_CASTTIME": "V.public_",
}

def emit(owner, name, offset, size, ftype):
    vis = tbc.get(name) or VIS.get(name)
    if vis is None:
        raise SystemExit(f"no visibility for {name}")
    print(f'    F(O.{owner}, "{name}", 0x{offset:X}, {size}, T.{ftype}, {vis}),')

def end(owner, name, offset):
    print(f'    F(O.{owner}, "{name}", 0x{offset:X}, 0, T.none, V.none),')

def typ(t):
    return {"WOWGUID": "guid", "float": "float_", "uint8_t": "bytes", "int16_t": "twoShort", "uint16_t": "twoShort",
            "uint64_t": "guid"}.get(t, "int_")

def simple(owner, rows, names, special=lambda *a: False):
    for off, size, t, member, count in rows:
        if special(owner, off, size, t, member):
            continue
        name = names[member]
        if name is None:
            continue
        ft = typ(t)
        if t == "uint8_t" and size == 1:
            ft = "bytes"
        # A plain 32-bit member that 2.4.3 already split (bytes, halves): 2.4.3's finer type.
        if ft == "int_" and tbctype.get(name) in ("bytes", "twoShort"):
            ft = tbctype[name]
        emit(owner, name, off, size, ft)

# object
emit("object", "OBJECT_FIELD_GUID", 0, 2, "guid")
emit("object", "OBJECT_FIELD_TYPE", 2, 1, "int_")
emit("object", "OBJECT_FIELD_ENTRY", 3, 1, "int_")
emit("object", "OBJECT_FIELD_SCALE_X", 4, 1, "float_")
emit("object", "OBJECT_FIELD_PADDING", 5, 1, "int_")
end("object", "OBJECT_END", 6)

# item and container
item = members("Item.h", "CGItemData", 6, 0xE8)
simple("item", item, {
    "m_itemFieldOwner": "ITEM_FIELD_OWNER", "m_itemFieldContained": "ITEM_FIELD_CONTAINED",
    "m_itemFieldCreator": "ITEM_FIELD_CREATOR", "m_itemFieldGiftcreator": "ITEM_FIELD_GIFTCREATOR",
    "m_itemFieldStackCount": "ITEM_FIELD_STACK_COUNT", "m_itemFieldDuration": "ITEM_FIELD_DURATION",
    "m_itemFieldSpellCharges": "ITEM_FIELD_SPELL_CHARGES", "m_itemFieldFlags": "ITEM_FIELD_FLAGS",
    "m_itemFieldEnchantment": "ITEM_FIELD_ENCHANTMENT", "m_itemFieldPropertySeed": "ITEM_FIELD_PROPERTY_SEED",
    "m_itemFieldRandomPropertiesId": "ITEM_FIELD_RANDOM_PROPERTIES_ID", "m_itemFieldDurability": "ITEM_FIELD_DURABILITY",
    "m_itemFieldMaxdurability": "ITEM_FIELD_MAXDURABILITY", "m_itemFieldCreatePlayedTime": "ITEM_FIELD_CREATE_PLAYED_TIME",
    "m_itemFieldPad": "ITEM_FIELD_PAD"})
end("item", "ITEM_END", 6 + 0xE8 // 4)
container = members("Container.h", "CGContainerData", 0x40, 0x128)
simple("container", container, {"m_containerFieldNumSlots": "CONTAINER_FIELD_NUM_SLOTS",
    "m_containerAlignPad": "CONTAINER_ALIGN_PAD", "m_containerFieldSlot1": "CONTAINER_FIELD_SLOT_1"})
end("container", "CONTAINER_END", 0x40 + 0x128 // 4)

# unit: the power arrays as 2.4.3's names, one per slot (the first five, as 2.4.3's; then the two 3.3.5a added)
unit = members("Unit.h", "CGUnitData", 6, 0x238)
unames = {"m_unitFieldCharm": "UNIT_FIELD_CHARM", "m_unitFieldSummon": "UNIT_FIELD_SUMMON",
    "m_unitFieldCritter": "UNIT_FIELD_CRITTER", "m_unitFieldCharmedby": "UNIT_FIELD_CHARMEDBY",
    "m_unitFieldSummonedby": "UNIT_FIELD_SUMMONEDBY", "m_unitFieldCreatedby": "UNIT_FIELD_CREATEDBY",
    "m_unitFieldTarget": "UNIT_FIELD_TARGET", "m_unitFieldChannelObject": "UNIT_FIELD_CHANNEL_OBJECT",
    "m_unitChannelSpell": "UNIT_CHANNEL_SPELL", "m_unitFieldBytes0": "UNIT_FIELD_BYTES_0",
    "m_unitFieldHealth": "UNIT_FIELD_HEALTH", "m_unitFieldMaxhealth": "UNIT_FIELD_MAXHEALTH",
    "m_unitFieldPowerRegenFlatModifier": "UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER",
    "m_unitFieldPowerRegenInterruptedFlatModifier": "UNIT_FIELD_POWER_REGEN_INTERRUPTED_FLAT_MODIFIER",
    "m_unitFieldLevel": "UNIT_FIELD_LEVEL", "m_unitFieldFactiontemplate": "UNIT_FIELD_FACTIONTEMPLATE",
    "m_unitVirtualItemSlotId": "UNIT_VIRTUAL_ITEM_SLOT_ID", "m_unitFieldFlags": "UNIT_FIELD_FLAGS",
    "m_unitFieldFlags2": "UNIT_FIELD_FLAGS_2", "m_unitFieldAurastate": "UNIT_FIELD_AURASTATE",
    "m_unitFieldBaseattacktime": "UNIT_FIELD_BASEATTACKTIME", "m_unitFieldRangedattacktime": "UNIT_FIELD_RANGEDATTACKTIME",
    "m_unitFieldBoundingradius": "UNIT_FIELD_BOUNDINGRADIUS", "m_unitFieldCombatreach": "UNIT_FIELD_COMBATREACH",
    "m_unitFieldDisplayid": "UNIT_FIELD_DISPLAYID", "m_unitFieldNativedisplayid": "UNIT_FIELD_NATIVEDISPLAYID",
    "m_unitFieldMountdisplayid": "UNIT_FIELD_MOUNTDISPLAYID", "m_unitFieldMindamage": "UNIT_FIELD_MINDAMAGE",
    "m_unitFieldMaxdamage": "UNIT_FIELD_MAXDAMAGE", "m_unitFieldMinoffhanddamage": "UNIT_FIELD_MINOFFHANDDAMAGE",
    "m_unitFieldMaxoffhanddamage": "UNIT_FIELD_MAXOFFHANDDAMAGE", "m_unitFieldBytes1": "UNIT_FIELD_BYTES_1",
    "m_unitFieldPetnumber": "UNIT_FIELD_PETNUMBER", "m_unitFieldPetNameTimestamp": "UNIT_FIELD_PET_NAME_TIMESTAMP",
    "m_unitFieldPetexperience": "UNIT_FIELD_PETEXPERIENCE", "m_unitFieldPetnextlevelexp": "UNIT_FIELD_PETNEXTLEVELEXP",
    "m_unitDynamicFlags": "UNIT_DYNAMIC_FLAGS", "m_unitModCastSpeed": "UNIT_MOD_CAST_SPEED",
    "m_unitCreatedBySpell": "UNIT_CREATED_BY_SPELL", "m_unitNpcFlags": "UNIT_NPC_FLAGS",
    "m_unitNpcEmotestate": "UNIT_NPC_EMOTESTATE",
    "m_unitFieldResistances": "UNIT_FIELD_RESISTANCES",
    "m_unitFieldResistancebuffmodspositive": "UNIT_FIELD_RESISTANCEBUFFMODSPOSITIVE",
    "m_unitFieldResistancebuffmodsnegative": "UNIT_FIELD_RESISTANCEBUFFMODSNEGATIVE",
    "m_unitFieldBaseMana": "UNIT_FIELD_BASE_MANA", "m_unitFieldBaseHealth": "UNIT_FIELD_BASE_HEALTH",
    "m_unitFieldBytes2": "UNIT_FIELD_BYTES_2", "m_unitFieldAttackPower": "UNIT_FIELD_ATTACK_POWER",
    "m_unitFieldAttackPowerMods": "UNIT_FIELD_ATTACK_POWER_MODS",
    "m_unitFieldAttackPowerMultiplier": "UNIT_FIELD_ATTACK_POWER_MULTIPLIER",
    "m_unitFieldRangedAttackPower": "UNIT_FIELD_RANGED_ATTACK_POWER",
    "m_unitFieldRangedAttackPowerMods": "UNIT_FIELD_RANGED_ATTACK_POWER_MODS",
    "m_unitFieldRangedAttackPowerMultiplier": "UNIT_FIELD_RANGED_ATTACK_POWER_MULTIPLIER",
    "m_unitFieldMinrangeddamage": "UNIT_FIELD_MINRANGEDDAMAGE", "m_unitFieldMaxrangeddamage": "UNIT_FIELD_MAXRANGEDDAMAGE",
    "m_unitFieldPowerCostModifier": "UNIT_FIELD_POWER_COST_MODIFIER",
    "m_unitFieldPowerCostMultiplier": "UNIT_FIELD_POWER_COST_MULTIPLIER",
    "m_unitFieldMaxhealthmodifier": "UNIT_FIELD_MAXHEALTHMODIFIER", "m_unitFieldHoverheight": "UNIT_FIELD_HOVERHEIGHT",
    "m_unitFieldPadding": "UNIT_FIELD_PADDING"}

def unit_special(owner, off, size, t, member):
    per = {"m_unitFieldPower": "UNIT_FIELD_POWER", "m_unitFieldMaxpower": "UNIT_FIELD_MAXPOWER",
           "m_unitFieldStat": "UNIT_FIELD_STAT", "m_unitFieldPosstat": "UNIT_FIELD_POSSTAT",
           "m_unitFieldNegstat": "UNIT_FIELD_NEGSTAT"}
    if member not in per:
        return False
    first = 1 if member in ("m_unitFieldPower", "m_unitFieldMaxpower") else 0
    for k in range(size):
        emit(owner, f"{per[member]}{k + first}", off + k, 1, "int_")
    return True

simple("unit", unit, unames, unit_special)
end("unit", "UNIT_END", 6 + 0x238 // 4)

# player
P = 6 + 0x238 // 4
player = members("Player.h", "CGPlayerData", P, 0x2C0) + members("Player.h", "CGPlayerLocalData", P, 0x1268)
pnames = {"m_playerDuelArbiter": "PLAYER_DUEL_ARBITER", "m_playerFlags": "PLAYER_FLAGS",
    "m_playerGuildid": "PLAYER_GUILDID", "m_playerGuildrank": "PLAYER_GUILDRANK", "m_playerBytes": "PLAYER_BYTES",
    "m_playerBytes2": "PLAYER_BYTES_2", "m_playerBytes3": "PLAYER_BYTES_3", "m_playerDuelTeam": "PLAYER_DUEL_TEAM",
    "m_playerGuildTimestamp": "PLAYER_GUILD_TIMESTAMP", "m_playerChosenTitle": "PLAYER_CHOSEN_TITLE",
    "m_playerFakeInebriation": "PLAYER_FAKE_INEBRIATION", "m_playerFieldPad0": "PLAYER_FIELD_PAD_0",
    "m_playerFieldInvSlotHead": "PLAYER_FIELD_INV_SLOT_HEAD", "m_playerFieldPackSlot1": "PLAYER_FIELD_PACK_SLOT_1",
    "m_playerFieldBankSlot1": "PLAYER_FIELD_BANK_SLOT_1", "m_playerFieldBankbagSlot1": "PLAYER_FIELD_BANKBAG_SLOT_1",
    "m_playerFieldVendorbuybackSlot1": "PLAYER_FIELD_VENDORBUYBACK_SLOT_1",
    "m_playerFieldKeyringSlot1": "PLAYER_FIELD_KEYRING_SLOT_1",
    "m_playerFieldCurrencytokenSlot1": "PLAYER_FIELD_CURRENCYTOKEN_SLOT_1", "m_playerFarsight": "PLAYER_FARSIGHT",
    "m_playerFieldKnownTitles": "PLAYER__FIELD_KNOWN_TITLES", "m_playerFieldKnownCurrencies": "PLAYER_FIELD_KNOWN_CURRENCIES",
    "m_playerXp": "PLAYER_XP", "m_playerNextLevelXp": "PLAYER_NEXT_LEVEL_XP", "m_playerSkillInfo": "PLAYER_SKILL_INFO_1_1",
    "m_playerTrackCreatures": "PLAYER_TRACK_CREATURES", "m_playerTrackResources": "PLAYER_TRACK_RESOURCES",
    "m_playerBlockPercentage": "PLAYER_BLOCK_PERCENTAGE", "m_playerDodgePercentage": "PLAYER_DODGE_PERCENTAGE",
    "m_playerParryPercentage": "PLAYER_PARRY_PERCENTAGE", "m_playerExpertise": "PLAYER_EXPERTISE",
    "m_playerOffhandExpertise": "PLAYER_OFFHAND_EXPERTISE", "m_playerCritPercentage": "PLAYER_CRIT_PERCENTAGE",
    "m_playerRangedCritPercentage": "PLAYER_RANGED_CRIT_PERCENTAGE",
    "m_playerOffhandCritPercentage": "PLAYER_OFFHAND_CRIT_PERCENTAGE",
    "m_playerSpellCritPercentage1": "PLAYER_SPELL_CRIT_PERCENTAGE1", "m_playerShieldBlock": "PLAYER_SHIELD_BLOCK",
    "m_playerShieldBlockCritPercentage": "PLAYER_SHIELD_BLOCK_CRIT_PERCENTAGE",
    "m_playerExploredZones1": "PLAYER_EXPLORED_ZONES_1", "m_playerRestStateExperience": "PLAYER_REST_STATE_EXPERIENCE",
    "m_playerFieldCoinage": "PLAYER_FIELD_COINAGE", "m_playerFieldModDamageDonePos": "PLAYER_FIELD_MOD_DAMAGE_DONE_POS",
    "m_playerFieldModDamageDoneNeg": "PLAYER_FIELD_MOD_DAMAGE_DONE_NEG",
    "m_playerFieldModDamageDonePct": "PLAYER_FIELD_MOD_DAMAGE_DONE_PCT",
    "m_playerFieldModHealingDonePos": "PLAYER_FIELD_MOD_HEALING_DONE_POS",
    "m_playerFieldModHealingPct": "PLAYER_FIELD_MOD_HEALING_PCT",
    "m_playerFieldModHealingDonePct": "PLAYER_FIELD_MOD_HEALING_DONE_PCT",
    "m_playerFieldModTargetResistance": "PLAYER_FIELD_MOD_TARGET_RESISTANCE",
    "m_playerFieldModTargetPhysicalResistance": "PLAYER_FIELD_MOD_TARGET_PHYSICAL_RESISTANCE",
    "m_playerFieldBytes": "PLAYER_FIELD_BYTES", "m_playerAmmoId": "PLAYER_AMMO_ID",
    "m_playerSelfResSpell": "PLAYER_SELF_RES_SPELL", "m_playerFieldPvpMedals": "PLAYER_FIELD_PVP_MEDALS",
    "m_playerFieldBuybackPrice1": "PLAYER_FIELD_BUYBACK_PRICE_1",
    "m_playerFieldBuybackTimestamp1": "PLAYER_FIELD_BUYBACK_TIMESTAMP_1", "m_playerFieldKills": "PLAYER_FIELD_KILLS",
    "m_playerFieldTodayContribution": "PLAYER_FIELD_TODAY_CONTRIBUTION",
    "m_playerFieldYesterdayContribution": "PLAYER_FIELD_YESTERDAY_CONTRIBUTION",
    "m_playerFieldLifetimeHonorbaleKills": "PLAYER_FIELD_LIFETIME_HONORABLE_KILLS",
    "m_playerFieldBytes2": "PLAYER_FIELD_BYTES2", "m_playerFieldWatchedFactionIndex": "PLAYER_FIELD_WATCHED_FACTION_INDEX",
    "m_playerFieldCombatRating1": "PLAYER_FIELD_COMBAT_RATING_1",
    "m_playerFieldArenaTeamInfo11": "PLAYER_FIELD_ARENA_TEAM_INFO_1_1",
    "m_playerFieldHonorCurrency": "PLAYER_FIELD_HONOR_CURRENCY", "m_playerFieldArenaCurrency": "PLAYER_FIELD_ARENA_CURRENCY",
    "m_playerFieldMaxLevel": "PLAYER_FIELD_MAX_LEVEL", "m_playerFieldDailyQuests1": "PLAYER_FIELD_DAILY_QUESTS_1",
    "m_playerRuneRegen1": "PLAYER_RUNE_REGEN_1", "m_playerNoReagentCost1": "PLAYER_NO_REAGENT_COST_1",
    "m_playerFieldGlyphSlots1": "PLAYER_FIELD_GLYPH_SLOTS_1", "m_playerFieldGlyphs1": "PLAYER_FIELD_GLYPHS_1",
    "m_playerGlyphsEnabled": "PLAYER_GLYPHS_ENABLED", "m_playerPetSpellPower": "PLAYER_PET_SPELL_POWER"}
VIS.update({f"PLAYER_QUEST_LOG_{i}_{j}": v for i in range(1, 26)
            for j, v in ((1, "V.groupOnly"), (2, "V.private_"), (3, "V.private_"), (4, "V.private_"))})
VIS.update({f"PLAYER_VISIBLE_ITEM_{i}_{s}": "V.public_" for i in range(1, 20) for s in ("ENTRYID", "ENCHANTMENT")})

def player_special(owner, off, size, t, member):
    if member == "m_playerQuestLog":
        for i in range(25):
            b = off + i * 5
            emit(owner, f"PLAYER_QUEST_LOG_{i + 1}_1", b, 1, "int_")
            emit(owner, f"PLAYER_QUEST_LOG_{i + 1}_2", b + 1, 1, "int_")
            emit(owner, f"PLAYER_QUEST_LOG_{i + 1}_3", b + 2, 2, "twoShort")
            emit(owner, f"PLAYER_QUEST_LOG_{i + 1}_4", b + 4, 1, "int_")
        return True
    if member == "m_playerVisibleItems":
        for i in range(19):
            emit(owner, f"PLAYER_VISIBLE_ITEM_{i + 1}_ENTRYID", off + i * 2, 1, "int_")
            emit(owner, f"PLAYER_VISIBLE_ITEM_{i + 1}_ENCHANTMENT", off + i * 2 + 1, 1, "twoShort")
        return True
    if member == "m_playerCharacterPoints":
        emit(owner, "PLAYER_CHARACTER_POINTS1", off, 1, "int_")
        emit(owner, "PLAYER_CHARACTER_POINTS2", off + 1, 1, "int_")
        return True
    if member == "m_playerSkillInfo":
        emit(owner, "PLAYER_SKILL_INFO_1_1", off, size, "twoShort")
        return True
    if member == "m_playerFieldModDamageDonePct":
        emit(owner, "PLAYER_FIELD_MOD_DAMAGE_DONE_PCT", off, size, "float_")  # a float, as 2.4.3's
        return True
    if member == "m_playerExploredZones1":
        emit(owner, "PLAYER_EXPLORED_ZONES_1", off, size, "bytes")
        return True
    return False

simple("player", player, pnames, player_special)
end("player", "PLAYER_END", P + 0x1268 // 4)

# game object, dynamic object, corpse
go = members("GameObject.h", "CGGameObjectData", 6, 0x30)
gonames = {"m_createdBy": "OBJECT_FIELD_CREATED_BY", "m_displayID": "GAMEOBJECT_DISPLAYID", "m_flags": "GAMEOBJECT_FLAGS",
           "m_parentRotation": "GAMEOBJECT_PARENTROTATION", "m_faction": "GAMEOBJECT_FACTION", "m_level": "GAMEOBJECT_LEVEL"}

def go_special(owner, off, size, t, member):
    if member == "m_dynamicFlags":
        emit(owner, "GAMEOBJECT_DYNAMIC", off, 1, "twoShort")  # dynamic flags and path progress
        return True
    if member == "m_pathProgress":
        return True
    if member == "m_state":
        emit(owner, "GAMEOBJECT_BYTES_1", off, 1, "bytes")  # state, type, art kit, anim progress
        return True
    return member in ("m_typeID", "m_artKit", "m_animProgress")

simple("gameObject", go, gonames, go_special)
end("gameObject", "GAMEOBJECT_END", 6 + 0x30 // 4)
# 2.4.3's fields 3.3.5a packs into one slot: views (`UpdateField.part`: 1-4 a byte, 5-6 a half) under 2.4.3's names
BYTES1 = 6 + 0x2C // 4
for k, name in enumerate(("GAMEOBJECT_STATE", "GAMEOBJECT_TYPE_ID", "GAMEOBJECT_ARTKIT", "GAMEOBJECT_ANIMPROGRESS")):
    print(f'    F(O.gameObject, "{name}", 0x{BYTES1:X}, 0, T.int_, V.public_, {k + 1}),')
print(f'    F(O.gameObject, "GAMEOBJECT_DYN_FLAGS", 0x{6 + 0x20 // 4:X}, 0, T.int_, V.dynamic, 5),')
# What 3.3.5a's client is told another way (the create block), the server keeps past the client's fields
GOEND = 6 + 0x30 // 4
for k, name in enumerate(("GAMEOBJECT_POS_X", "GAMEOBJECT_POS_Y", "GAMEOBJECT_POS_Z", "GAMEOBJECT_FACING")):
    print(f'    F(O.gameObject, "{name}", 0x{GOEND + k:X}, 1, T.float_, V.serverOnly),')
print(f'    F(O.gameObject, "GAMEOBJECT_ROTATION", 0x{GOEND + 4:X}, 4, T.float_, V.serverOnly),')
dyn = members("DynamicObject.h", "CGDynamicObjectData", 6, 0x18)
simple("dynamicObject", dyn, {"m_caster": "DYNAMICOBJECT_CASTER", "m_bytes": "DYNAMICOBJECT_BYTES",
    "m_spellID": "DYNAMICOBJECT_SPELLID", "m_radius": "DYNAMICOBJECT_RADIUS", "m_castTime": "DYNAMICOBJECT_CASTTIME"})
end("dynamicObject", "DYNAMICOBJECT_END", 6 + 0x18 // 4)
for k, name in enumerate(("DYNAMICOBJECT_POS_X", "DYNAMICOBJECT_POS_Y", "DYNAMICOBJECT_POS_Z", "DYNAMICOBJECT_FACING")):
    print(f'    F(O.dynamicObject, "{name}", 0x{6 + 0x18 // 4 + k:X}, 1, T.float_, V.serverOnly),')
corpse = members("Corpse.h", "CGCorpseData", 6, 0x78)
simple("corpse", corpse, {"m_corpseFieldOwner": "CORPSE_FIELD_OWNER", "m_corpseFieldParty": "CORPSE_FIELD_PARTY",
    "m_corpseFieldDisplayId": "CORPSE_FIELD_DISPLAY_ID", "m_corpseFieldItem": "CORPSE_FIELD_ITEM",
    "m_corpseFieldBytes1": "CORPSE_FIELD_BYTES_1", "m_corpseFieldBytes2": "CORPSE_FIELD_BYTES_2",
    "m_corpseFieldGuild": "CORPSE_FIELD_GUILD", "m_corpseFieldFlags": "CORPSE_FIELD_FLAGS",
    "m_corpseFieldDynamicFlags": "CORPSE_FIELD_DYNAMIC_FLAGS", "m_corpseFieldPad": "CORPSE_FIELD_PAD"})
end("corpse", "CORPSE_END", 6 + 0x78 // 4)
for k, name in enumerate(("CORPSE_FIELD_FACING", "CORPSE_FIELD_POS_X", "CORPSE_FIELD_POS_Y", "CORPSE_FIELD_POS_Z")):
    print(f'    F(O.corpse, "{name}", 0x{6 + 0x78 // 4 + k:X}, 1, T.float_, V.serverOnly),')
