/**
 * Outland's own script (ScriptDevAI's `world_map_outland`): its timed events that no single creature owns, each a
 * component of the continent's script, told its signals and its creatures' deaths. Shartuul's Transporter
 * (`dmangos.content.shartuul`) and Bash'ir Landing's raid every two hours (`dmangos.content.bashirlanding`); and, at
 * Hallow's End, the attack phases of Azure Watch and Falconwing Square (the Draenei and Blood Elf isles are this
 * continent's: `VillageWatch`, `dmangos.content.hallowsend`).
 * Its state is kept in memory only, as a continent's script's (CMaNGOS-tbc keeps none either).
 */
module dmangos.content.outlandmap;

import dmangos.scripting;
import dmangos.content.bashirlanding : BashirRaid;
import dmangos.content.shartuul : ShartuulEvent;
import dmangos.content.hallowsend : VillageWatch;

/// Outland's script (`world_map_outland`).
@world("world_map_outland")
struct OutlandMap
{
    ShartuulEvent shartuul;
    BashirRaid bashir;
    VillageWatch villages;

    void on(ref WorldMapContext w, const ref Signal e)
    {
        shartuul.on(w, e);
        bashir.on(w, e);
        villages.signal(w, e);
    }

    void on(ref WorldMapContext w, const ref CreatureDied e)
    {
        shartuul.on(w, e);
        bashir.on(w, e);
    }
    void on(ref WorldMapContext w, const ref Asked e) { villages.asked(w, e); }
    void on(ref WorldMapContext w, const ref InstanceCondition e) { villages.condition(w, e); }
}

unittest
{
    import dmangos.scripting.registry : ScriptKind, ScriptRuntime;
    import dmangos.content.testing : TestInstance, creatureRef;
    import dmangos.content.bashirlanding : BashirNpc, BashirStage, bashirStart;

    // The continent's script ticks its events: the raid called (as at its hour), the Skyguard come.
    auto runtime = ScriptRuntime.of!(dmangos.content.outlandmap)();
    auto handle = runtime.create(ScriptKind.world, "world_map_outland");
    assert(handle && runtime.busy(handle), "it watches the clock");
    auto host = new TestInstance;
    host.near ~= creatureRef(BashirNpc.apprentice, 1);
    auto w = WorldMapContext(host);
    auto start = Signal(EntityRef.init, bashirStart);
    runtime.raise(handle, w, start);
    assert(host.done("summon 23241") && host.times("summon 23242") == 3);
    runtime.tick(handle, w, 5000);
    assert(host.done("say 23430 -1015039"), "the lieutenant's first words five seconds on");
}
