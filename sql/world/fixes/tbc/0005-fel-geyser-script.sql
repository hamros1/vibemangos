-- Gurtogg Bloodboil's Fel Geysers blast as they rise (CMaNGOS-tbc sets them going from his script); here the geyser's
-- own script does.
UPDATE creature_def SET script_name = 'npc_fel_geyser' WHERE id = 23254 AND script_name = '';
