/**
 * The traps (`GAMEOBJECT_TYPE_TRAP`) players step near: a creature's, a battleground's power-up, a scripted one and a
 * plain one; who they spring for, and disarming. The world context makes it and answers the maps' `trapSprung` from it
 * (docs/ARCHITECTURE.md, "Dependencies").
 */
module dmangos.world.objects.traps;

import dmangos.scripting.api : EntityRef;
import dmangos.world.instances.battleground : Battlegrounds;
import dmangos.world.character : Character;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.core.map : Inhabitant, Map;
import dmangos.world.objects.objectscripts : ObjectScripts;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.core.worldenvironment : WorldEnvironment;

/// See the module documentation.
final class Traps
{
    private WorldEnvironment env;
    private Battlegrounds battlegrounds;
    private ObjectScripts objectScripts;

    ///
    this(WorldEnvironment env, Battlegrounds battlegrounds, ObjectScripts objectScripts)
    {
        this.env = env;
        this.battlegrounds = battlegrounds;
        this.objectScripts = objectScripts;
    }

    /**
     * A trap (`GAMEOBJECT_TYPE_TRAP`) a player stepped near: one not friendly
     * to the player casts its spell at the player, then waits its cooldown; one with charges is used
     * up after them (and comes back with its spawn's respawn time). A scripted trap with no spell of its
     * own (Sapphiron's birth) is sprung for its script alone.
     */
    void sprung(Map map, Inhabitant who, GameObject trap)
    {
        import dmangos.world.objects.gameobject : GoLootState;

        if (env.unixTime < trap.trapReadyAt || trap.lootState != GoLootState.ready)
            return;
        const spell = cast(uint) trap.template_.data[3];
        if (trap.owner)
        {
            import dmangos.world.combat.relations : canAttack;

            // A creature's (`summonCreatureTrap`): its owner's spell at the enemy that stepped in, from the trap.
            // A hunter's is its owner's to spring (`Character.updateTraps`).
            auto owner = map.creatureAt(trap.owner);
            auto victim = UnitRef.of(cast(Character) who);
            if (owner is null || owner.ai is null || !owner.alive || spell == 0 || !victim || !victim.alive
                || !canAttack(owner.ai.relatingOf, victim.relating, env.clientData))
                return;
            trap.trapReadyAt = env.unixTime + (trap.template_.data[5] > 0 ? trap.template_.data[5] : 4);
            owner.ai.castFor(map, spell, victim.combatGuid, true);
            const charges = trap.template_.data[4];
            if (charges > 0 && ++trap.trapUses >= charges)
                map.gameObjectUsedUp(trap);
            return;
        }
        if (spell == 0 && !trap.behaviour)
            return;
        if (trap.spawn.battlegroundPowerUp)
        {
            if (auto copy = battlegrounds.find(map.instanceId))
                if (auto player = cast(Character) who)
                    if (player.player !is null && env.worldData.spells.spell(spell) !is null
                        && copy.takePowerUp(map, trap, player.player.guid))
                        player.castTriggeredAt(spell, player.player.guid);
            return;
        }
        auto session = target(trap, who);
        if (session is null)
            return;
        // The trap's script may keep it from springing for this one.
        if (trap.behaviour)
        {
            import dmangos.scripting.api : TrapSprung;

            if (objectScripts.raiseObject(trap, map, TrapSprung(EntityRef(session.character.guid))))
                return;
        }
        // A trap with a script is asked first (one only its creature springs refuses players).
        if (trap.behaviour && objectScripts.gameObjectUsed(trap, map, session.character.guid))
            return;
        trap.trapReadyAt = env.unixTime + (trap.template_.data[5] > 0 ? trap.template_.data[5] : 1);
        if (spell == 0)
            return;
        session.castTriggeredAt(spell, session.character.guid);
        const charges = trap.template_.data[4];
        if (charges > 0 && ++trap.trapUses >= charges)
            map.gameObjectUsedUp(trap);
    }

    /// The player a trap springs for when `who` steps near: null if none (not a living player, or a friend).
    Character target(GameObject trap, Inhabitant who)
    {
        import dmangos.world.combat.relations : isFriend, Relating;

        auto session = cast(Character) who;
        if (session is null || session.character is null || !session.player.alive)
            return null;
        const faction = env.clientData.factionTemplates.lookup(trap.template_.faction);
        if (faction !is null && isFriend(Relating(0, faction, false, 0, 0, true), session.relating, env.clientData))
            return null;
        return session;
    }

    /// A player disarmed trap `go` on `map`: whether its script took it.
    bool disarmed(GameObject go, Map map, ulong player)
    {
        import dmangos.scripting.api : TrapDisarmed;

        return objectScripts.raiseObject(go, map, TrapDisarmed(EntityRef(player)));
    }
}
