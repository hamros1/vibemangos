/// The native Dalaran registrar opens the same Wintergrasp queue as the battlefield client.
module dmangos.world.tests.wrathwintergrasp;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.world.creatures.npcdata : GossipOption;
    import dmangos.world.events.worldpvp : WorldPvpHost;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : any;

    unittest
    {
        if (!haveRealData())
            return;
        auto applicant = new Scene(571, Position(5688.5, 776.9, 647.84), [classPaladin], 80, withTerrain: true);
        auto registrar = applicant.the(32_169);
        auto session = applicant.heroes[0].session.character;
        applicant.gossip(registrar, []);
        assert(!session.npcs.gossipItems.any!(item => item.optionId == GossipOption.wintergraspQueue),
            "the registrar offered a place before the queue opened");

        auto host = applicant.w.context.services.local!WorldPvpHost();
        host.state.wintergrasp.until = applicant.w.context.unixTime + 600;
        host.state.wintergrasp.queueing = true;
        host.start();
        applicant.run(1.seconds);
        applicant.gossip(registrar, []);
        assert(session.npcs.gossipItems.length && session.npcs.gossipItems[0].optionId == GossipOption.wintergraspQueue,
            "the Alliance registrar did not offer to queue");
        applicant.gossip(registrar, [0]);
        assert(applicant.runUntil(() => host.wintergraspWaiting.has(applicant.hero.guid), 3.seconds), applicant.seen());
        assert(applicant.opcodes.get(cast(ushort) Opcode.SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE, 0) == 1,
            "no queue response was sent to the client");
    }
}
