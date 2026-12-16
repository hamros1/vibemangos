-- Opening spells are generic actions from SkillLineAbility.dbc, available to every Death Knight race.
INSERT IGNORE INTO player_create_spell (race,class,spell,note)
SELECT player.race,player.class,opening.spell,'Opening'
FROM player_create player
CROSS JOIN (SELECT 3365 AS spell UNION ALL SELECT 6247 UNION ALL SELECT 6477) opening
WHERE player.class=6;
