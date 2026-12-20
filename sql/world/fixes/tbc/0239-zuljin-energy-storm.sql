-- Energy Storm zaps once when a mana cast finishes. In the native proc flags both helpful and harmful spells qualify.
-- Keep the existing 500 ms proc recovery and select the cast-finished event (PROC_EX_CAST_END).
UPDATE spell_proc SET proc_ex = 0x80000 WHERE spell_id = 43983;
