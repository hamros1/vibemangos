-- Bosses whose blows never crush (extra flag 0x40, ours): Illidan, Archimonde, Brutallus, Kil'jaeden and the others
-- that both CMaNGOS and TrinityCore name; what TrinityCore alone has is left out. Safe to run twice.
UPDATE creature_def SET extra_flags = extra_flags | 0x40 WHERE id IN (
    15689, 16011, 16028, 17842, 17968, 21362, 22898, 22917, 22947, 22949, 22950, 22997, 23418, 23576, 23577, 24674, 24850,
    24882, 24891, 24892, 25038, 25315, 25840);
