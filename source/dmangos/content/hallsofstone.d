/// Brann's escort, the Tribunal of Ages, and the doors through the Halls of Stone.
module dmangos.content.hallsofstone;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featLost, Feats;

    private enum uint krystallus = 27_977, maiden = 27_975, sjonnir = 27_978, brann = 28_070;
    private enum uint protector = 27_983, stormcaller = 27_984, custodian = 27_985;
    private enum uint maidenDoor = 191_292, brannDoor = 191_295, forgeDoor = 191_296;
    private enum uint console = 193_907, diskFloor = 191_527, darkMatter = 28_237, searingGaze = 28_265;
    private enum uint[2] caches = [190_586, 193_996];
    private enum uint[3] faceGos = [191_671, 191_670, 191_669];
    private enum uint[3] speakers = [30_898, 30_897, 30_899];
    private enum uint[3] faceSpells = [50_988, 51_012, 51_136];
    private enum uint[13] attacks = [0, 0, 0, 1, 0, 1, 0, 1, 0, 2, 0, 1, 2];
    private enum Tag escort = tag!"halls_of_stone.escort", arrived = tag!"halls_of_stone.brann_arrived";
    private enum Tag activate = tag!"halls_of_stone.activate_tribunal",
        grantCredit = tag!"halls_of_stone.tribunal_credit";
    private enum Tag tribunalState = tag!"halls_of_stone.tribunal_state", round = tag!"halls_of_stone.tribunal_wave";
    private immutable Location brannStart = Location(1077.41, 474.16, 207.80, 3.1);
    private immutable Location controlDesk = Location(894.83, 330.10, 203.71, 2.4);
    private immutable Location rewards = Location(880.40, 345.16, 203.71, 0);
    private immutable Location[3] chambers = [Location(1031.0, 455.9, 209.17, 0),
        Location(960.75, 382.94, 208.37, 0), controlDesk];
    private immutable Location[2] approaches = [Location(946.99, 397.02, 208.37, 0),
        Location(960.75, 382.94, 208.37, 0)];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(krystallus, aggro: [29_556], kill: [29_558], death: [29_560]),
        VoiceRule(maiden, aggro: [29_563], kill: [29_564, 29_566, 29_567, 29_568], death: [29_574]),
        VoiceRule(sjonnir, aggro: [29_582], kill: [29_584, 29_585, 29_583], death: [29_586]),
        VoiceRule(brann, death: [30_522]),
    ];

    /// Which of Brann's talks with the three faces plays: one as each of them wakes or worsens, and the archive's.
    private enum Tag converse = tag!"halls_of_stone.converse";
    private enum Talk : ubyte { opening, marnak, abedneum, closing, archive }

    private enum Tribunal : ubyte { waiting, escorting, ready, defending, decoded }

    immutable SpellRule[] spellRules = [SpellRule(51_136, pulsesOnCreature: true)];

    private enum uint tribunalCredit = 59_046; // (not in the client's Spell.dbc: the achievements name it)
    private enum uint brannSpankin = 7590; // the criterion: Brann unharmed

    @instance("wrath_halls_of_stone")
    struct Stone
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        enum Step : ubyte { wave, faces, watch }
        ubyte defeated;
        @transient Tribunal stage;
        @transient ubyte path, wave;
        @transient EntityRef guide, forgeMaster, control, floor, maidenGate, brannGate, forgeGate;
        @transient EntityRef begunBy;
        @transient EntityRef[3] heads, voices;
        @transient EntityRef[] foes;
        @transient Schedule!Step sequence;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (defeated & 4)
                stage = Tribunal.decoded;
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == brann)
                guide = e.creature;
            else if (e.creature.entry == sjonnir)
            {
                forgeMaster = e.creature;
                copy.unitFlags(forgeMaster, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: !(defeated & 4));
            }
            else
                foreach (i, face; speakers)
                    if (face == e.creature.entry && !voices[i])
                        voices[i] = e.creature;
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case maidenDoor: maidenGate = e.object; break;
            case brannDoor: brannGate = e.object; break;
            case forgeDoor: forgeGate = e.object; break;
            case console: control = e.object; break;
            case diskFloor: floor = e.object; break;
            case caches[0], caches[1]:
                if (!(defeated & 4))
                    copy.despawnObject(e.object);
                return;
            default:
                foreach (i, entry; faceGos)
                    if (e.object.entry == entry)
                        heads[i] = e.object;
                break;
            }
            refreshDoors(copy);
        }

        private void refreshDoors(ref InstanceContext copy)
        {
            if (maidenGate)
                copy.door(maidenGate, (defeated & 2) != 0);
            if (brannGate)
                copy.door(brannGate, stage != Tribunal.waiting);
            if (forgeGate)
                copy.door(forgeGate, (defeated & 4) != 0);
            if (floor)
                copy.door(floor, stage == Tribunal.decoded);
            if (control)
            {
                copy.objectFlags(control, ObjectFlag.noInteract);
            }
            foreach (i, head; heads)
                if (head)
                    copy.door(head, stage == Tribunal.defending && i < activeFaces());
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id == escort && e.from == guide && stage == Tribunal.waiting)
            {
                begunBy = EntityRef(cast(uint)e.value);
                stage = Tribunal.escorting;
                copy.sayText(guide, 30_561); // "Time to get some answers! Let's get this show on the road!"
                path = 0;
                copy.keepLoaded(guide, on: true);
                copy.moveTo(guide, chambers[0], 1);
                refreshDoors(copy);
                sequence.every(Step.watch, 5.seconds);
            }
            else if (e.id == arrived && e.from == guide && stage == Tribunal.escorting && e.value == path + 1)
            {
                if (++path < chambers.length)
                    copy.moveTo(guide, chambers[path], path + 1);
                else
                {
                    stage = Tribunal.ready;
                    copy.sayText(guide, 30_523); // "Take a moment and relish this with me. ..."
                    refreshDoors(copy);
                }
            }
            else if (e.id == activate && e.from == guide && stage == Tribunal.ready)
            {
                stage = Tribunal.defending;
                feats.hold(brannSpankin);
                copy.signal(guide, converse, Talk.opening);
                if (control)
                    copy.door(control, open: true);
                refreshDoors(copy);
                sequence.after(Step.wave, 5.seconds);
                sequence.every(Step.faces, 5.seconds);
            }
        }

        private uint activeFaces()
        {
            return wave < 4 ? 1 : wave < 8 ? 2 : 3;
        }

        private void patrol(ref InstanceContext copy)
        {
            if (wave >= attacks.length)
            {
                openArchive(copy);
                return;
            }
            if (wave == 4 || wave == 8 || wave == 11)
                copy.signal(guide, converse, wave == 4 ? Talk.marnak : wave == 8 ? Talk.abedneum : Talk.closing);
            const group = attacks[wave];
            const at = approaches[wave++ % approaches.length];
            refreshDoors(copy);
            if (group == 0)
            {
                foreach (index; 0 .. (copy.difficulty ? 3 : 2))
                {
                    Location pos = at;
                    pos.y += index * 2;
                    if (const foe = copy.summon(protector, pos, 0, guide))
                        foes ~= foe;
                }
            }
            const unit = group == 2 ? custodian : stormcaller;
            foreach (index; 0 .. (group == 1 ? 2 : 1))
            {
                Location pos = at;
                pos.x += 3 * index;
                if (const foe = copy.summon(unit, pos, 0, guide))
                    foes ~= foe;
            }
            if (!foes.length)
                sequence.after(Step.wave, 5.seconds);
        }

        private void activateFaces(ref InstanceContext copy)
        {
            EntityRef[5] players;
            const count = copy.players(players[]);
            if (!count)
                return;
            const target = players[copy.random(cast(uint)count)];
            foreach (i; 0 .. activeFaces())
                if (voices[i])
                {
                    Location at;
                    if (!copy.locationOf(target, at))
                        continue;
                    switch (i)
                    {
                    case 0: copy.castSpell(voices[i], faceSpells[i]); break;
                    case 1, 2:
                        if (const focus = copy.summon(i == 1 ? darkMatter : searingGaze, at, 4000))
                            copy.castSpell(focus, faceSpells[i]);
                        break;
                    default: break;
                    }
                }
        }

        private void openArchive(ref InstanceContext copy)
        {
            stage = Tribunal.decoded;
            defeated |= 4;
            sequence.clear();
            refreshDoors(copy);
            copy.completeEncounter(2);
            copy.creditSpell(tribunalCredit, guide);
            copy.bindPlayers();
            copy.loadCell(rewards);
            copy.respawnObject(caches[copy.difficulty & 1], 604_800);
            copy.signal(guide, converse, Talk.archive);
            copy.signal(guide, grantCredit, cast(int)begunBy.guid);
            copy.keepLoaded(guide, on: false);
            if (forgeMaster)
                copy.unitFlags(forgeMaster, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        }

        private void reset(ref InstanceContext copy)
        {
            sequence.clear();
            foreach (foe; foes)
                copy.despawn(foe);
            foes = null;
            stage = Tribunal.waiting;
            wave = path = 0;
            if (guide)
            {
                copy.despawn(guide);
                guide = copy.summon(brann, brannStart);
            }
            refreshDoors(copy);
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.wave: patrol(copy); break;
            case Step.faces: activateFaces(copy); break;
            case Step.watch:
                if (!copy.alive(guide) || !copy.anyPlayer())
                    reset(copy);
                break;
            }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            switch (e.creature.entry)
            {
            case krystallus: defeated |= 1; copy.completeEncounter(0); break;
            case maiden: defeated |= 2; copy.completeEncounter(1); refreshDoors(copy); break;
            case sjonnir: defeated |= 8; copy.completeEncounter(3); break;
            case brann:
                if (stage != Tribunal.decoded)
                    reset(copy);
                break;
            default:
                foreach (i, foe; foes)
                    if (foe == e.creature)
                    {
                        foes[i] = foes[$ - 1];
                        foes.length--;
                        if (!foes.length)
                            sequence.after(Step.wave, 5.seconds);
                        break;
                    }
                break;
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == tribunalState)
                copy.answer(stage);
            else if (e.id == round)
                copy.answer(wave);
        }
    }

    @creature("npc_wrath_halls_of_stone_brann")
    struct Brann
    {
        private enum uint kaddrak = speakers[0], marnak = speakers[1], abedneum = speakers[2];
        static immutable Beat[] opening = [
            { at: 0, text: 30_552 },                   // "Now keep an eye out! I'll have this licked in two shakes ..."
            { at: 8500, text: 29_561, by: abedneum },  // "Warning: life form pattern not recognized. ..."
            { at: 17_000, text: 30_553 },              // "Oh, that doesn't sound good. ..."
            { at: 23_500, text: 29_575, by: kaddrak }, // "Security breach in progress. ..."
            { at: 36_000, text: 30_554 },              // "Ah, you want to play hardball, eh? ..."
        ];
        static immutable Beat[] marnakWakes = [
            { at: 0, text: 30_555 },                   // "Couple more minutes and I'll--"
            { at: 6000, text: 29_576, by: marnak },    // "Threat index threshold exceeded. ..."
            { at: 26_000, text: 30_556 },              // "Heightened? What's the good news?"
        ];
        static immutable Beat[] abedneumWakes = [
            { at: 0, text: 30_557 },                   // "So that was the problem? Now I'm makin' progress..."
            { at: 10_000, text: 29_577, by: abedneum }, // "Critical threat index. Void analysis diverted. ..."
            { at: 25_000, text: 30_558 },              // "Hang on! Nobody's gonna' be sanitized ..."
        ];
        static immutable Beat[] closing = [
            { at: 0, text: 30_559 },                   // "Ha! The old magic fingers finally won through! ..."
            { at: 10_000, text: 29_579, by: abedneum }, // "Alert: security fail-safes deactivated. ..."
            { at: 20_000, text: 30_560 },              // "Purge? No no no no no.. where did I-- Aha, ..."
        ];
        static immutable Beat[] archive = [
            { at: 0, text: 29_580, by: abedneum },     // "System online. Life form pattern recognized. ..."
            { at: 10_000, text: 30_565 },              // "Query? What do you think I'm here for, tea and biscuits? ..."
            { at: 16_500, text: 30_566 },              // "Tell me how the dwarves came to be, ..."
            { at: 22_000, text: 30_611, by: abedneum }, // "Accessing prehistoric data... retrieved. ..."
            { at: 30_500, text: 30_567 },              // "Right, right... I know the earthen were made from stone ..."
            { at: 42_000, text: 30_612, by: abedneum }, // "Accessing... In the early stages of its development ..."
            { at: 53_500, text: 30_568 },              // "Necrowhatinthe-- Speak bloody Common, will ye?"
            { at: 58_000, text: 30_613, by: abedneum }, // "Designation: Old Gods. ..."
            { at: 80_500, text: 30_577 },              // "Old Gods, huh? So they zapped the earthen ..."
            { at: 88_000, text: 30_603, by: kaddrak }, // "Accessing... Creators arrived to extirpate ..."
            { at: 106_500, text: 30_578 },             // "If they killed the Old Gods, ..."
            { at: 112_000, text: 30_604, by: kaddrak }, // "Correct. Creators neutralized parasitic threat ..."
            { at: 132_500, text: 30_579 },             // "What protectors?"
            { at: 135_000, text: 30_605, by: kaddrak }, // "Designations: Aesir and Vanir. ..."
            { at: 154_500, text: 30_580 },             // "Aesir and Vanir... Okay, so the Forge o' Wills ..."
            { at: 165_000, text: 30_606, by: marnak }, // "Additional background is relevant to your query: ..."
            { at: 171_500, text: 30_581 },             // "Hold everything! The Aesir and Vanir went to war? ..."
            { at: 178_000, text: 30_607, by: marnak }, // "Unknown. Data suggests that impetus ..."
            { at: 203_500, text: 30_582 },             // "This "Loken" sounds like a nasty character. ..."
            { at: 227_000, text: 30_608, by: marnak }, // "Essentially that is correct."
            { at: 230_500, text: 30_583 },             // "Well, now... that's a lot to digest. ..."
            { at: 239_000, text: 30_614, by: abedneum }, // "Acknowledged, Branbronzan. Session terminated."
        ];
        Sequence!(opening, "opening") first;
        Sequence!(marnakWakes, "marnak") second;
        Sequence!(abedneumWakes, "abedneum") third;
        Sequence!(closing, "closing") fourth;
        Sequence!(archive, "archive") last;

        /// The fight may outrun a talk: the next one takes its place.
        private void converseOn(int talk)
        {
            first.stop();
            second.stop();
            third.stop();
            fourth.stop();
            last.stop();
            switch (talk)
            {
            case Talk.opening: first.start(); break;
            case Talk.marnak: second.start(); break;
            case Talk.abedneum: third.start(); break;
            case Talk.closing: fourth.start(); break;
            case Talk.archive: last.start(); break;
            default: break;
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (e.amount)
                me.signalDungeon(featLost, brannSpankin);
            if (e.after && e.crossed(30))
                me.sayText(28_121); // "I'm all kinds of busted up... might not... make it."
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu menu;
            const stage = me.askDungeon(tribunalState);
            uint text = 13_100;
            if (stage == Tribunal.waiting)
                menu.add(GossipIcon.chat, "Brann, it would be our honor.", 1);
            else if (stage == Tribunal.ready)
            {
                text = 13_101;
                menu.add(GossipIcon.chat, "We are ready to start the Tribunal.", 2);
            }
            me.sendGossip(e.player, text, menu);
        }
        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == 1)
                me.signalDungeon(escort, cast(int)e.player.guid);
            else if (e.action == 2)
                me.signalDungeon(activate);
        }
        void on(ref CreatureContext me, const ref MovementDone e) { me.signalDungeon(arrived, cast(int)e.point); }
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == grantCredit)
                me.groupQuestEvent(EntityRef(cast(uint)e.value), 13_207);
            else if (e.id == converse)
                converseOn(e.value);
        }
    }

}
