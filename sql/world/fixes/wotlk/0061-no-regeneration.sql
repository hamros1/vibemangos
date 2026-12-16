-- Creatures that get no health or mana back on their own (TBC-DB: the chess pieces, the wounded, the Necrotic Shards,
-- the Demoniac Scryer): TrinityCore stops theirs in its scripts, so its rows say they regenerate.
UPDATE creature_def SET regenerate_stats = 0 WHERE id IN (8440, 12923, 12924, 12925, 12936, 12937, 12938, 15328,
15414, 15421, 15422, 15424, 16136, 16172, 16421, 16971, 17211, 17469, 20284, 21160, 21292, 21664, 21682, 21683,
21684, 21726, 21747, 21748, 21750, 21752, 22258, 22431, 23019, 23241, 23242, 23430, 24895, 24938, 25653);
