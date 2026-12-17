-- "Vehicular Gnomeslaughter" (achievement 1723, criterion 7704): "Kill 100 players in Wintergrasp using a vehicle or a
-- cannon." It had no condition, so any player killed anywhere would have counted: in Wintergrasp (area 4197), and from a
-- vehicle (kind 11, judged by the server).
REPLACE INTO `achievement_criterion_condition` (`criterion_id`, `type`, `value_1`, `value_2`, `script_name`) VALUES
(7704, 6, 4197, 0, ''),
(7704, 11, 0, 0, '');
