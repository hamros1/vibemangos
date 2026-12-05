-- What TBC-DB lacks, applied after each import (tools/world/import.py --fixes). Safe to run again.

-- The Smuggled Mana Cells of Bash'ir Landing (187039) are seen only in phase 2, the Bash'ir Phasing Device's (spell
-- 44856, 2.4.3 Spell.dbc: an aura of phase 2 on its party; "able to see the smuggled mana cells"). TrinityCore 3.3.5
-- places all 13 in phase 2 alone.
UPDATE gameobject_spawn SET phase_mask = 2 WHERE def_id = 187039 AND phase_mask = 1;
