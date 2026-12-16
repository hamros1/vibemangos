/// A Blade Fit For A Champion: the Lake Frogs, one kind of which is the Maiden of Ashwood Lake.
module dmangos.content.grizzlyhills_frog;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    @creature("npc_wrath_lake_frog")
    struct LakeFrog
    {
        enum uint enchantedFrog = 33_224, maiden = 33_220, kissEmote = 58;
        enum uint lipBalm = 44_986, ashwoodBrand = 44_981;
        enum uint balmed = 62_574, warts = 62_581, frogKiss = 62_536, frogLove = 62_537;
        enum uint maidenTransform = 62_550, summonBrand = 62_554;
        enum uint sayFree = 33_366, sayFarewell = 33_367, textMaiden = 14_319, textGiven = 14_320;
        enum uint gossipFlag = 1, askForSword = 1;
        enum Step : ubyte { transform, speak, offer, close, farewell }
        Schedule!Step sequence;
        bool kissed;

        void on(ref CreatureContext me, const ref Spawned e) { me.npcFlags(0); }

        void on(ref CreatureContext me, const ref EmoteReceived e)
        {
            if (kissed || e.textEmote != kissEmote || me.distanceTo(e.player) > 30 || !me.itemCount(e.player, lipBalm))
                return;
            if (!me.hasAura(e.player, balmed))
            {
                me.castAs(e.player, warts, e.player, triggered: true);
                return;
            }
            kissed = true;
            me.castSpell(frogKiss, e.player, triggered: true);
            me.removeAura(e.player, balmed); // the kiss takes the balm off
            if (me.self.entry == enchantedFrog)
            {
                me.follow(EntityRef.init);
                me.face(e.player);
                sequence.after(Step.transform, 2.seconds);
            }
            else
            {
                me.castSelf(frogLove, triggered: true);
                me.follow(e.player, 0.3, 1.5708 + me.random(3142) / 1000.0f);
            }
        }

        void on(ref CreatureContext me, const ref AuraRemoved e)
        {
            if (e.spell == frogLove)
                me.despawn(1000);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.transform:
                me.castSelf(maidenTransform, triggered: true);
                me.changeEntry(maiden);
                me.npcFlags(0);
                sequence.after(Step.speak, 2.seconds);
                break;
            case Step.speak:
                me.sayText(sayFree);
                sequence.after(Step.offer, 3.seconds);
                break;
            case Step.offer:
                me.npcFlags(gossipFlag);
                sequence.after(Step.close, 25.seconds);
                break;
            case Step.close:
                me.npcFlags(0);
                sequence.after(Step.farewell, 2.seconds);
                break;
            case Step.farewell:
                me.sayText(sayFarewell);
                me.despawn(4000);
                break;
            }
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu menu;
            if (!me.itemCount(e.player, ashwoodBrand))
                menu.add(GossipIcon.chat, "Glad to help, my lady. I'm told you were once the guardian of a fabled "
                    ~ "sword. Do you know where I might find it?", askForSword);
            me.sendGossip(e.player, textMaiden, menu, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action != askForSword || me.itemCount(e.player, ashwoodBrand))
                return;
            me.castSpell(summonBrand, e.player, triggered: true);
            GossipMenu nothingMore;
            me.sendGossip(e.player, textGiven, nothingMore, withQuests: false);
        }
    }
}
