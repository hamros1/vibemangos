-- The Ashtongue Broken Akama frees after the Shade of Akama kneel to him and hail him (CMaNGOS-tbc does it from
-- Akama's script); here the Broken's own script does, at Akama's word.
UPDATE creature_def SET script_name = 'npc_ashtongue_broken' WHERE id = 23319 AND script_name = '';
