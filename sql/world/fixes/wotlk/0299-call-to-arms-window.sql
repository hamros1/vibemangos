-- Build 12340 Holidays.dbc: the six Call to Arms weekends last 96 hours on a six-week cycle.
UPDATE game_event SET length = 5760
    WHERE holiday IN (283, 284, 285, 353, 400, 420)
      AND occurrence = 60480 AND length = 6240;
