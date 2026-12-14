-- A Naj'entus Spine taken up ends the impaling of the player it was in (CMaNGOS-tbc: Remove Impaling Spine, 39977, in
-- its spell code); here the spine's own script casts it.
UPDATE gameobject_def SET script_name = 'go_najentus_spine' WHERE id = 185584 AND script_name = '';
