/// Native quest-item spells of the Bloodspore Plains and the Magnamoth Caverns.
module dmangos.content.boreantundra_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint laurith = 25_381, blasterBeam = 51_912, shortening = 45_668, shortMagnataurCredit = 45_686;
    private enum uint magnataurMate = 25_432, magnataurCrusher = 25_434;
    private immutable uint[5] blasterBackfires = [45_674, 45_675, 45_678, 45_682, 45_684];
    private immutable uint[5] blasterEffects = [45_673, 45_672, 45_677, 45_681, 45_683];
    private enum Tag bloodsporeTest = tag!"borean.bloodspore_test";
    private enum Tag freedSoldier = tag!"borean.freed_soldier";
    private enum uint takenByScourge = 11_611, cocoon = 25_284, peon = 25_270, soldierLimit = 45_523;
    private immutable uint[3] soldiers = [25_414, 25_420, 25_421];

    @scriptedEvent("event_wrath_bloodspore_ruination")
    struct BloodsporeRuination
    {
        void on(ref EventContext event, const ref EventStarted e)
        {
            Location at;
            if (e.source.isPlayer && event.locationOf(e.source, at))
                if (const observer = event.creatureNear(laurith, at, 100))
                    event.signal(observer, bloodsporeTest);
        }
    }

    @creature("npc_wrath_bloodmage_laurith")
    struct BloodmageLaurith
    {
        enum Step : ubyte { observe, faceCamp }
        Schedule!Step sequence;
        EntityRef subject;
        float heading;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != bloodsporeTest || !e.from.isPlayer || subject)
                return;
            heading = me.location.orientation;
            subject = e.from;
            me.face(subject);
            sequence.after(Step.observe, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.observe)
            {
                me.sayText(24_992, subject);
                sequence.after(Step.faceCamp, 5.seconds);
            }
            else
            {
                me.faceAngle(heading);
                subject = EntityRef.init;
            }
        }
    }

    @spell("spell_wrath_borean_shortening_beam") @spellIds(blasterBeam)
    struct ShorteningBeam
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            // The beam lasts three seconds. Its four-second client period would never run its completion spell.
            if (e.effect == 0 && e.expired && e.caster.isPlayer)
                spell.castSpell(e.caster, shortening, e.target);
        }
    }

    @spell("spell_wrath_borean_shortening_blaster") @spellIds(shortening)
    struct ShorteningBlaster
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0 || !e.caster.isPlayer || !e.target
                    || (e.target.entry != magnataurMate && e.target.entry != magnataurCrusher))
                return;
            spell.consume();
            spell.castSpell(e.caster, blasterBackfires[spell.random(blasterBackfires.length)], e.caster);
            spell.castSpell(e.target, blasterEffects[spell.random(blasterEffects.length)], e.target);
        }
    }

    @creature("npc_wrath_borean_shortened_magnataur") @keepsDatabaseAi
    struct ShortenedMagnataurDied
    {
        EntityRef hunter;

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.after)
                return;
            hunter = EntityRef.init;
            if (!e.attacker.isPlayer)
                return;
            // The death handler runs after the corpse loses its auras.
            foreach (aura; blasterEffects)
                if (me.hasAura(me.self, aura))
                {
                    hunter = e.attacker;
                    return;
                }
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (hunter)
                me.castAs(hunter, shortMagnataurCredit, hunter, triggered: true);
            hunter = EntityRef.init;
        }
    }

    @creature("npc_wrath_borean_nerubar_victim") @keepsDatabaseAi
    struct NerubarVictim
    {
        EntityRef rescuer;

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!e.after)
                rescuer = e.attacker;
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            const player = rescuer.isPlayer ? rescuer : e.killer;
            if (!player.isPlayer)
                return;
            const eligible = me.questStatus(player, takenByScourge) == QuestProgress.incomplete;
            const moreSoldiers = me.auraStacks(player, soldierLimit) < 3;
            const freePeon = eligible && (!moreSoldiers || me.random(4) == 0);
            if (!freePeon && !moreSoldiers)
                return;
            const entry = freePeon ? peon : soldiers[me.random(soldiers.length)];
            if (const freed = me.summon(entry, me.location, freePeon ? 10_000 : 60_000))
            {
                if (freePeon)
                    me.killCredit(player, peon);
                else
                    me.castAs(player, soldierLimit, player, triggered: true);
                me.signal(freed, freedSoldier, cast(int)player.guid);
            }
        }
    }

    private enum uint soldierGone = 45_522;

    /// A freed soldier that falls or goes makes room for another.
    @spell("spell_wrath_borean_soldier_gone") @spellIds(soldierGone)
    struct SoldierGone
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (const soldiers = it.auraStacks(e.target, soldierLimit))
                it.setAuraStacks(e.target, soldierLimit, soldiers - 1);
        }
    }

    @creature("npc_wrath_borean_freed_warsong_captive") @keepsDatabaseAi
    struct FreedWarsongCaptive
    {
        EntityRef followed;

        void on(ref CreatureContext me, const ref Died e) { leave(me); }

        void on(ref CreatureContext me, const ref Unsummoned e) { leave(me); }

        private void leave(ref CreatureContext me)
        {
            if (followed)
                me.castAs(followed, soldierGone, followed, triggered: true);
            followed = EntityRef.init;
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != freedSoldier || e.from.entry != cocoon || !e.value)
                return;
            const player = EntityRef(cast(uint)e.value);
            if (me.self.entry == peon)
            {
                me.sayText(24_626 + me.random(5), player);
                Location away = me.location;
                away.x -= 19;
                me.moveNow(away, 1);
                return;
            }
            const greeting = me.self.entry == soldiers[0] ? 24_614u : me.self.entry == soldiers[1] ? 24_624u : 24_622u;
            me.sayText(greeting, player);
            me.follow(player, 4);
            followed = player;
        }
    }
}
