/// Streams objects near the native cinematic camera while the player remains at their normal position.
module dmangos.world.session.cinematic;

mixin template CinematicHandlers()
{
    import core.time : MonoTime, msecs, seconds;
    import dmangos.protocol.cinematicpositions : cameraPosition;
    import dmangos.protocol.login : ServerTriggerCinematic;
    import dmangos.protocol.movementinfo : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.session : Handles, WorldState;

    private uint cinematicSequence;
    private uint cinematicCamera;
    private MonoTime cinematicStarted;
    private MonoTime cinematicNextUpdate;

    private void triggerCinematic(uint sequence)
    {
        stopCinematic();
        if (env.clientData.cinematicPositions.camera(sequence, 0).length)
        {
            cinematicSequence = sequence;
            cinematicStarted = env.now();
        }
        send(ServerTriggerCinematic(sequence));
    }

    @Handles(Opcode.CMSG_NEXT_CINEMATIC_CAMERA, WorldState.inWorld)
    private void handleNextCinematicCamera()
    {
        if (!cinematicSequence || transferring || map is null)
            return;
        const track = env.clientData.cinematicPositions.camera(cinematicSequence, cinematicCamera);
        if (!track.length)
            return;
        ++cinematicCamera;
        cinematicStarted = env.now();
        cinematicNextUpdate = cinematicStarted;
        tickCinematic();
    }

    @Handles(Opcode.CMSG_COMPLETE_CINEMATIC, WorldState.inWorld)
    private void handleCompleteCinematic()
    {
        stopCinematic();
    }

    private void tickCinematic()
    {
        if (!cinematicSequence || map is null)
            return;
        const now = env.now();
        if (!cinematicCamera)
        {
            if (now - cinematicStarted >= 30.seconds)
                stopCinematic();
            return;
        }
        if (now < cinematicNextUpdate)
            return;
        const track = env.clientData.cinematicPositions.camera(cinematicSequence, cinematicCamera - 1);
        const elapsed = (now - cinematicStarted).total!"msecs";
        if (elapsed >= long(track[$ - 1].ms) + 10_000)
            return stopCinematic();
        const eye = cameraPosition(track, cast(uint) elapsed);
        if (!env.clientData.isValidMapCoord(map.id, eye.x, eye.y, eye.z))
            return stopCinematic();
        cinematicNextUpdate = now + 200.msecs;
        if (eye != state.cinematicEye)
        {
            state.cinematicEye = eye;
            map.refreshVisibility(this);
        }
    }

    private void stopCinematic()
    {
        cinematicSequence = cinematicCamera = 0;
        if (state !is null && state.cinematicEye.isFinite)
        {
            state.cinematicEye = Position(float.nan);
            if (map !is null)
                map.refreshVisibility(this);
        }
    }
}
