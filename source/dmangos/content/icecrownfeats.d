/// Icecrown Citadel's achievements: what their conditions ask, and the credit spells of the fights that end without
/// a death.
module dmangos.content.icecrownfeats;

import dmangos.clientversion : isWotlk;
import dmangos.content.raidfeats;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.icecrown : deathwhisperState, marrowgarState, saurfangState;
    import dmangos.content.icecrownbloodqueen : bloodQueenState;
    import dmangos.content.icecrowncouncil : councilState, orbWhispererFailed;
    import dmangos.content.icecrowndreamwalker : dreamwalkerState;
    import dmangos.content.icecrownplagueworks : festergutState, putricideState, rotfaceState;
    import dmangos.content.icecrownsindragosa : sindragosaState;
    import dmangos.content.icecrownlichking : lichKingState;

    /// What spoils an achievement, or earns it.
    package(dmangos.content) enum CitadelFeat : ubyte
    {
        impaledLong, boarded, oozeBurst, inoculated, missedPortal, buffeted, spiritBurst, regurgitated, greatPlague,
        heavyCouncilHit,
        // These are told of, not kept.
        championMarked, fullHouse,
    }

    /// Blood-Queen Lana'thel to the copy: the player of guid `value` became a vampire.
    package(dmangos.content) enum Tag vampireMade = tag!"icecrown.vampire_made";
    package(dmangos.content) enum uint gunshipCredit = 72_959;
    private enum uint saurfangCredit = 72_928, dreamwalkerCredit = 72_706, houseCredit = 72_827;

    package struct CitadelFeats
    {
        private FeatMarks marks;
        private ubyte championMarks;
        private EntityRef[] vampires;

        void signaled(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == featMark)
            {
                if (e.value == CitadelFeat.championMarked)
                    ++championMarks;
                else if (e.value == CitadelFeat.fullHouse)
                    copy.creditSpell(houseCredit, e.from);
                else
                    marks.mark(e.value);
            }
            else if (e.id == vampireMade)
                vampires ~= EntityRef(cast(uint) e.value);
            else if (e.id == orbWhispererFailed)
                marks.mark(CitadelFeat.heavyCouncilHit);
            else if (e.value == EncounterState.inProgress)
                pulled(e.id);
            else if (e.value == EncounterState.done)
            {
                if (e.id == saurfangState)
                    copy.creditSpell(saurfangCredit, e.from);
                else if (e.id == dreamwalkerState)
                    copy.creditSpell(dreamwalkerCredit, e.from);
            }
        }

        /// The boss of `state` is pulled: what was marked of its last fight goes.
        private void pulled(uint state)
        {
            with (CitadelFeat)
                switch (state)
                {
                case marrowgarState.id: marks.clear(impaledLong); break;
                case saurfangState.id: championMarks = 0; break;
                case rotfaceState.id: marks.clear(oozeBurst); break;
                case festergutState.id: marks.clear(inoculated); break;
                case putricideState.id: marks.clear(regurgitated); break;
                case councilState.id: marks.clear(heavyCouncilHit); break;
                case bloodQueenState.id: vampires = null; break;
                case dreamwalkerState.id: marks.clear(missedPortal); break;
                case sindragosaState.id: marks.clear(buffeted); break;
                case lichKingState.id: marks.clear(spiritBurst, greatPlague); break;
                default: break;
                }
        }

        void boardedTooOften() { marks.mark(CitadelFeat.boarded); }

        /// Whether criterion `e.id`'s condition holds (each achievement's ids: 10 and 25 players, normal and heroic).
        void judge(ref InstanceContext copy, const ref InstanceCondition e)
        {
            import std.algorithm.searching : canFind;

            with (CitadelFeat)
                switch (e.id)
                {
                case 12_775, 13_393, 12_962, 13_394: copy.answer(!marks.marked(impaledLong)); break;
                case 12_777, 13_079, 13_080, 13_081: copy.answer(!marks.marked(boarded)); break;
                case 12_778, 13_035, 13_036, 13_037: copy.answer(championMarks < 3); break;
                case 12_984, 12_985, 12_966, 12_983: copy.answer(!marks.marked(oozeBurst)); break;
                case 12_977, 12_986, 12_967, 12_982: copy.answer(!marks.marked(inoculated)); break;
                case 12_978, 12_979, 12_971, 12_980: copy.answer(!marks.marked(missedPortal)); break;
                case 12_822, 12_996, 12_972, 12_989: copy.answer(!marks.marked(buffeted)); break;
                case 12_823, 13_163, 13_243, 13_164: copy.answer(!marks.marked(spiritBurst)); break;
                case 12_987, 12_988, 12_968, 12_981: copy.answer(!marks.marked(regurgitated)); break;
                case 12_969, 13_032, 13_033, 13_034: copy.answer(!marks.marked(heavyCouncilHit)); break;
                case 13_246, 13_247, 13_244, 13_245: copy.answer(marks.marked(greatPlague)); break;
                case 12_780, 13_012: copy.answer(!vampires.canFind(e.player)); break;
                case 13_011, 13_013: copy.answer(vampires.canFind(e.player)); break;
                default: break;
                }
        }
    }

    /// Inoculated three times over (Flu Shot Shortage); Regurgitated Ooze used (Nausea, Heartburn, Indigestion...).
    @spell("spell_icecrown_feat_auras")
    @spellIds(69_291, 72_101, 72_102, 72_103, 70_539, 72_457, 72_875, 72_876)
    struct FeatAuras
    {
        void on(ref SpellContext s, const ref AuraStacked e)
        {
            if (e.stacks >= 3 && e.target.isPlayer)
                s.signalDungeon(e.target, featMark, CitadelFeat.inoculated);
        }

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (!e.target.isPlayer)
                s.signalDungeon(e.target, featMark, CitadelFeat.regurgitated);
        }
    }
}
