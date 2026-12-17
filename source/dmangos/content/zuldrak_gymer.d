/// The Storm King's Vengeance (Zul'Drak): Gymer, the giant his player rides, snatches the Scourge up and throws them.
module dmangos.content.zuldrak_gymer;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum ubyte shoulder = 0, hand = 1; // his seats: the player's, his catch's
    private enum uint stormCloud = 29_939;
    private enum uint explosion = 55_569; // its one tick, a second after it is set, is 55571's blast

    @creature("npc_wrath_gymer")
    struct Gymer
    {
        private enum uint stormsFury = 55_461, whereabouts = 30_511, farewell = 30_510;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.scriptedCharm(on: true);
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (e.seat != shoulder)
                return;
            if (e.boarded)
            {
                me.whisperText(whereabouts, e.player);
                me.castSelf(stormsFury, triggered: true);
                return;
            }
            me.sayText(farewell);
            me.despawn(5000);
        }
    }

    /// Gymer's Grab: one of the Scourge is in his hand, held still (a Storm Cloud climbs up by itself:
    /// `npc_wrath_storm_cloud`). One at a time.
    @spell("spell_wrath_gymers_grab") @spellIds(55_516)
    struct GymersGrab
    {
        private enum uint grabbed = 55_424;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            if (!e.target.isCreature || e.target.entry == stormCloud)
                return;
            if (spell.boardVehicle(e.target, e.caster, hand) == ActionResult.ok)
                spell.castSpell(e.target, grabbed, e.target);
        }
    }

    /// Gymer's Throw: what he holds flies ahead of him, and blows up as it lands.
    @spell("spell_wrath_gymers_throw") @spellIds(55_421)
    struct GymersThrow
    {
        // So far, so fast: an estimate, to land as the explosion comes (the client's data has no distance, and
        // TrinityCore lets the catch drop where he stands).
        private enum float yards = 30, speed = 30;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            import std.math : cos, sin;

            spell.consume();
            const missile = spell.passengerIn(e.caster, hand);
            if (!missile)
                return;
            Location at = spell.location(e.caster);
            at.x += yards * cos(at.orientation);
            at.y += yards * sin(at.orientation);
            if (spell.leapFromVehicle(missile, at, speed) == ActionResult.ok)
                spell.castSpell(e.caster, explosion, missile);
        }
    }

    /// Vargul Explosion (55571's numbers): Gymer's blow on the Vargul around his missile, and on it, so the kills are
    /// his rider's.
    @spell("spell_wrath_vargul_explosion") @spellIds(explosion)
    struct VargulExplosion
    {
        private enum uint blastKit = 11_234, blast = 21_875;
        private enum float radius = 50;
        private static immutable uint[10] kinds = [29_887, 29_889, 29_890, 29_891, 29_892, 29_893, 29_894, 29_897,
            29_934, 29_935];

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            spell.consume();
            EntityRef[40] caught;

            spell.playVisual(e.target, blastKit);
            foreach (kind; kinds)
                foreach (one; caught[0 .. spell.creaturesNearby(e.target, kind, radius, caught[])])
                    if (one != e.target)
                        spell.damage(one, blast);
            spell.damage(e.target, blast);
        }
    }
}
