-- A combat condition's counts of the caster's friends and enemies meeting a unit condition (each: the test, a
-- comparison as unit_condition's, a count; the two of a side both, or either with logic 1). The server reads the
-- enemies' (its threat list); the friends' are kept for later.
ALTER TABLE `combat_condition`
  ADD COLUMN `friend_condition_logic` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `enemy_condition_logic` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `friend_condition_id_0` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `friend_condition_id_1` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `friend_condition_op_0` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `friend_condition_op_1` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `friend_condition_count_0` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `friend_condition_count_1` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `enemy_condition_id_0` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `enemy_condition_id_1` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `enemy_condition_op_0` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `enemy_condition_op_1` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `enemy_condition_count_0` int(11) NOT NULL DEFAULT 0,
  ADD COLUMN `enemy_condition_count_1` int(11) NOT NULL DEFAULT 0;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (10);
