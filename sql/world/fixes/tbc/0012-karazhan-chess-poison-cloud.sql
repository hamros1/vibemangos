-- Karazhan's chess event: the Orc Warlock's Poison Cloud (37469) and its selector (37775) name the Alliance's pieces,
-- the Warlock's enemies (CMaNGOS-tbc names the Horde's own, so the cloud fell on the Warlock's side; TrinityCore's
-- conditions name the Alliance's, as the Human Conjurer's Rain of Fire names the Horde's).
DELETE FROM spell_script_target WHERE spell_id IN (37469, 37775);
INSERT INTO spell_script_target (spell_id, type, target_id, inverse_effect_mask) VALUES
    (37469, 1, 17211, 0), (37469, 1, 21160, 0), (37469, 1, 21664, 0), (37469, 1, 21682, 0), (37469, 1, 21683, 0),
    (37469, 1, 21684, 0),
    (37775, 1, 17211, 0), (37775, 1, 21160, 0), (37775, 1, 21664, 0), (37775, 1, 21682, 0), (37775, 1, 21683, 0),
    (37775, 1, 21684, 0);
