-- The Fel Cannonball Stacks of Ogri'la's Bombing Run have their target bunny (23118) beside them: CMaNGOS-tbc has
-- their linked trap's script (go_fel_cannonball_stack_trap) summon it; here the stack's own script does.
UPDATE gameobject_def SET script_name = 'go_fel_cannonball_stack' WHERE id = 185861 AND script_name = '';
