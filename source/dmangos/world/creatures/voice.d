/// A creature's lines at its pull, its kills and its death (`dmangos.scripting.voices`), spoken after its script has
/// answered the event. Mixed into `dmangos.world.creatures.ai.CreatureAI`.
module dmangos.world.creatures.voice;

/// See the module documentation.
mixin template CreatureVoice()
{
    import dmangos.scripting.voices : VoiceRule;

    private int boastWait;                // ms until it speaks of a kill again (a raid that falls at once is one line)
    private enum int betweenBoasts = 6000;

    /// Says its line for `event`, if its modules gave it one.
    private void speakAt(E)(const ref E event)
    {
        import dmangos.scripting.api : Died, EnteredCombat, KilledUnit;

        static if (is(E == EnteredCombat) || is(E == KilledUnit) || is(E == Died))
        {
            const rule = world_ is null ? null : scripts_.voice(me.spawn.entry);
            if (rule is null)
                return;
            static if (is(E == EnteredCombat))
            {
                if (inCombat_)
                    speakOneOf(*rule, rule.aggro);
            }
            else static if (is(E == Died))
                speakOneOf(*rule, rule.death);
            else if (event.victim.isPlayer && me.alive && boastWait <= 0)
            {
                boastWait = betweenBoasts;
                speakOneOf(*rule, rule.kill);
            }
        }
    }

    private void speakOneOf(const ref VoiceRule rule, const(int)[] lines)
    {
        enum float whisperRange = 100;

        if (!lines.length)
            return;
        const line = lines[lines.length == 1 ? 0 : hostRandom(cast(uint) lines.length)];
        hostSay(line, EntityRef.init);
        foreach (pair; rule.meanings)
            if (pair[0] == line)
            {
                EntityRef[40] players;
                foreach (player; players[0 .. hostPlayersNear(whisperRange, players[])])
                    hostSayBroadcast(hostSelf(), pair[1], player);
            }
    }
}
