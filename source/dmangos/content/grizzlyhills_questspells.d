/// Grizzly Hills' quests: the mustangs handed over, Warlord Jin'arrak's two callings, and the road out of Silverbrook.
module dmangos.content.grizzlyhills_questspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// Mounting Up: the mustang's rider gets down (the spell gives the credit), and the mustang is led away.
    @spell("spell_wrath_hand_over_reins") @spellIds(49_285)
    struct HandOverReins
    {
        private enum uint rideMustang = 49_282;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 1 || !e.caster.isCreature)
                return;
            spell.consume();
            if (const rider = spell.passengerIn(e.caster, 0))
                spell.removeAura(rider, rideMustang);
            spell.despawn(e.caster, 500);
        }
    }

    /// The worgen that run beside Ducal's horse on the way out of Silverbrook.
    @spell("spell_wrath_escape_from_silverbrook") @spellIds(48_682)
    struct EscapeFromSilverbrook
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint summonWorgen = 48_681;

            spell.consume();
            spell.castSpell(e.caster, summonWorgen, e.caster);
        }
    }

    private enum uint jinarrak = 27_199, essence = 26_902, offering = 27_200;
    private enum Tag jinarrakCalled = tag!"grizzlyhills.jinarrak_called";
    private enum int withoutOffering = 1, withOffering = 2;

    /// The gong of Drakil'jin struck (See You on the Other Side), or the offering laid out (Jin'arrak's End): either
    /// calls Warlord Jin'arrak to his altar.
    @creature("npc_wrath_jinarrak_caller")
    struct JinarrakCaller
    {
        private enum uint placeOffering = 48_059;
        private static immutable Location altar = Location(4678.47, -4859.35, 35.48, 0);

        enum Step : ubyte { call }
        Schedule!Step schedule;
        private EntityRef warlord;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            const gong = me.self.entry == essence;
            warlord = me.summon(jinarrak, altar, gong ? 30_000 : 180_000);
            if (!gong)
                me.castSelf(placeOffering, triggered: true);
            schedule.after(Step.call, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (warlord)
                me.signal(warlord, jinarrakCalled, me.self.entry == essence ? withoutOffering : withOffering);
        }
    }

    @creature("npc_wrath_warlord_jinarrak")
    struct WarlordJinarrak
    {
        private enum uint gong = 47_730, rage = 47_744, feeds = 48_060, defeated = 48_194;
        private enum uint offeringTarget = 27_201, roar = 15, retching = 64;
        private enum uint noOffering = 26_098, worthy = 26_425, poisoned = 26_212;

        enum Step : ubyte { rage, kill, accept, feed, choke, sway, fall, credit }
        Schedule!Step schedule;

        void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != jinarrakCalled)
                return;
            me.emote(roar);
            if (e.value == withoutOffering)
            {
                me.castSelf(gong, triggered: true);
                schedule.after(Step.rage, 10.seconds);
                schedule.after(Step.kill, 20.seconds);
                return;
            }
            schedule.after(Step.accept, 1500.msecs);
            schedule.after(Step.feed, 2500.msecs);
            schedule.after(Step.choke, 9500.msecs);
            schedule.after(Step.sway, 12_500.msecs);
            schedule.after(Step.fall, 17_500.msecs);
            schedule.after(Step.credit, 19_500.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.rage:
                me.sayText(noOffering);
                foreach (player; witnesses(me))
                    me.castSpell(rage, player, triggered: true);
                break;
            case Step.kill:
                foreach (player; witnesses(me))
                    me.killCredit(player, essence);
                break;
            case Step.accept:
                me.sayText(worthy);
                break;
            case Step.feed:
                if (const food = me.creatureNearby(offeringTarget, 50))
                    me.castSpell(feeds, food);
                break;
            case Step.choke:
                me.sayText(poisoned);
                break;
            case Step.sway:
                me.emoteState(retching);
                break;
            case Step.fall:
                me.emoteState(0);
                me.standState(StandState.dead);
                break;
            case Step.credit:
                foreach (player; witnesses(me))
                    me.castSpell(defeated, player, triggered: true);
                me.despawn(10_000);
                break;
            }
        }

        private EntityRef[] witnesses(ref CreatureContext me) return
        {
            return seen[0 .. me.playersNear(20, seen[])];
        }

        private EntityRef[10] seen;
    }

    /// Jin'arrak's rage spent, his victim leaves its body behind and stands on the spirits' side.
    @spell("spell_wrath_rage_of_jinarrak") @spellIds(47_744)
    struct RageOfJinarrak
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            enum uint yourCorpse = 61_612, otherSide = 61_611;

            if (e.effect != 0)
                return;
            spell.castSpell(e.target, yourCorpse, e.target);
            spell.castSpell(e.target, otherSide, e.target);
        }
    }
}
