/**
 * Raelorasz's quests on Coldarra: Drake Hunt, whose hatchling is harpooned, calmed and led to him, and Springing the
 * Trap, in which Keristrasza calls Malygos to the corpse of his consort. Timing and lines as TrinityCore has them.
 */
module dmangos.content.boreantundra_coldarra;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_questspells : checkTarget;

    // -------------------------------------------------------------------
    // Drake Hunt
    // -------------------------------------------------------------------

    private enum uint harpoon = 46_607, dragonblood = 46_620, captureTrigger = 46_673, subdued = 46_675;
    private enum uint leading = 46_691, ropeBeam = 46_674, vomiting = 46_678, stripAuras = 46_693, turnIn = 46_696;
    private enum uint completionPing = 46_702, hatchling = 26_127, huntCredit = 26_175;
    private enum int handedOver = 1;

    @spell("spell_wrath_drake_harpoon") @spellIds(harpoon)
    struct DrakeHarpoon
    {
        void on(ref SpellContext it, const ref CastChecked e) { checkTarget(it, e); }

        void on(ref SpellContext it, const ref AuraApplied e) { it.castSpell(e.caster, dragonblood, e.target); }
    }

    /// The dragon's blood has worked its ten seconds: the hatchling is tame.
    @spell("spell_wrath_red_dragonblood") @spellIds(dragonblood)
    struct RedDragonblood
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.expired && it.health(e.target))
                it.castSpell(e.caster, captureTrigger, e.target);
        }
    }

    /// On the player who leads a hatchling (the caster). Brought to the Transitus Shield it is handed over; after three
    /// minutes, or at the player's death, it flies off.
    @spell("spell_wrath_drake_hatchling_subdued") @spellIds(leading)
    struct HatchlingLed
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.value == handedOver)
                it.castSpell(e.target, turnIn, e.caster);
            else
                it.despawn(e.caster);
        }
    }

    @spell("spell_wrath_drake_strip_auras") @spellIds(stripAuras)
    struct DrakeStripAuras
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            it.setAuraValue(e.target, leading, handedOver);
            it.removeAura(e.target, leading);
            it.removeAura(e.target, ropeBeam);
        }
    }

    @areaTrigger("at_wrath_transitus_shield")
    struct TransitusShield
    {
        void on(ref AreaTriggerContext here, const ref TriggerEntered e)
        {
            if (!here.hasAura(e.player, leading))
                return;
            here.killCredit(e.player, huntCredit);
            here.castSpell(e.player, stripAuras, e.player);
        }
    }

    @creature("npc_wrath_nexus_drake_hatchling")
    struct NexusDrakeHatchling
    {
        enum uint intangiblePresence = 36_513, netherbreath = 36_631, immolation = 46_703, raelorasz = 26_117;
        static immutable Location beforeRaelorasz = Location(3571.31, 6651.11, 196.266);
        enum Step : ubyte { presence, breath, arrived, fall }
        Schedule!Step steps;
        EntityRef hunter;

        void on(ref CreatureContext me, const ref Spawned e) { hunter = EntityRef.init; }

        void on(ref CreatureContext me, const ref Reset e) { endFight(); }

        private void endFight()
        {
            steps.cancel(Step.presence);
            steps.cancel(Step.breath);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.presence, 15.seconds, 30.seconds);
            steps.every(Step.breath, 8.seconds, 20.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.presence:
                me.castSelf(intangiblePresence);
                break;
            case Step.breath:
                me.castSelf(netherbreath);
                break;
            case Step.arrived:
                if (const red = me.creatureNearby(raelorasz, 100))
                    me.castSpell(completionPing, red, triggered: true);
                break;
            case Step.fall:
                me.standState(StandState.dead);
                break;
            }
        }

        /// Handed over: it flies before Raelorasz, whose flame puts it down.
        private void handedIn(ref CreatureContext me, uint spell)
        {
            if (spell == turnIn)
            {
                me.follow(EntityRef.init);
                me.moveNow(beforeRaelorasz, 1);
                steps.after(Step.arrived, 2.seconds);
                return;
            }
            me.castSelf(immolation, triggered: true);
            me.emote(34);
            steps.after(Step.fall, 2.seconds);
            me.despawn(12_000);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == turnIn || e.spell == Raelorasz.fireball)
                handedIn(me, e.spell);
            if (e.spell != captureTrigger || !e.caster.isPlayer || hunter)
                return;
            hunter = e.caster;
            endFight();
            me.reactState(Reaction.passive);
            me.evade();
            me.setFaction(Faction.friendly);
            me.follow(hunter, 4);
            me.removeAura(me.self, harpoon);
            me.castSelf(subdued, triggered: true);
            me.castSelf(vomiting, triggered: true);
            me.castSpell(leading, hunter, triggered: true);
            me.castSpell(ropeBeam, hunter, triggered: true);
        }
    }

    /// Raelorasz puts the hatchling before him to sleep and looks it over.
    @creature("npc_wrath_raelorasz")
    struct Raelorasz
    {
        enum uint fireball = 46_704;
        static immutable uint[2][2] lines = [[25_323, 25_324], [25_325, 25_326]]; // at the spell, and kneeling
        enum Step : ubyte { kneel, rise }
        Schedule!Step steps;
        ubyte picked;

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != completionPing)
                return;
            picked = cast(ubyte) me.random(lines.length);
            me.sayText(lines[picked][0]);
            me.castSelf(fireball);
            steps.after(Step.kneel, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.standState(step == Step.kneel ? StandState.kneel : StandState.stand);
            if (step == Step.rise)
                return;
            me.sayText(lines[picked][1]);
            steps.after(Step.rise, 5.seconds);
        }
    }

    // -------------------------------------------------------------------
    // Springing the Trap
    // -------------------------------------------------------------------

    private enum uint springingTheTrap = 11_969, spark = 62_272, signalFire = 194_151;
    private enum uint keristrasza = 26_237, saragosa = 26_299, malygos = 29_655;
    private enum Tag springTrap = tag!"coldarra.spring_trap", burnCorpse = tag!"coldarra.burn_corpse";
    private enum Tag answer = tag!"coldarra.malygos_answers";

    @creature("npc_wrath_signal_fire")
    struct SignalFire
    {
        enum Step : ubyte { out_ }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != spark || !e.caster.isPlayer || steps.pending(Step.out_))
                return;
            steps.after(Step.out_, 70.seconds);
            if (const fire = me.objectNearby(signalFire, 5))
                me.useObject(fire);
            if (const dragon = me.summon(keristrasza, Location(4098.67, 7064.29, 198.77), 180_000))
                me.signal(dragon, springTrap, cast(int) e.caster.guid);
        }

        void on(ref CreatureContext me, Step step) {}
    }

    @creature("npc_wrath_keristrasza_trap")
    struct TrapKeristrasza
    {
        enum uint path = 100_209_897, saragosaLife = 60_000;
        enum uint dragonsBreath = 45_852, showMalygos = 46_853, flightHome = 46_813;
        enum uint stayClose = 25_474, malygosCry = 25_475, come = 25_477, remains = 25_478, seeTheFruits = 25_479;
        enum Step : ubyte { turn, cry, call, breathe, burn, mock, reveal, sendOff, flight, answer }
        Schedule!Step steps;
        EntityRef ally;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != springTrap || !e.value)
                return;
            ally = EntityRef(cast(uint) e.value);
            me.walkTablePath(path);
        }

        /// The path waits at its fourth point while she speaks, and ends at the cliff.
        void on(ref CreatureContext me, const ref WaypointReached e)
        {
            if (e.path != path || !ally)
                return;
            if (e.point == 4)
                steps.after(Step.turn, 3.seconds);
            else if (e.point == 6)
            {
                me.follow(EntityRef.init);
                me.summon(saragosa, Location(4032.4, 7086.21, 166.685, 4.32842), saragosaLife);
                steps.after(Step.call, 5.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.turn:
                me.face(ally);
                me.sayText(stayClose, ally);
                steps.after(Step.cry, 8.seconds);
                break;
            case Step.cry:
                me.sayText(malygosCry);
                break;
            case Step.call:
                me.sayText(come);
                steps.after(Step.breathe, 4.seconds);
                break;
            case Step.breathe:
                me.castSelf(dragonsBreath);
                steps.after(Step.burn, 3500.msecs);
                break;
            case Step.burn:
                if (const corpse = me.creatureNearby(saragosa, 20))
                    me.signal(corpse, burnCorpse);
                steps.after(Step.mock, 2.seconds);
                break;
            case Step.mock:
                me.sayText(remains);
                steps.after(Step.reveal, 10.seconds);
                break;
            case Step.reveal:
                me.castSelf(showMalygos);
                steps.after(Step.sendOff, 5.seconds);
                break;
            case Step.sendOff:
                me.face(ally);
                me.sayText(seeTheFruits, ally);
                me.groupKillCredit(ally, keristrasza);
                steps.after(Step.flight, 4.seconds);
                break;
            case Step.flight:
                me.castSpell(flightHome, ally, triggered: true);
                steps.after(Step.answer, 1.seconds);
                break;
            case Step.answer:
                if (const lord = me.creatureNearby(malygos, 150))
                    me.signal(lord, .answer);
                me.despawn();
                break;
            }
        }
    }

    @creature("npc_wrath_corpse_of_saragosa")
    struct CorpseOfSaragosa
    {
        enum uint burning = 42_726;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == burnCorpse)
                me.castSelf(burning, triggered: true);
        }
    }

    @creature("npc_wrath_coldarra_malygos")
    struct ColdarraMalygos
    {
        enum uint whatBecameOfYou = 25_480;
        enum Step : ubyte { speak }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == answer)
                steps.after(Step.speak, 4.seconds);
        }

        void on(ref CreatureContext me, Step step) { me.sayText(whatBecameOfYou); }
    }
}
