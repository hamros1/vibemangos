"""The upstream tables a merged table of ours is made from (tools/world/import.py, translate.py)."""

# The upstream tables a merged table is made from, and the value of its kind column for each.
LOOT = {f'{s}_loot_template': s for s in ('creature', 'gameobject', 'item', 'fishing', 'skinning', 'pickpocketing',
                                          'disenchant', 'prospecting', 'mail', 'reference')}
SCRIPTS = {'dbscripts_on_creature_death': 'creature_death', 'dbscripts_on_creature_movement': 'creature_movement',
           'dbscripts_on_event': 'event', 'dbscripts_on_go_template_use': 'gameobject_def_use',
           'dbscripts_on_go_use': 'gameobject_use', 'dbscripts_on_gossip': 'gossip',
           'dbscripts_on_quest_end': 'quest_end', 'dbscripts_on_quest_start': 'quest_start',
           'dbscripts_on_relay': 'relay', 'dbscripts_on_spell': 'spell'}
