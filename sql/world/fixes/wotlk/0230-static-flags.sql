-- Creatures that never leave their place (static flag 0x100: cannons, wards, totems, eggs, mines, Mimiron's fires), by
-- TrinityCore's movement data ("rooted") and CMaNGOS's flags, with what CMaNGOS has besides for those: no melee
-- (0x100000), out of every fight (0x2000000).
UPDATE creature_def SET static_flags_1 = static_flags_1 | 0x100 WHERE id IN (
    10218, 11502, 14466, 22009, 23771, 23876, 24210, 25284, 25534, 25741, 26471, 26678, 27064, 27212, 27430, 27714,
    27894, 27987, 28156, 28366, 28408, 28823, 29110, 29475, 29483, 29613, 29649, 29747, 29790, 30066, 30236, 30391,
    30435, 30527, 31103, 31143, 31144, 31146, 31204, 31243, 31280, 31461, 31462, 31547, 32347, 32541, 32542, 32543,
    32545, 32546, 32547, 32666, 32667, 32795, 32926, 32938, 33184, 33229, 33243, 33264, 33272, 33352, 33353, 34047,
    34068, 34096, 34110, 34121, 34149, 34362, 34363, 36021, 36024, 36934, 38461, 39420, 39711, 39759, 39820, 40187,
    40617, 41839);
UPDATE creature_def SET static_flags_1 = static_flags_1 | 0x100100 WHERE id IN (
    6386, 7785, 8510, 14465, 14751, 14752, 15112, 20208, 20343, 20687, 22318, 22322, 23811, 24045, 24046, 24224,
    25401, 25987, 27435, 28306, 30444);
UPDATE creature_def SET static_flags_1 = static_flags_1 | 0x2000100 WHERE id IN (
    30122, 33174);
