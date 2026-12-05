-- What TBC-DB lacks, applied after each import (tools/world/import.py --fixes). Safe to run again.

-- TBC-DB ends 33 recurring events on 2025-12-31 00:00, a stand-in date, not one of the events' own: Midsummer,
-- Brewfest, the battleground weekends, Night Time, the Edge of Madness, the tavern shows. From 2026 none of them
-- would start again. Classic-DB's rows of the same events run to 2030 and later. Events that did end (the arena
-- seasons in 2022, the 2011 Blizzcon concert) keep their dates.
UPDATE game_event_time SET end_time = '2050-12-31 00:00:00' WHERE end_time = '2025-12-31 00:00:00';
