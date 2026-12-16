/**
 * The profession specializations (ScriptDevAI's `npc_professions`): the blacksmiths who teach (and
 * take back) Armorsmithing and Weaponsmithing and the three weapon masteries, and the leatherworkers
 * of the Dragonscale, Elemental and Tribal schools.
 *
 * Classic has no "unlearn specialization" spells (they came with the next expansion), so forgetting one
 * is done here directly: the specialization goes, with the recipes its plans and patterns taught, for
 * the price CMaNGOS asks; nobody may forget one while wearing an item that needs it.
 */
module dmangos.content.professions;

import dmangos.scripting;

/// `SkillLine`s.
private enum : uint { skillBlacksmithing = 164, skillLeatherworking = 165 }

/// The cost of forgetting a specialization by the player's level (`GetUnlearnCostMedium`, `GetUnlearnCostLow`).
uint unlearnCostMedium(uint level) pure nothrow @nogc @safe
{
    return level < 51 ? 250_000 : level < 66 ? 500_000 : 1_000_000;
}

/// ditto
uint unlearnCostLow(uint level) pure nothrow @nogc @safe
{
    return level < 66 ? 50_000 : 100_000;
}

/**
 * Myolor Sunderfury and Krathok Moltenfist refer eligible blacksmiths to the Armorsmith or Weaponsmith
 * quest and restore an earned specialization. The specialty trainers teach recipes and handle unlearning.
 * Lilith, Kilram and Seril teach and take back the three weapon masteries.
 */
@creature("npc_prof_blacksmith")
struct ProfessionBlacksmith
{
    enum : uint
    {
        spellWeapon = 9787, spellArmor = 9788, spellHammer = 17_040, spellAxe = 17_041, spellSword = 17_039,
        spellLearnWeapon = 9789, spellLearnArmor = 9790, spellLearnHammer = 17_044, spellLearnAxe = 17_043,
        spellLearnSword = 17_042,
        factionArmor = 46, factionWeapon = 289,
        spellChooseArmor = 17_451, spellChooseWeapon = 17_452,
        // Trainers.
        omni1 = 11_145, omni2 = 11_176, weapon1 = 11_146, weapon2 = 11_178, armor1 = 5164, armor2 = 11_177,
        hammer = 11_191, axe = 11_192, sword = 11_193,
    }

    /// What an option does.
    enum Action : uint
    {
        train = 1, learnArmor, learnWeapon,
        // Asking first, then doing it.
        askUnlearnWeapon, askUnlearnArmor, askLearnHammer, askLearnAxe, askLearnSword,
        askUnlearnHammer, askUnlearnAxe, askUnlearnSword,
        unlearnWeapon, unlearnArmor, learnHammer, learnAxe, learnSword, unlearnHammer, unlearnAxe, unlearnSword,
        chooseArmor, chooseWeapon,
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        const p = e.player;
        GossipMenu menu;
        const entry = me.self.entry;
        if (isSelector(entry) && mayStudy(me, p))
        {
            if (mayChoose(me, p))
            {
                menu.add(GossipIcon.chat, "I wish to become an armorsmith.", Action.chooseArmor);
                menu.add(GossipIcon.chat, "I wish to become a weaponsmith.", Action.chooseWeapon);
            }
            else
            {
                const name = entry == omni1 ? "Myolor" : "Krathok";
                if (earnedArmor(me, p))
                    menu.add(GossipIcon.chat, name
                        ~ ", I was once an armorsmith and wish to retake the hammer once more!"
                        ~ " Teach me the way of the armorsmith.", Action.learnArmor);
                if (earnedWeapon(me, p))
                    menu.add(GossipIcon.chat, name
                        ~ ", I was once a weaponsmith and wish to retake the hammer once more!"
                        ~ (entry == omni1 ? " Teach me the way of the weaponsmith!"
                            : " Teach me the way of the weaponsmith."),
                        Action.learnWeapon);
            }
        }
        if (me.skillOf(p, skillBlacksmithing) >= 225)
        {
            switch (entry)
            {
            case weapon1, weapon2:
                if (me.knowsSpell(p, spellWeapon))
                {
                    menu.add(GossipIcon.chat, "I wish to unlearn the art of Weaponsmithing", Action.askUnlearnWeapon);
                    menu.add(GossipIcon.trainer, "Train me.", Action.train);
                }
                break;
            case armor1, armor2:
                if (me.knowsSpell(p, spellArmor))
                {
                    menu.add(GossipIcon.chat, "I wish to unlearn the art of Armorsmithing", Action.askUnlearnArmor);
                    menu.add(GossipIcon.trainer, "Train me.", Action.train);
                }
                break;
            default:
                break;
            }
        }
        if (me.knowsSpell(p, spellWeapon) && me.levelOf(p) > 49 && me.skillOf(p, skillBlacksmithing) >= 250)
        {
            const mastered = me.knowsSpell(p, spellHammer) || me.knowsSpell(p, spellAxe)
                || me.knowsSpell(p, spellSword);
            switch (entry)
            {
            case hammer:
                if (!mastered)
                    menu.add(GossipIcon.chat, "Please teach me how to become a Hammersmith, Lilith",
                        Action.askLearnHammer);
                if (me.knowsSpell(p, spellHammer))
                    menu.add(GossipIcon.chat, "I wish to unlearn Hammersmithing", Action.askUnlearnHammer);
                break;
            case axe:
                if (!mastered)
                    menu.add(GossipIcon.chat, "Please teach me how to become an Axesmith, Kilram", Action.askLearnAxe);
                if (me.knowsSpell(p, spellAxe))
                    menu.add(GossipIcon.chat, "I wish to unlearn Axesmithing", Action.askUnlearnAxe);
                break;
            case sword:
                if (!mastered)
                    menu.add(GossipIcon.chat, "Please teach me how to become a Swordsmith, Seril",
                        Action.askLearnSword);
                if (me.knowsSpell(p, spellSword))
                    menu.add(GossipIcon.chat, "I wish to unlearn Swordsmithing", Action.askUnlearnSword);
                break;
            default:
                break;
            }
        }
        me.sendGossip(p, 0, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        const p = e.player;
        const level = me.levelOf(p);
        switch (e.action)
        {
        case Action.train:
            return me.openWindow(p, NpcWindow.trainer);
        // The second step: the same words again, now meaning it (and its price, to forget one).
        case Action.askUnlearnWeapon, Action.askUnlearnArmor:
            return confirm(me, p, "I wish to unlearn my blacksmith specialty",
                e.action + (Action.unlearnWeapon - Action.askUnlearnWeapon));
        case Action.askLearnHammer:
            return confirm(me, p, "Please teach me how to become a Hammersmith, Lilith", Action.learnHammer);
        case Action.askLearnAxe:
            return confirm(me, p, "Please teach me how to become an Axesmith, Kilram", Action.learnAxe);
        case Action.askLearnSword:
            return confirm(me, p, "Please teach me how to become a Swordsmith, Seril", Action.learnSword);
        case Action.askUnlearnHammer:
            return confirm(me, p, "I wish to unlearn Hammersmithing", Action.unlearnHammer);
        case Action.askUnlearnAxe:
            return confirm(me, p, "I wish to unlearn Axesmithing", Action.unlearnAxe);
        case Action.askUnlearnSword:
            return confirm(me, p, "I wish to unlearn Swordsmithing", Action.unlearnSword);
        // Doing it.
        case Action.chooseArmor, Action.chooseWeapon:
            if (isSelector(me.self.entry) && mayStudy(me, p) && mayChoose(me, p))
            {
                const armor = e.action == Action.chooseArmor;
                if (me.castAs(p, armor ? spellChooseArmor : spellChooseWeapon, p, triggered: true) == ActionResult.ok)
                    me.sayText(me.self.entry == omni1 ? (armor ? 6487 : 6486) : (armor ? 6491 : 6490), p);
            }
            break;
        case Action.learnArmor:
            if (isSelector(me.self.entry) && mayStudy(me, p) && earnedArmor(me, p))
                me.castAs(p, spellLearnArmor, p, triggered: true);
            break;
        case Action.learnWeapon:
            if (isSelector(me.self.entry) && mayStudy(me, p) && earnedWeapon(me, p))
                me.castAs(p, spellLearnWeapon, p, triggered: true);
            break;
        case Action.learnHammer:
            me.castAs(p, spellLearnHammer, p, triggered: true);
            break;
        case Action.learnAxe:
            me.castAs(p, spellLearnAxe, p, triggered: true);
            break;
        case Action.learnSword:
            me.castAs(p, spellLearnSword, p, triggered: true);
            break;
        case Action.unlearnWeapon:
            // A master of a weapon forgets it with the art it is part of.
            if (forget(me, p, spellWeapon, unlearnCostLow(level)))
                foreach (mastery; [spellHammer, spellAxe, spellSword])
                    if (me.knowsSpell(p, mastery))
                        me.unlearnSpell(p, mastery);
            break;
        case Action.unlearnArmor:
            forget(me, p, spellArmor, unlearnCostLow(level));
            break;
        case Action.unlearnHammer:
            forget(me, p, spellHammer, unlearnCostMedium(level));
            break;
        case Action.unlearnAxe:
            forget(me, p, spellAxe, unlearnCostMedium(level));
            break;
        case Action.unlearnSword:
            forget(me, p, spellSword, unlearnCostMedium(level));
            break;
        default:
            break;
        }
        me.closeGossip(p);
    }

    private static bool isSelector(uint entry)
    {
        return entry == omni1 || entry == omni2;
    }

    private static bool mayStudy(ref CreatureContext me, EntityRef player)
    {
        return me.levelOf(player) >= 40 && me.skillOf(player, skillBlacksmithing) >= 200
            && !me.knowsSpell(player, spellArmor) && !me.knowsSpell(player, spellWeapon);
    }

    private static bool mayChoose(ref CreatureContext me, EntityRef player)
    {
        return me.standingOf(player, factionArmor) < Standing.friendly
            && me.standingOf(player, factionWeapon) < Standing.friendly
            && !earnedArmor(me, player) && !earnedWeapon(me, player);
    }

    private static bool earnedArmor(ref CreatureContext me, EntityRef player)
    {
        return me.questStatus(player, 5283) == QuestProgress.rewarded
            || me.questStatus(player, 5301) == QuestProgress.rewarded;
    }

    private static bool earnedWeapon(ref CreatureContext me, EntityRef player)
    {
        return me.questStatus(player, 5284) == QuestProgress.rewarded
            || me.questStatus(player, 5302) == QuestProgress.rewarded;
    }

    private static void confirm(ref CreatureContext me, EntityRef player, string text, uint action)
    {
        GossipMenu menu;
        menu.add(GossipIcon.chat, text, action);
        me.sendGossip(player, 0, menu, false);
    }
}

/**
 * The leatherworkers of the three schools: one who has done a school's quest (any school's, to choose
 * again after forgetting one) and has none, with 225 skill at level 40, may learn the trainer's school;
 * one of the school trains and may forget it.
 */
@creature("npc_prof_leather")
struct ProfessionLeather
{
    enum : uint
    {
        spellDragon = 10_656, spellElemental = 10_658, spellTribal = 10_660,
        spellLearnDragon = 10_657, spellLearnElemental = 10_659, spellLearnTribal = 10_661,
        // Trainers.
        dragon1 = 7866, dragon2 = 7867, elemental1 = 7868, elemental2 = 7869, tribal1 = 7870, tribal2 = 7871,
    }

    /// The schools' quests, Alliance and Horde (`Q_DRAGON_ALLY` ...).
    private static immutable uint[6] schoolQuests = [5141, 5145, 5144, 5146, 5143, 5148];

    /// A school of a trainer: its specialization, the spell that teaches it, the words.
    private static struct School
    {
        uint spell, learn;
        string learnText, unlearnText;
    }

    private static immutable School[3] schools = [
        School(spellDragon, spellLearnDragon, "Please teach me how to become a Dragonscale leatherworker.",
            "I wish to unlearn my Dragonscale Leatherworking specialization!"),
        School(spellElemental, spellLearnElemental, "Please teach me how to become an Elemental leatherworker.",
            "I wish to unlearn my Elemental Leatherworking specialization!"),
        School(spellTribal, spellLearnTribal, "Please teach me how to become a Tribal leatherworker.",
            "I wish to unlearn my Tribal Leatherworking specialization!"),
    ];

    enum Action : uint { train = 1, learn, unlearn }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        const p = e.player;
        GossipMenu menu;
        const school = schoolOf(me.self.entry);
        if (school !is null && me.skillOf(p, skillLeatherworking) >= 225 && me.levelOf(p) > 39)
        {
            if (me.knowsSpell(p, school.spell))
            {
                menu.add(GossipIcon.chat, school.unlearnText, Action.unlearn);
                menu.add(GossipIcon.trainer, "Train me.", Action.train);
            }
            else if (mayChoose(me, p))
                menu.add(GossipIcon.chat, school.learnText, Action.learn);
        }
        me.sendGossip(p, 0, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        const p = e.player;
        const school = schoolOf(me.self.entry);
        if (school !is null)
            final switch (cast(Action) e.action)
            {
            case Action.train:
                return me.openWindow(p, NpcWindow.trainer);
            case Action.learn:
                if (mayChoose(me, p))
                    me.castAs(p, school.learn, p, triggered: true);
                break;
            case Action.unlearn:
                if (me.knowsSpell(p, school.spell))
                    forget(me, p, school.spell, unlearnCostMedium(me.levelOf(p)));
                break;
            }
        me.closeGossip(p);
    }

    /// Whether the player may choose a school: it has none, and has done a school's quest.
    private static bool mayChoose(ref CreatureContext me, EntityRef player)
    {
        foreach (s; schools)
            if (me.knowsSpell(player, s.spell))
                return false;
        foreach (quest; schoolQuests)
            if (me.questStatus(player, quest) == QuestProgress.rewarded)
                return true;
        return false;
    }

    private static immutable(School)* schoolOf(uint entry)
    {
        switch (entry)
        {
        case dragon1, dragon2:
            return &schools[0];
        case elemental1, elemental2:
            return &schools[1];
        case tribal1, tribal2:
            return &schools[2];
        default:
            return null;
        }
    }
}

/// A player forgets `spell` (and what it taught) for `cost`: not while wearing what needs it, nor
/// without the money. Whether it was forgotten.
private bool forget(ref CreatureContext me, EntityRef player, uint spell, uint cost)
{
    if (!me.knowsSpell(player, spell) || me.wearsItemNeeding(player, spell) || !me.takeMoney(player, cost))
        return false;
    me.unlearnSpell(player, spell);
    return true;
}

unittest
{
    import dmangos.content.kalimdortesting;

    alias self = dmangos.content.professions;

    assert(unlearnCostMedium(50) == 250_000 && unlearnCostMedium(60) == 500_000 && unlearnCostLow(60) == 50_000);

    // A first-time armorsmith gets Grumnus's referral at 40/200 and only learns from the quest.
    auto myolor = Driven!self("npc_prof_blacksmith", ProfessionBlacksmith.omni1);
    myolor.host.level = 39;
    myolor.host.skills[164] = 200;
    myolor.raise(GossipHello(hero));
    assert(myolor.host.menu.length == 0);
    myolor.host.level = 40;
    assert(myolor.raise(GossipHello(hero)));
    assert(myolor.host.menu.length == 2 && myolor.host.menu[0].action == ProfessionBlacksmith.Action.chooseArmor);
    myolor.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.chooseArmor));
    assert(myolor.host.has("cast as hero 17451") && myolor.host.has("text 6487") && myolor.host.has("close"));
    assert(!myolor.host.has("cast as hero 9790"));
    myolor.host.standings[ProfessionBlacksmith.factionArmor] = Standing.friendly;
    myolor.raise(GossipHello(hero));
    assert(myolor.host.menu.length == 0, "a referral alone does not qualify for relearning");
    myolor.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.chooseWeapon));
    myolor.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.learnArmor));
    assert(!myolor.host.has("cast as hero 17452") && !myolor.host.has("cast as hero 9790"));
    myolor.host.quests[5283] = QuestProgress.rewarded;
    myolor.raise(GossipHello(hero));
    assert(myolor.host.menu.length == 1 && myolor.host.menu[0].action == ProfessionBlacksmith.Action.learnArmor);
    myolor.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.learnArmor));
    assert(myolor.host.has("cast as hero 9790"));

    auto krathok = Driven!self("npc_prof_blacksmith", ProfessionBlacksmith.omni2);
    krathok.host.skills[164] = 200;
    krathok.raise(GossipHello(hero));
    assert(krathok.host.menu.length == 2 && krathok.host.menu[1].action == ProfessionBlacksmith.Action.chooseWeapon);
    krathok.raise(GossipSelect(hero, 0, 1, ProfessionBlacksmith.Action.chooseWeapon));
    assert(krathok.host.has("cast as hero 17452") && krathok.host.has("text 6490")
        && !krathok.host.has("cast as hero 9789"));

    // Lilith: the hammer, asked twice; then forgotten, for its price.
    auto lilith = Driven!self("npc_prof_blacksmith", ProfessionBlacksmith.hammer);
    lilith.host.skills[164] = 260;
    lilith.host.spells[ProfessionBlacksmith.spellWeapon] = true;
    lilith.raise(GossipHello(hero));
    assert(lilith.host.menu.length == 1 && lilith.host.menu[0].action == ProfessionBlacksmith.Action.askLearnHammer);
    lilith.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.askLearnHammer));
    assert(lilith.host.menu[0].action == ProfessionBlacksmith.Action.learnHammer);
    lilith.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.learnHammer));
    assert(lilith.host.has("cast as hero 17044"));
    lilith.host.spells[ProfessionBlacksmith.spellHammer] = true;
    lilith.host.money = 100_000;
    lilith.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.unlearnHammer));
    assert(!lilith.host.has("unlearn 17040"), "too poor");
    lilith.host.money = 600_000;
    lilith.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.unlearnHammer));
    assert(lilith.host.has("pay 500000") && lilith.host.has("unlearn 17040"));

    // A weaponsmith forgetting the art forgets its mastery too.
    auto ironus = Driven!self("npc_prof_blacksmith", ProfessionBlacksmith.weapon1);
    ironus.host.skills[164] = 300;
    ironus.host.spells[ProfessionBlacksmith.spellWeapon] = true;
    ironus.host.spells[ProfessionBlacksmith.spellSword] = true;
    ironus.host.money = 50_000;
    ironus.raise(GossipHello(hero));
    assert(ironus.host.menu.length == 2);
    ironus.raise(GossipSelect(hero, 0, 1, ProfessionBlacksmith.Action.train));
    assert(ironus.host.has("trainer"));
    ironus.raise(GossipSelect(hero, 0, 0, ProfessionBlacksmith.Action.unlearnWeapon));
    assert(ironus.host.has("unlearn 9787") && ironus.host.has("unlearn 17039"));

    // Peter Galen: Dragonscale for one who did a school's quest; not forgotten while worn.
    auto peter = Driven!self("npc_prof_leather", ProfessionLeather.dragon1);
    peter.host.skills[165] = 250;
    peter.raise(GossipHello(hero));
    assert(peter.host.menu.length == 0, "no school's quest done");
    peter.host.quests[5146] = QuestProgress.rewarded;
    peter.raise(GossipHello(hero));
    assert(peter.host.menu.length == 1 && peter.host.menu[0].action == ProfessionLeather.Action.learn);
    peter.raise(GossipSelect(hero, 0, 0, ProfessionLeather.Action.learn));
    assert(peter.host.has("cast as hero 10657"));
    peter.host.spells[ProfessionLeather.spellDragon] = true;
    peter.host.money = 1_000_000;
    peter.host.wearing = true;
    peter.raise(GossipSelect(hero, 0, 0, ProfessionLeather.Action.unlearn));
    assert(!peter.host.has("unlearn 10656"));
    peter.host.wearing = false;
    peter.raise(GossipSelect(hero, 0, 0, ProfessionLeather.Action.unlearn));
    assert(peter.host.has("unlearn 10656") && peter.host.money == 500_000);
}
