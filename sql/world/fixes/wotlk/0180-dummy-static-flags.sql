-- Training dummies by their static flags: they cannot die (0x8), never leave their place (0x100) and take no part in a
-- fight (0x2000000), so that they let their attacker out of combat some seconds after its last blow. CMaNGOS gives its
-- rows of them the same flags (0x210010E: also no experience, no loot, no melee). Safe to run twice.
UPDATE creature_def SET static_flags_1 = static_flags_1 | 0x210010E
WHERE script_name = 'npc_wrath_combat_practice_target';
