-- Theramore's combat dummies cannot die (0x8), never leave their place (0x100) and take no part in a fight (0x2000000),
-- as 2.4.3's row of them says (0x210010E). Safe to run twice.
UPDATE creature_def SET static_flags_1 = static_flags_1 | 0x210010E WHERE id = 4952;
