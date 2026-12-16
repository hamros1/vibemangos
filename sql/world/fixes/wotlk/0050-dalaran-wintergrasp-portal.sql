-- The native keep destination is already present. The other two spells lead to the faction camps.
INSERT IGNORE INTO spell_target_position (spell_id,target_map,target_x,target_y,target_z,target_orientation) VALUES
    (58632,571,5101.284,2186.564,373.549,3.812),(58633,571,5025.857,3674.629,362.737,4.135);

-- Conditions 3 and 4 identify the player's faction. 4197001 and 4197002 identify the current keep holder.
INSERT IGNORE INTO world_condition (id,type,value_1,value_2,comment) VALUES
    (9300700,-1,4,4197001,'Alliance player and Alliance holds Wintergrasp'),
    (9300701,-1,3,4197002,'Horde player and Horde holds Wintergrasp'),
    (9300702,-2,9300700,9300701,'Wintergrasp portal can send this player to the keep'),
    (9300703,-3,4197001,0,'Alliance does not hold Wintergrasp'),
    (9300704,-3,4197002,0,'Horde does not hold Wintergrasp'),
    (9300705,-1,4,9300703,'Wintergrasp portal leads this player to the Alliance camp'),
    (9300706,-1,3,9300704,'Wintergrasp portal leads this player to the Horde camp');

INSERT IGNORE INTO db_script (kind,id,step,command,data_long_1,condition_id,comment) VALUES
    ('spell',58622,0,15,58681,9300702,'Dalaran portal to the player''s keep'),
    ('spell',58622,1,15,58632,9300705,'Dalaran portal to the Alliance camp'),
    ('spell',58622,2,15,58633,9300706,'Dalaran portal to the Horde camp');
