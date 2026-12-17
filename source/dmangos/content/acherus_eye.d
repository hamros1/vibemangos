/// The Eye of Acherus takes its owner to New Avalon and records the four scout objectives.
module dmangos.content.acherus_eye;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint scout = 12_641, eye = 28_511, controllingEye = 51_852;
    private enum uint siphon = 51_859, scan = 51_858, recall = 52_694, sendGhouls = 51_904;
    private enum uint flyingEye = 51_890, eyeVisual = 51_892, quickFlight = 51_923, ghoul = 28_528;
    private enum float surveyRange = 45;

    /// The survey is cast by the script, its landmark chosen.
    immutable SpellRule[] spellRules = [SpellRule(siphon, pulsesOnCreature: false)];

    private immutable uint[4] landmarks = [28_525, 28_543, 28_542, 28_544];
    private immutable Location[3] approach = [Location(2341.57, -5672.80, 538.39, 3.70),
        Location(1957.40, -5844.10, 273.87, 3.45), Location(1758.01, -5876.79, 166.87, 3.30)];

    @creature("npc_wrath_eye_of_acherus")
    struct EyeOfAcherus
    {
        enum Step : ubyte { launch, giveControl, survey }
        Schedule!Step sequence;
        EntityRef owner, scanning;
        Location scanFrom;
        bool ready;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            owner = me.owner;
            if (!owner.isPlayer)
                return;
            me.scriptedCharm(on: true);
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.flying(on: true);
            me.castSelf(eyeVisual, triggered: true);
            me.rooted(on: true);
            sequence.after(Step.launch, 7.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (ready || !e.point || e.point > approach.length)
                return;
            if (e.point < approach.length)
                me.moveNow(approach[e.point], e.point + 1);
            else
                sequence.after(Step.giveControl, 2500.msecs);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell != siphon || !ready || scanning || me.questStatus(owner, scout) != QuestProgress.incomplete)
                return;
            float distance = surveyRange;
            foreach (entry; landmarks)
                if (const place = me.creatureNearby(entry, distance))
                {
                    const separation = me.distanceTo(place);
                    if (separation < distance)
                    {
                        scanning = place;
                        distance = separation;
                    }
                }
            if (scanning)
            {
                scanFrom = me.location;
                sequence.after(Step.survey, 6.seconds);
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            scanning = EntityRef.init;
            sequence.cancel(Step.survey);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.launch:
                me.sayText(28_507, owner);
                me.rooted(on: false);
                me.castSelf(quickFlight, triggered: true);
                me.moveNow(approach[0], 1);
                break;
            case Step.giveControl:
                ready = true;
                me.removeAura(me.self, quickFlight);
                me.castSelf(flyingEye, triggered: true);
                me.sayText(28_465, owner);
                break;
            case Step.survey:
                const at = me.location;
                if (scanning && me.distanceTo(scanning) <= surveyRange
                        && (at.x - scanFrom.x) ^^ 2 + (at.y - scanFrom.y) ^^ 2 + (at.z - scanFrom.z) ^^ 2 < 4)
                    me.castSpell(scan, scanning, triggered: true);
                scanning = EntityRef.init;
                break;
            }
        }
    }

    @spell("spell_wrath_acherus_eye_survey") @spellIds(scan)
    struct SurveyLandmark
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0 || e.caster.entry != eye)
                return;
            foreach (entry; landmarks)
                if (entry == e.target.entry)
                {
                    if (const player = spell.ownerOf(e.caster))
                        spell.killCredit(player, entry);
                    spell.consume();
                    return;
                }
        }
    }

    @spell("spell_wrath_acherus_eye_recall") @spellIds(recall)
    struct RecallEye
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect == 0 && e.caster.entry == eye)
                if (const player = spell.ownerOf(e.caster))
                {
                    spell.consume();
                    spell.removeAura(player, controllingEye);
                }
        }
    }

    @spell("spell_wrath_acherus_eye_ghouls") @spellIds(sendGhouls)
    struct SowDistraction
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0 || !e.aimed || e.caster.entry != eye)
                return;
            spell.consume();
            import std.math : cos, sin;

            foreach (n; 0 .. 15)
            {
                Location at = e.aim;
                const angle = n * (6.2831853f / 15);
                at.x += 8 * cos(angle);
                at.y += 8 * sin(angle);
                spell.summon(ghoul, at, 12_000);
            }
        }
    }
}
