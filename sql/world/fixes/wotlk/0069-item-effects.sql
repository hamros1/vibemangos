-- How often the equip auras of 3.3.5a's trinkets and weapons proc, where Spell.dbc does not say: TrinityCore 3.3.5's
-- spell_proc. The cooldowns are those of the items' tooltips where they name one (30 and 45 s of the tanks' trinkets).
-- proc_ex 2: a critical strike or heal; 65536: a spell that deals no damage too ("Each time you cast a spell"). A rate per minute of 0 leaves the chance to the spell.
START TRANSACTION;
REPLACE INTO spell_proc (spell_id, school_mask, spell_family_name, spell_family_mask_0, spell_family_mask_1,
    spell_family_mask_2, proc_flags, proc_ex, ppm_rate, custom_chance, cooldown_ms) VALUES
    (49622, 0, 0, 0, 0, 0, 0, 65536, 0, 0, 50000), -- Bonus Mana Regen
    (52420, 0, 0, 0, 0, 0, 0, 0, 0, 0, 30000),  -- Soul Harvester's Charm
    (54841, 0, 0, 0, 0, 0, 0, 2, 0, 0, 2500),   -- the Thunder Capacitor
    (57345, 0, 0, 0, 0, 0, 0, 0, 0, 0, 45000),  -- Darkmoon Card: Greatness
    (60519, 0, 0, 0, 0, 0, 0, 65536, 0, 0, 50000), -- Spark of Life
    (60529, 0, 0, 0, 0, 0, 0, 0, 0, 0, 45000),  -- the Forethought Talisman
    (64411, 0, 0, 0, 0, 0, 17408, 0, 0, 0, 0),  -- Blessing of Ancient Kings: heals of every kind
    (64415, 0, 0, 0, 0, 0, 17408, 0, 0, 0, 45000), -- Val'anyr
    (64738, 0, 0, 0, 0, 0, 0, 65536, 0, 0, 50000), -- Show of Faith
    (65002, 0, 0, 0, 0, 0, 0, 65536, 0, 0, 50000), -- Bonus Mana Regen
    (67702, 0, 0, 0, 0, 0, 0, 0, 0, 0, 45000),  -- Death's Choice
    (67712, 0, 0, 0, 0, 0, 69632, 2, 0, 0, 2000), -- Reign of the Unliving
    (67758, 0, 0, 0, 0, 0, 69632, 2, 0, 0, 2000), -- Reign of the Dead
    (67771, 0, 0, 0, 0, 0, 0, 0, 0, 0, 45000),  -- Death's Choice (heroic)
    (69739, 0, 0, 0, 0, 0, 0, 0, 0, 0, 50000),  -- the Shiny Shard of the Scale
    (69755, 0, 0, 0, 0, 0, 0, 0, 0, 0, 50000),  -- the Purified Shard of the Scale
    (71406, 0, 0, 0, 0, 0, 0, 0, 0, 50, 0),     -- the Tiny Abomination in a Jar
    (71519, 0, 0, 0, 0, 0, 0, 0, 0, 0, 105000), -- Deathbringer's Will
    (71545, 0, 0, 0, 0, 0, 0, 0, 0, 50, 0),     -- the Tiny Abomination in a Jar (heroic)
    (71562, 0, 0, 0, 0, 0, 0, 0, 0, 0, 105000), -- Deathbringer's Will (heroic)
    (71564, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0),      -- Deadly Precision
    (71585, 0, 0, 0, 0, 0, 0, 65536, 0, 0, 50000), -- the Purified Lunar Dust
    (71611, 0, 0, 0, 0, 0, 0, 0, 0, 0, 45000),  -- Althor's Abacus
    (71634, 0, 0, 0, 0, 0, 0, 0, 0, 0, 30000),  -- the Corpse Tongue Coin
    (71640, 0, 0, 0, 0, 0, 0, 0, 0, 0, 30000),  -- the Corpse Tongue Coin (heroic)
    (71642, 0, 0, 0, 0, 0, 0, 0, 0, 0, 45000),  -- Althor's Abacus (heroic)
    (71880, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0),      -- Heartpierce
    (71892, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0),      -- Heartpierce (heroic)
    (71903, 0, 0, 0, 0, 0, 0, 0, 12, 0, 0),     -- Shadowmourne
    (75465, 0, 0, 0, 0, 0, 0, 0, 0, 0, 50000),  -- the Charred Twilight Scale
    (75474, 0, 0, 0, 0, 0, 0, 0, 0, 0, 50000),  -- the Charred Twilight Scale (heroic)
    (75475, 0, 0, 0, 0, 0, 0, 0, 0, 0, 45000),  -- the Petrified Twilight Scale
    (75481, 0, 0, 0, 0, 0, 0, 0, 0, 0, 45000);  -- the Petrified Twilight Scale (heroic)
UPDATE spell_proc SET cooldown_ms = 2500 WHERE spell_id = 37657; -- "not ... more often than once every 2.5 sec."
COMMIT;
