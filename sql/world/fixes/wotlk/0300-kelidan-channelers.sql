-- Keli'dan is protected from the time he appears until all five channelers are dead.
UPDATE creature_def
SET unit_flags = unit_flags | 0x02000300
WHERE id IN (17377, 18607);
