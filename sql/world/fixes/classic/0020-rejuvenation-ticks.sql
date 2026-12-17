-- The Dreamwalker Raiment (playclassicworld): "Your Rejuvenation ticks have a chance to restore ..." (28716): the druid's
-- own ticks (0x40000), not heals taken (0x8000). Safe to run twice.
UPDATE spell_proc SET proc_flags = 0x40000 WHERE spell_id = 28716;
