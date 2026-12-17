/// The expedition's faction-specific entrance staff and its victory procession.
module dmangos.content.forgeofsouls;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint bronjahm = 36_497, devourer = 36_502;
    private enum uint sylvanas = 37_596, jaina = 37_597, kalira = 37_583, loralen = 37_779;
    private enum uint elandra = 37_774, koreln = 37_582;
    private enum Tag present = tag!"forge_of_souls.present", begin = tag!"forge_of_souls.begin";
    private enum Tag procession = tag!"forge_of_souls.procession";
    private immutable Location entrance = Location(4899.98, 2208.16, 638.82, 0.35);
    private immutable Location[3] beachhead = [entrance, Location(4902.83, 2212.83, 638.82, 0.35),
        Location(4899.85, 2205.90, 638.82, 5.50)];
    private immutable Location rally = Location(5618.14, 2451.87, 705.85, 0.65);
    private immutable Location nextPortal = Location(5673.67, 2525.24, 712.98, 2.15);

    immutable VoiceRule[] voiceRules = [
        VoiceRule(bronjahm, aggro: [38_486], kill: [38_490, 38_491], death: [38_487]),
        VoiceRule(devourer, aggro: [38_012], kill: [38_548, 38_549], death: [38_547]),
    ];

    @instance("wrath_the_forge_of_souls")
    struct ForgeOfSouls
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        ubyte faction;
        bool briefed, won;
        @transient bool introduced, assembled;
        @transient EntityRef[3] staff;
        @transient EntityRef[] outriders;

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (!faction)
            {
                faction = copy.horde(e.player) ? 2 : 1;
                copy.checkpoint();
            }
            if (faction == 1)
            {
                foreach (actor; staff)
                    if (actor)
                        copy.creaturePhase(actor, 2);
                introduce(copy);
            }
            if (won)
                assemble(copy);
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            foreach (i, entry; [sylvanas, kalira, loralen])
                if (e.creature.entry == entry)
                {
                    staff[i] = e.creature;
                    if (faction == 1)
                        copy.creaturePhase(e.creature, 2);
                    return;
                }
        }

        private void introduce(ref InstanceContext copy)
        {
            if (introduced)
                return;
            introduced = true;
            foreach (i, entry; [jaina, elandra, koreln])
                copy.summon(entry, beachhead[i]);
        }

        private void assemble(ref InstanceContext copy)
        {
            if (assembled || !faction)
                return;
            assembled = true;
            const horde = faction == 2;
            foreach (i, entry; [horde ? 38_161u : 38_160u, horde ? loralen : koreln,
                horde ? kalira : elandra, horde ? 37_584u : 37_496u, horde ? 37_587u : 37_497u])
            {
                Location at = rally;
                at.x += cast(int)i * 2;
                if (const actor = copy.summon(entry, at))
                {
                    outriders ~= actor;
                    if (i == 0) // "Excellent work, champions! We shall set up our base camp in these chambers. ..."
                        copy.sayText(actor, horde ? 37_387 : 37_369);
                    at = nextPortal;
                    at.x -= cast(int)i * 2;
                    at.y -= cast(int)i * 2;
                    copy.moveTo(actor, at, 1, run: true);
                }
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id != begin || briefed || e.from.entry != (faction == 2 ? sylvanas : jaina))
                return;
            briefed = true;
            copy.checkpoint();
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature.entry == bronjahm)
                copy.completeEncounter(0);
            else if (e.creature.entry == devourer)
            {
                won = true;
                copy.completeEncounter(1);
                assemble(copy);
                copy.bindPlayers();
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == present)
                copy.answer(briefed ? 2 : 1);
            else if (e.id == procession)
                copy.answer(won);
        }
    }

    @creature("npc_wrath_forge_of_souls_jaina", "boss_wrath_lady_sylvanas_windrunner")
    struct ExpeditionLeader
    {
        static immutable Beat[] jainaSpeaks = [
            { at: 1000, text: 37_370 },   // "Thank the Light for seeing you here safely. ..."
            { at: 9000, text: 37_371 },   // "Our allies within the Argent Crusade and the Knights of the Ebon Blade ..."
            { at: 17_500, text: 37_372 }, // "Their success hinges upon what we discover in these dreadful halls. ..."
            { at: 25_500, text: 37_373 }, // "With the attention of the Lich King drawn toward the front lines, ..."
            { at: 35_500, text: 37_374 }, // "King Varian's SI:7 agents have gathered information ..."
            { at: 43_500, text: 37_375 }, // "We will carve a path through this wretched place ..."
            { at: 55_500, text: 37_376 }, // "Your first mission is to destroy the machinery of death ..."
            { at: 63_500, text: 37_377 }, // "Make haste, champions! I will prepare the troops ..."
        ];
        static immutable Beat[] sylvanasSpeaks = [
            { at: 1000, text: 37_380 },   // "The Argent Crusade and the Knights of the Ebon Blade have assaulted ..."
            { at: 12_500, text: 37_381 }, // "With the attention of the Lich King turned toward the front lines, ..."
            { at: 23_000, text: 37_382 }, // "Our scouts have reported that the Lich King has a personal chamber ..."
            { at: 32_500, text: 37_383 }, // "We will cut a swath of destruction through this cursed place ..."
            { at: 43_000, text: 37_376 }, // "Your first mission is to destroy the machinery of death ..."
            { at: 52_500, text: 37_384 }, // "The Dark Lady watches over you. Make haste ..."
        ];
        Sequence!(jainaSpeaks, "jaina") alliance;
        Sequence!(sylvanasSpeaks, "sylvanas") horde;

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            const stage = me.askDungeon(present);
            if (!stage)
                return;
            me.consume();
            GossipMenu menu;
            if (stage == 1)
                menu.add(GossipIcon.chat, "We are ready to enter the Forge of Souls.", 1);
            me.sendGossip(e.player, me.self.entry == sylvanas ? 15_206 : 15_207, menu);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action == 1 && me.askDungeon(present) == 1)
            {
                me.consume();
                me.signalDungeon(begin);
                if (me.self.entry == sylvanas)
                    horde.start();
                else
                    alliance.start();
            }
        }
    }
}
