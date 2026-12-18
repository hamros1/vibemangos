/**
 * The game's own parts of movement; the client's (`MovementInfo`, `Position`, the flags and speeds) are
 * `dmangos.protocol.movementinfo`'s.
 */
module dmangos.world.objects.movement;

import core.time : MonoTime;

public import dmangos.protocol.movementinfo : baseMoveSpeed, createBlockSpeedOrder, MovementFlags, MovementFlags2,
    MovementInfo, movingOrTurning, MoveType, Position;

/// Client projectile gravity, in yards per second squared.
package(dmangos.world) enum float jumpGravity = 19.291105f;

/// A pull the server sent, bounded by its launch time and path.
package(dmangos.world) struct SpellPullMotion
{
    Position start;
    float directionX, directionY;
    float speed = 0;
    float distance;
    MonoTime sentAt;
    uint order;
    bool acknowledged;
}
