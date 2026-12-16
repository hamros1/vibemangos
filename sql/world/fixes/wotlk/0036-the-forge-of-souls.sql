UPDATE instance_template SET script_name = 'wrath_the_forge_of_souls'
WHERE map = 632 AND script_name = '';

INSERT IGNORE INTO spell_script (spell_id,script_name) VALUES
    (68839,'spell_wrath_bronjahm_corrupt_soul'),
    (68793,'spell_wrath_bronjahm_magic_bane'),(69050,'spell_wrath_bronjahm_magic_bane'),
    (68921,'spell_wrath_bronjahm_soulstorm'),(69049,'spell_wrath_bronjahm_soulstorm'),
    (68870,'spell_wrath_bronjahm_soulstorm_visual');
