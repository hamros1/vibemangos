UPDATE instance_template SET script_name = 'wrath_ahnkahet'
WHERE map = 619 AND script_name = '';

UPDATE gameobject_def SET script_name = 'go_wrath_ahnkahet_nerubian_device'
WHERE id IN (193093,193094) AND script_name = '';
