/// Forging the Keystone at the Temple of Invention.
module dmangos.content.stormpeaks_keystone;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint forging = 13_285, voiceEntry = 31_814, projection = 58_854, mining = 233;
    private immutable Location forge = Location(7861.49, -1396.38, 1534.06, 1.63);
    private immutable Location voiceAt = Location(7863.43, -1396.58, 1538.08, 2.95);
    private immutable uint[5] sigils = [193_590, 193_591, 193_592, 193_593, 193_594];
    private immutable uint[5] declarations = [32_386, 32_387, 32_388, 32_389, 32_390];

    @creature("npc_wrath_ulduar_keystone_brann")
    struct KeystoneBrann
    {
        enum Step : ubyte { hammer, speak, finish, restore }
        Schedule!Step sequence;
        EntityRef student, voice;
        Location home;
        ubyte sigil;

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu menu;
            if (!student && me.questStatus(e.player, forging) == QuestProgress.incomplete)
                menu.add(GossipIcon.chat, "I am ready to forge the keystone.", 1);
            me.sendGossip(e.player, 13_641, menu);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action != 1 || student || me.questStatus(e.player, forging) != QuestProgress.incomplete)
                return;
            me.consume();
            student = e.player;
            home = me.location;
            sigil = 0;
            me.npcFlags(0);
            me.sayText(32_385, student);
            me.moveNow(forge, 1, run: false);
            sequence.after(Step.hammer, 7.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step != Step.restore && (!me.alive(student) || me.distanceTo(student) > 85))
            {
                restore(me);
                return;
            }
            final switch (step)
            {
            case Step.hammer:
                me.emoteState(mining);
                sequence.after(Step.speak, 6.seconds);
                break;
            case Step.speak:
                if (!sigil)
                {
                    me.emoteState(0);
                    voice = me.summon(voiceEntry, voiceAt, 36_000);
                    if (voice)
                        me.castAs(voice, projection, voice, triggered: true);
                }
                me.respawnObjectsNear(sigils[sigil], 45, 37 - 5 * sigil);
                if (voice)
                    me.sayAs(voice, declarations[sigil], student);
                if (++sigil == sigils.length)
                    sequence.after(Step.finish, 5.seconds);
                else
                    sequence.after(Step.speak, 5.seconds);
                break;
            case Step.finish:
                me.sayText(32_391, student);
                me.killCredit(student, me.self.entry);
                sequence.after(Step.restore, 5.seconds);
                break;
            case Step.restore:
                me.sayText(32_393, student);
                restore(me);
                break;
            }
        }

        private void restore(ref CreatureContext me)
        {
            sequence.clear();
            me.emoteState(0);
            me.restoreNpcFlags();
            if (voice)
                me.despawn(voice);
            student = voice = EntityRef.init;
            me.moveNow(home, 2);
        }
    }
}
