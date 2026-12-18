/**
 * What a pet has of its own and of its owner, mixed into `dmangos.world.character.Character` (the owner):
 * $(UL
 * $(LI Its passive auras: those of its family's skill lines (`CreatureFamily.dbc`; the "learned on getting the skill"
 *   spells of `SkillLineAbility.dbc`: a hunter pet's "Tamed Pet Passive" 8875, 19580 .. 19591, 20784; a demon's 18727
 *   .. 18742), the passive spells it knows (Great Stamina), and those its owner's spells give it (`spell_pet_auras`:
 *   Master Demonologist, Spirit Bond). Cast by the pet on itself (`refreshPassives`), at its level.)
 * $(LI Its owner's spell modifiers (talents) on its spells and auras (`spellMod`, `effectMod`; CMaNGOS's
 *   `GetSpellModOwner`): most pet talents are modifiers of all the effects of those passives (Endurance Training
 *   adds 15 to "Max Health increased by 0%", Unleashed Fury 20 to "Damage increased by 0%", Fel Stamina, Fel Intellect,
 *   Unholy Power, Thick Hide, Ferocity, Bestial Swiftness, Bestial Discipline; Frenzy to its proc's chance), so the
 *   passives are cast again as the owner's modifiers change. A modifier of a spell only for outdoors (Bestial
 *   Swiftness, `SPELL_ATTR_OUTDOORS_ONLY`) counts while the pet is outdoors.)
 * $(LI `SPELL_EFFECT_APPLY_AREA_AURA_PET`: an aura of the pet's own with it is given to its owner too, as the pet's
 *   (Master Demonologist: "both the Warlock and the summoned demon"; Spirit Bond: "you and your pet"; Soul Link); one
 *   of the owner's own to its pet (`updatePetAreaAuras`, each second, and as the pet comes or goes).)
 * $(LI `SPELL_AURA_SPLIT_DAMAGE_PCT`: of the damage about to hit its bearer, the aura's share goes to the aura's caster
 *   instead (`splitDamagePct`): Soul Link's copy on the warlock, cast by the demon ("30% of all damage taken by the
 *   caster is taken by your ... demon instead"); the demon's own (its caster itself) splits nothing.)
 * $(LI Soul Link's spell (a dummy at the pet: `petAuraDummy`) has the pet cast the aura `spell_pet_auras` names; Demonic
 *   Sacrifice's kill of the pet gives the warlock what its tooltip names for the demon (`petSacrificed`), which a demon
 *   summoned cancels.)
 * )
 */
module dmangos.world.creatures.petauras;

import std.typecons : Flag, No, Yes;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells.wotlkclassrules : talentPetAuras;
import dmangos.world.spells.wotlklanded : sacrificeTaken, sacrificeTakes;
import dmangos.clientversion : isTbc, isWotlk;

/// The passive spells of a family's pets (`CreatureFamily.dbc`'s skill lines, the spells `SkillLineAbility.dbc` has a
/// pet learn as it gets the skill), as `isPassive` says of each.
uint[] familyPassives(const ClientData client, uint family, scope bool delegate(uint spell) isPassive)
{
    uint[] spells;
    const entry = client.creatureFamilies.lookup(family);
    if (entry is null)
        return null;
    foreach (skill; entry.skillLines)
        if (skill)
            foreach (ability; client.abilitiesForSkill(skill))
                if (ability.learnOnGetSkill && isPassive(ability.spellId))
                {
                    bool known;
                    foreach (s; spells)
                        known |= s == ability.spellId;
                    if (!known)
                        spells ~= ability.spellId;
                }
    return spells;
}

/// See the module documentation.
final class PetAuras
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.character.roles : peer, PlayerPresence;
    import dmangos.world.combat.unit : UnitRef;
    import dmangos.world.character : Character;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerPresence me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Pets pets;
    }

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;

    ///
    this(Character me, WorldEnvironment env)
    {
        this.me = me;
        this.character = me;
        this.env = env;
    }

    import dmangos.world.spells.auras : Aura, AuraType, makeAura;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.spells.modifiers : applySpellMod, effectOp, SpellModOp;
    import dmangos.world.spells : SpellInfo;

    /// The owner's modifiers that count for `pet`'s spells: an outdoors-only talent's while the pet is outdoors.
    private const(Aura)[] petModifiers(Creature pet)
    {
        enum uint onlyOutdoors = 0x8000; // SPELL_ATTR_OUTDOORS_ONLY
        bool outdoors = true, checked;
        const(Aura)[] mods;
        foreach (aura; me.state.auras.list)
        {
            if (!aura.has(AuraType.addFlatModifier) && !aura.has(AuraType.addPctModifier))
                continue;
            if (aura.spell.attributes & onlyOutdoors)
            {
                if (!checked)
                {
                    checked = true;
                    outdoors = petOutdoors(pet);
                }
                if (!outdoors)
                    continue;
            }
            mods ~= aura;
        }
        return mods;
    }

    /// Whether `pet` is outdoors (where the map has no buildings to tell, it is).
    private bool petOutdoors(Creature pet)
    {
        if (pet is null)
            return true;
        if (auto terrain = me.map.collision)
            if (terrain.hasVmaps)
            {
                const p = pet.position;
                return terrain.isOutdoors(p.x, p.y, p.z + 2.0f);
            }
        return true;
    }

    /// `value` of `spell`'s property `op` as `pet` casts it: with this owner's modifiers (its talents).
    package(dmangos.world) T spellMod(T)(SpellModOp op, const(SpellInfo)* spell, T value, Creature pet)
    {
        if (me.state is null)
            return value;
        return applySpellMod(petModifiers(pet), op, *spell, value);
    }

    /// The value of effect `i` of `pet`'s `spell`, with this owner's modifiers of its index and of all effects.
    package(dmangos.world) int effectMod(const(SpellInfo)* spell, size_t i, int value, Creature pet)
    {
        if (me.state is null)
            return value;
        const mods = petModifiers(pet);
        return applySpellMod(mods, SpellModOp.allEffects, *spell, applySpellMod(mods, effectOp(i), *spell, value));
    }

    private bool outdoorsWas = true; // where the pet was at its passives' last casting
    private bool petOutWas; // whether a pet was out at the last look

    /// A Forever realm's Lone Wolf counts with no pet out alone (`foreverrules.loneWolfUndone`): its buff shown while
    /// it does, and as a pet comes or goes, its owner's stats again.
    private void refreshForPetOut()
    {
        const out_ = me.state.values.summonGuid != 0;
        const forever = env.clientData !is null && env.clientData.foreverIds.length;
        if (forever)
            showLoneWolf(out_);
        if (out_ == petOutWas)
            return;
        petOutWas = out_;
        if (forever)
            me.state.refreshEquipmentStats(env.worldData);
    }

    /// Lone Wolf's buff on its hunter while it counts (`foreverrules.loneWolfShown`), and off when it does not.
    private void showLoneWolf(bool petOut)
    {
        import dmangos.world.character.player : DeathState;
        import dmangos.world.spells.foreverrules : loneWolfBuff, loneWolfShown;

        const id = env.clientData.foreverSpell(loneWolfBuff);
        const want = me.state.deathState == DeathState.alive && loneWolfShown(env.clientData, me.state.auras.list,
            petOut);
        auto had = me.state.auras.find(id);
        if (want && had is null)
        {
            if (auto spell = env.worldData.spells.spell(id))
                auras.applyAuraEffect(spell, 0, me.state.guid);
        }
        else if (!want && had !is null)
            auras.removeAura(had);
    }

    /**
     * `pet` casts its passive auras on itself again, with this owner's modifiers as they are now (see the module
     * documentation); the ones it had of them go first. Its stats follow (`showPetStats`, at its next tick).
     */
    package void refreshPassives(Creature pet)
    {
        import dmangos.world.creatures.petauras : familyPassives;
        import dmangos.world.spells.casting : effectValue;
        import dmangos.protocol.updatefields : UNIT_FIELD_LEVEL;

        auto state = pet is null ? null : pet.petData;
        if (state is null || me.state is null || pet is pets.charmed_ || !pet.alive)
            return;
        foreach (id; state.passives)
            foreach (aura; pet.auras.list.dup)
                if (aura.spell.id == id && aura.caster == pet.guid)
                    pet.auras.remove(aura, pet.values);
        state.passives = null;
        uint[] passives = familyPassives(env.clientData, pet.template_.family, (uint id) {
            const s = env.worldData.spells.spell(id);
            return s !is null && s.isPassive;
        });
        foreach (s; state.spells)
            if (const info = env.worldData.spells.spell(s.spell))
                if (info.isPassive && info.hasEffect(SpellEffect.applyAura))
                    passives ~= s.spell;
        foreach (aura; me.state.auras.list) // the owner's talents' (`spell_pet_auras`; 3.3.5a's by their tooltips:
            if (aura.caster == me.state.guid) // `dmangos.world.spells.wotlkclassrules.talentPetAuras`)
            {
                if (const given = env.worldData.pets.petAuraOf(aura.spell.id, pet.template_.entry))
                    passives ~= given;
                else if (isWotlk)
                    passives ~= talentPetAuras(aura.spell.id);
            }
        const level = pet.values.level;
        outdoorsWas = petOutdoors(pet);
        foreach (id; passives)
        {
            const spell = env.worldData.spells.spell(id);
            if (spell is null || pet.auras.find(id) !is null)
                continue;
            castOnPet(pet, spell, level);
            state.passives ~= id;
        }
        updatePetAreaAuras();
    }

    private enum uint demonicKnowledge = 35_696;

    /**
     * 2.4.3's and 3.3.5a's Demonic Knowledge: "Increases your spell damage by an amount equal to $s1% of the total of your active
     * demon's Stamina plus Intellect" (the talent's tooltip; its pet aura's own amount a flat 12).
     */
    private int demonicKnowledgeShare(Creature pet)
    {
        import dmangos.world.core.defines : Stat;

        foreach (rank; [35693u, 35692, 35691])
            if (me.state.knowsSpell(rank))
                if (const talent = env.worldData.spells.spell(rank))
                    return (pet.values.stat(Stat.stamina) + pet.values.stat(Stat.intellect)) * talent.simpleValue(0) / 100;
        return 0;
    }

    /// The demon `pet`'s stats are others than they were: Demonic Knowledge's share of them follows.
    private void statsShown(Creature pet)
    {
        static if (isTbc)
        {
            auto aura = pet is null || pet is pets.charmed_ ? null : pet.auras.find(demonicKnowledge);
            const spell = aura is null ? null : env.worldData.spells.spell(demonicKnowledge);
            if (spell is null || aura.amount[0] == demonicKnowledgeShare(pet))
                return;
            pet.auras.remove(aura, pet.values);
            castOnPet(pet, spell, pet.values.level);
        }
    }

    /// `pet` casts the aura of `spell` on itself at `level`, its owner's modifiers on its values.
    private Aura castOnPet(Creature pet, const(SpellInfo)* spell, uint level)
    {
        import std.random : uniform01;
        import dmangos.world.spells.casting : duration, effectValue;

        int[3] values;
        foreach (j; 0 .. 3)
            if (spell.effect[j] == SpellEffect.applyAura || spell.effect[j] == SpellEffect.applyAreaAuraParty
                    || spell.effect[j] == SpellEffect.applyAreaAuraPet || spell.effect[j] == SpellEffect.applyAreaAuraRaid
                    || spell.effect[j] == SpellEffect.applyAreaAuraOwner)
                values[j] = effectMod(spell, j, effectValue(*spell, j, level, uniform01(me.map.random)), pet);
        static if (isTbc) // (and 3.3.5a's)
            if (spell.id == demonicKnowledge)
                values[0] = demonicKnowledgeShare(pet);
        enum uint animalHandler = 68_361; // (3.3.5a: its talent's rank's `$s2`, not its own 10)
        if (isWotlk && spell.id == animalHandler)
            foreach (rank; [34_453u, 34_454])
                if (auto talent = me.state.auras.find(rank))
                    values[0] = talent.amount[1];
        const ms = duration(*spell, env.clientData, level);
        bool isNew;
        auto aura = pet.auras.apply(makeAura(spell, pet.guid, level, ms, Yes.positive, values), pet.values, isNew);
        if (me.map.findObject(pet.guid) is pet) // (not while it is being made)
            me.map.flushObjectChanges(pet);
        return aura;
    }

    /// An aura of this player's began or ended: a modifier (a talent) or a pet aura's spell changes its pet's passives.
    package(dmangos.world) void ownerAuraChanged(Aura aura, bool apply)
    {
        auto pet = pets.ownPet;
        if (pet is null || pet.petData is null || !pet.alive)
            return;
        if (aura.has(AuraType.addFlatModifier) || aura.has(AuraType.addPctModifier)
                || aura.spell.id in env.worldData.pets.petAuras)
            refreshPassives(pet);
    }

    static if (isWotlk)
    /// 3.3.5a's Improved Demonic Tactics: "Increases your summoned demon's critical strike chance equal to $s1% of your
    /// critical strike chance" (its spells').
    private float demonCritShare()
    {
        static immutable uint[] improvedDemonicTactics = [54_347, 54_348, 54_349];
        import dmangos.world.spells.auras : AuraType;

        foreach (rank; improvedDemonicTactics)
            if (auto talent = me.state.auras.find(rank))
                return (me.state.spellCritFromIntellect() + me.state.auras.total(AuraType.modSpellCritChance)
                    + me.state.auras.total(AuraType.modCritChanceAll)) * talent.amount[0] / 100;
        return 0;
    }

    /// 2.4.3: the pet's share of this player's stats (`dmangos.world.creatures.pet.ownerShare`), shown again if it changed.
    private void refreshOwnerShare(Creature pet)
    {
        static if (isTbc)
        {
            import dmangos.world.creatures.pet : ownerShare, OwnerStats;
            import dmangos.protocol.updatefields : PLAYER_FIELD_MOD_DAMAGE_DONE_NEG, PLAYER_FIELD_MOD_DAMAGE_DONE_POS;

            enum uint fire = 2, shadow = 5;
            const stats = me.state.stats;
            ref v = me.state.values;
            OwnerStats o;
            o.classId = me.state.classId;
            o.stamina = stats.stats[2];
            o.intellect = stats.stats[3];
            o.rangedAttackPower = stats.rangedAttackPower;
            o.strength = stats.stats[0];
            o.attackPower = stats.attackPower;
            o.resistances = stats.resistances;
            o.fireDamage = cast(int) v.get!PLAYER_FIELD_MOD_DAMAGE_DONE_POS(fire)
                - cast(int) v.get!PLAYER_FIELD_MOD_DAMAGE_DONE_NEG(fire);
            o.shadowDamage = cast(int) v.get!PLAYER_FIELD_MOD_DAMAGE_DONE_POS(shadow)
                - cast(int) v.get!PLAYER_FIELD_MOD_DAMAGE_DONE_NEG(shadow);
            static if (isWotlk)
            {
                import dmangos.world.creatures.summonstats : ghoulBonus;

                o.ghoulBonus = ghoulBonus(character);
            }
            static if (isWotlk) // (Wild Hunt's ranks, the pet's talent: 62758, 62762)
                foreach (rank; [62_758u, 62_762u])
                    if (pet.petData.knows(rank))
                        if (const talent = rank in env.worldData.spells.byId)
                        {
                            o.wildHuntStamina = talent.basePoints[0] + 1;
                            o.wildHuntAttack = talent.basePoints[1] + 1;
                        }
            auto share = ownerShare(pet.petData.type, o);
            itemShare(share);
            static if (isWotlk)
            {
                import dmangos.world.spells.glyphs : demonGlyphs;

                share.crit = demonCritShare();
                import dmangos.world.creatures.pet : PetType;

                // Hunter vs. Wild: "you and your pet's attack power ... equal to $s1% of your total Stamina"
                if (pet.petData.type == PetType.hunter)
                    foreach (rank; [56_339u, 56_340, 56_341])
                        if (auto talent = me.state.auras.find(rank))
                            share.attackPower += o.stamina * talent.amount[0] / 100;
                demonGlyphs(character, pet.template_.entry, share.staminaPercent, share.attackPercent);
                share.talentPoints = me.state.auras.total(AuraType.modPetTalentPoints); // Beast Mastery
                if (share.talentPoints != pet.petData.ownerShare.talentPoints)
                {
                    pet.petData.ownerShare.talentPoints = share.talentPoints;
                    pets.showTalentPoints();
                }
            }
            if (share != pet.petData.ownerShare)
            {
                pet.petData.ownerShare = share;
                pet.petData.statsShownAt = uint.max; // (its update shows them)
            }
        }
    }

    /// Whether `spell` has an effect of `SPELL_EFFECT_APPLY_AREA_AURA_PET` (or 2.4.3's `..._OWNER`, a pet's for its
    /// owner: Soul Link, Demonic Knowledge); its mask.
    private static ubyte areaEffects(const(SpellInfo)* spell)
    {
        ubyte mask;
        foreach (i; 0 .. 3)
            if (spell.effect[i] == SpellEffect.applyAreaAuraPet || spell.effect[i] == SpellEffect.applyAreaAuraOwner)
                mask |= 1 << i;
        return mask;
    }

    /// The radius of `spell`'s pet area aura (0: anywhere on the map).
    private float areaRadius(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.casting : radius;

        foreach (i; 0 .. 3)
            if (spell.effect[i] == SpellEffect.applyAreaAuraPet || spell.effect[i] == SpellEffect.applyAreaAuraOwner)
                return radius(*spell, i, env.clientData);
        return 0;
    }

    /**
     * The pet area auras (`SPELL_EFFECT_APPLY_AREA_AURA_PET`): the pet's own are given to this player, this player's
     * own to its pet, while both live within the aura's radius; those whose source is gone go. Each second
     * (`updateAreaAuras`), and as the pet's auras change. A pet that went in or out of doors casts its passives
     * again (an outdoors-only talent: Bestial Swiftness).
     */
    package(dmangos.world) void updatePetAreaAuras()
    {
        import dmangos.world.character.player : DeathState;

        if (me.state is null)
            return;
        refreshForPetOut();
        auto pet = pets.ownPet;
        const petHere = linkedPet(pet) && pet.alive && me.map.findObject(pet.guid) is pet;
        const alive = me.state.deathState == DeathState.alive;
        if (petHere && pet.petData !is null && petOutdoors(pet) != outdoorsWas)
            return refreshPassives(pet); // (which comes back here)
        if (petHere && pet.petData !is null)
            refreshOwnerShare(pet), statsShown(pet);
        bool near(const(SpellInfo)* spell)
        {
            const r = areaRadius(spell);
            if (r <= 0)
                return true;
            const a = me.state.position, b = pet.position;
            return a.distanceSq(b) <= r * r;
        }
        // The pet's, on this player.
        foreach (aura; me.state.auras.list.dup)
            if (aura.caster != me.state.guid && areaEffects(aura.spell))
            {
                Aura source = petHere && aura.caster == pet.guid ? pet.auras.find(aura.spell.id) : null;
                if (source is null || source.caster != pet.guid || !alive || !near(aura.spell))
                    auras.removeAura(aura);
            }
        if (petHere && alive)
            foreach (source; pet.auras.list.dup)
                if (source.caster == pet.guid && areaEffects(source.spell) && near(source.spell))
                {
                    if (auto had = me.state.auras.find(source.spell.id))
                    {
                        if (had.caster != pet.guid || had.amount == source.amount)
                            continue;
                        auras.removeAura(had); // its amounts changed (its owner's talents)
                    }
                    auto copy = makeAura(source.spell, pet.guid, source.casterLevel, -1, Yes.positive, source.amount);
                    copy.effects &= areaEffects(source.spell);
                    auras.add(copy);
                }
        // This player's, on its pet.
        if (!petHere)
            return;
        bool changed;
        foreach (aura; pet.auras.list.dup)
            if (aura.caster == me.state.guid && areaEffects(aura.spell))
            {
                auto source = me.state.auras.find(aura.spell.id);
                if (source is null || source.caster != me.state.guid || !alive || !near(aura.spell))
                {
                    pet.loseAura(aura);
                    changed = true;
                }
            }
        if (alive)
            foreach (source; me.state.auras.list)
                if (source.caster == me.state.guid && areaEffects(source.spell) && near(source.spell))
                {
                    if (auto had = pet.auras.find(source.spell.id))
                    {
                        if (had.caster != me.state.guid || had.amount == source.amount)
                            continue;
                        pet.loseAura(had);
                    }
                    auto copy = makeAura(source.spell, me.state.guid, source.casterLevel, -1, Yes.positive, source.amount);
                    copy.effects &= areaEffects(source.spell);
                    bool isNew;
                    pet.auras.apply(copy, pet.values, isNew);
                    changed = true;
                }
        if (changed)
            me.map.flushObjectChanges(pet);
    }

    /// What two items' auras add to the pet's stats, by their tooltips alone: "Increases your pet's attack power by 70, armor
    /// by 490 and Stamina by 52" (38297), "your pet's resistances by $s1" (37386).
    private void itemShare(OwnerShare)(ref OwnerShare share)
    {
        enum uint beastTamer = 38_297, voidStar = 37_386;
        if (me.state.auras.find(beastTamer) !is null)
        {
            share.attackPower += 70;
            share.armor += 490;
            share.stamina += 52;
        }
        if (auto star = me.state.auras.find(voidStar))
            foreach (ref resistance; share.resistances)
                resistance += star.amount[0];
    }

    /**
     * `SPELL_AURA_SPLIT_DAMAGE_PCT` on this player: of `damage` of school `school` about to hit it, each such aura's
     * share goes to the aura's caster instead, if that is another unit here and alive (Soul Link's copy: its demon),
     * logged as this player's damage to it. Returns what was split off.
     */
    package(dmangos.world) uint splitDamagePct(uint school, ref uint damage)
    {
        import dmangos.protocol.spell : nonMeleeDamageLog;
        import dmangos.world.combat.unit : Blow, dealDamage;

        uint split;
        foreach (aura; me.state.auras.list.dup)
            foreach (i; 0 .. 3)
            {
                if (damage == 0 || !(aura.effects & (1 << i)) || aura.type(i) != AuraType.splitDamagePct
                        || !(aura.misc(i) & (1 << school)) || aura.amount[i] <= 0 || aura.caster == me.state.guid)
                    continue;
                auto caster = me.map.unit(aura.caster);
                if (!caster || !caster.alive)
                    continue;
                const share = cast(uint)(ulong(damage) * aura.amount[i] / 100);
                const take = sacrificeTakes(aura, caster, share); // (Divine Sacrifice's most)
                if (take == 0)
                    continue;
                damage -= take;
                split += take;
                auras.tellAround(aura.caster, nonMeleeDamageLog(aura.caster,
                    me.state.guid, aura.spell.id, take, school, 0, 0, No.periodic, 0, No.crit));
                dealDamage(UnitRef.init, caster, take, Blow.spell(school));
                sacrificeTaken(aura, caster, take, all: take < share);
            }
        return split;
    }

    /**
     * Whether `pet` (this player's pet) shares its pet auras: not a charmed creature, but 2.4.3's enslaved demon of a
     * warlock (Soul Link: "taken by your Imp, Voidwalker, Succubus, Felhunter, Felguard, or enslaved demon instead").
     */
    private bool linkedPet(Creature pet)
    {
        enum uint demon = 3, warlock = 9;
        if (pet is null || pet !is pets.charmed_)
            return pet !is null;
        return isTbc && me.state.classId == warlock && pet.template_.creatureType == demon; // (and 3.3.5a's)
    }

    /**
     * A dummy effect of this player's spell at its pet that `spell_pet_auras` gives the pet an aura for (Soul Link:
     * "Lasts as long as the demon is active"): the pet casts it on itself. True if it was one.
     */
    package(dmangos.world) bool petAuraDummy(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_LEVEL;

        auto pet = pets.ownPet;
        if (!linkedPet(pet) || pet.guid != target || !pet.alive)
            return false;
        const id = env.worldData.pets.petAuraOf(spell.id, pet.template_.entry);
        if (!id)
            return false;
        if (const aura = env.worldData.spells.spell(id))
        {
            if (auto had = pet.auras.find(id))
                pet.auras.remove(had, pet.values);
            castOnPet(pet, aura, pet.values.level);
            updatePetAreaAuras();
        }
        return true;
    }

    /// `spell` (Demonic Sacrifice) is about to kill this player's pet: what it gives for that demon, after (the
    /// aura's spell; 0: nothing).
    package(dmangos.world) uint sacrificed(const(SpellInfo)* spell, Creature pet)
    {
        import dmangos.world.spells.tooltipeffects : sacrificeAuraOf;

        if (pet is null || pet !is pets.ownPet || pet is pets.charmed_)
            return 0;
        return sacrificeAuraOf(spell.id, pet.template_.entry);
    }

    /// A demon is summoned: a sacrifice's effect is cancelled ("The effect is canceled if any Demon is summoned").
    package void demonSummoned()
    {
        import dmangos.world.spells.tooltipeffects : isSacrificeAura;

        foreach (aura; me.state.auras.list.dup)
            if (isSacrificeAura(aura.spell.id))
                auras.removeAura(aura);
    }
}
