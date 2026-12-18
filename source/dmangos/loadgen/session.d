/** A single scripted client on a test realm. All action and save checks use packets from the world connection. */
module dmangos.loadgen.session;

import core.time : MonoTime, msecs;
import std.exception : enforce;
import std.format : format;
import std.math : abs, atan2, sqrt;

import dmangos.loadgen.wire;

/// The stock Kobold Vermin used by the harness. It stands still and always drops copper.
struct Encounter
{
    enum uint entry = 6;
    uint map;
    Place place;
}

/// The character state to compare before and after logout.
struct Progress
{
    ulong guid;
    uint map, xp, money;
    Place place;
}

/// One connection in the script. `Bot` supplies the transport and authentication digest.
final class ScriptedSession
{
    enum Mode { create, play, verify }
    alias Send = void delegate(uint, const(ubyte)[]);

    this(Mode mode, string name, Encounter encounter, Progress expected = Progress.init)
    {
        this.mode = mode;
        this.name = name;
        this.encounter = encounter;
        this.expected = expected;
    }

    Progress result;
    bool finished;
    bool entered;

    /// The current checkpoint, for timeouts and packet errors.
    string stage() const { return format!"%s/%s"(mode, step); }

private:
    enum Step { auth, list, create, enter, ready, approach, casting, fight, loot, takeMoney, release, save }
    enum uint battleStance = 2457;
    enum layout = clientLayout;
    Mode mode;
    Step step;
    string name;
    Encounter encounter;
    Progress expected, before;
    ulong prey;
    Place destination;
    bool created, playerSeen, timeSeen, lootedMoney, released, hitPrey;
    uint killXp, copper;
    MonoTime startedMoving, lastMove;
    float initialDistance;

    static float distance(Place a, Place b)
    {
        const x = a.x - b.x, y = a.y - b.y, z = a.z - b.z;
        return sqrt(x * x + y * y + z * z);
    }

    void characters(const(ubyte)[] body_, Send send)
    {
        enforce(step == Step.list, "unexpected character list");
        const list = characterList(body_, layout);
        if (mode == Mode.create && list.length == 0)
        {
            enforce(!created, "created character missing");
            send(Op.charCreate, createCharacter(name, 1, 1)); // human warrior
            step = Step.create;
            return;
        }
        enforce(list.length == 1 && list[0].name == name && list[0].race == 1 && list[0].class_ == 1,
            "expected the scripted human warrior");
        result.guid = list[0].guid;
        if (mode == Mode.create)
        {
            enforce(created, "scripted account already has a character");
            finished = true;
            return;
        }
        enforce(result.guid == expected.guid, "character GUID changed");
        if (mode == Mode.verify)
        {
            const p = list[0].at;
            enforce(list[0].map == expected.map && distance(Place(p[0], p[1], p[2], expected.place.facing),
                expected.place) < 0.1f, "position in character list was not saved");
        }
        send(Op.playerLogin, Body().u64(result.guid).data);
        step = Step.enter;
    }

    void updates(Op op, const(ubyte)[] body_)
    {
        const fields = fieldsOf(layout);
        foreach (ref block; updateBlocks(op, body_, layout))
        {
            if (block.guid == result.guid)
            {
                foreach (ref field; block.fields)
                {
                    if (field.index == fields.xp)
                        result.xp = field.value;
                    if (field.index == fields.money)
                        result.money = field.value;
                    if (field.index == fields.health)
                        enforce(field.value > 0, "the warrior died");
                }
                playerSeen |= block.self;
            }
            else if (mode == Mode.play && step <= Step.ready && block.kind == Kind.unit && block.placed
                    && distance(block.place, encounter.place) < 1)
            {
                foreach (ref field; block.fields)
                    if (field.index == fields.entry && field.value == Encounter.entry)
                    {
                        prey = block.guid;
                        destination = block.place;
                    }
            }
        }
    }

    void takeLoot(const(ubyte)[] body_, Send send)
    {
        enforce(step == Step.loot, "unexpected loot window");
        const loot = lootWindow(body_);
        enforce(loot.guid == prey && loot.type != 0 && loot.money > 0, "the slain kobold yielded no copper");
        copper = loot.money;
        send(Op.lootMoney, null);
        step = Step.takeMoney;
    }

public:
    /// A packet after the authentication challenge.
    void receive(Op op, const(ubyte)[] body_, uint clockMs, Send send)
    {
        switch (op)
        {
        case Op.authResponse:
            enforce(step == Step.auth && authResponse(body_) == authOk, "authentication refused");
            send(Op.realmSplit, Body().u32(uint.max).data);
            send(Op.charEnum, null);
            step = Step.list;
            break;
        case Op.characters:
            characters(body_, send);
            break;
        case Op.charCreated:
            enforce(step == Step.create && onlyByte("SMSG_CHAR_CREATE", body_) == createOk, "character creation refused");
            created = true;
            send(Op.charEnum, null);
            step = Step.list;
            break;
        case Op.loginFailed:
            throw new WireException(format!"login failed (%s)"(onlyByte("SMSG_CHARACTER_LOGIN_FAILED", body_)));
        case Op.verifyWorld:
            enforce(step == Step.enter, "unexpected world entry");
            const entry = verifyWorld(body_);
            result.map = entry.map;
            result.place = entry.at;
            entered = true;
            send(Op.setActiveMover, Body().u64(result.guid).data);
            send(Op.queryTime, null);
            step = Step.ready;
            break;
        case Op.updateObject, Op.compressedUpdate:
            updates(op, body_);
            break;
        case Op.timeSync:
            send(Op.timeSyncAnswer, Body().u32(onlyUint("SMSG_TIME_SYNC_REQ", body_)).u32(clockMs).data);
            break;
        case Op.timeAnswer:
            timeSeen = serverTime(body_) > 0;
            break;
        case Op.teleportAck:
            throw new WireException("the server corrected the scripted movement");
        case Op.spellStart, Op.spellGo:
            const cast_ = casting(op, body_, layout, result.guid);
            if (op == Op.spellGo && step == Step.casting && cast_.spell == battleStance)
            {
                send(Op.setSelection, Body().u64(prey).data);
                send(Op.attackSwing, Body().u64(prey).data);
                step = Step.fight;
            }
            break;
        case Op.castFailed:
            const refusal = castRefusal(body_, layout);
            throw new WireException(format!"spell %s failed (%s)"(refusal.spell, refusal.reason));
        case Op.attackerState:
            const blow = swing(body_, layout);
            hitPrey |= blow.attacker == result.guid && blow.victim == prey && blow.damage > 0;
            break;
        case Op.xpGain:
            const gain = xpGain(body_);
            if (gain.victim == prey)
                killXp += gain.amount;
            break;
        case Op.lootResponse:
            takeLoot(body_, send);
            break;
        case Op.lootMoneyNotify:
            enforce(moneyLooted(body_, layout) == copper, "unexpected copper award");
            lootedMoney = true;
            break;
        case Op.lootClearMoney:
            enforce(body_.length == 0, "unexpected SMSG_LOOT_CLEAR_MONEY payload");
            lootedMoney = true;
            break;
        case Op.lootReleased:
            enforce((step == Step.release || step == Step.takeMoney) && lootReleased(body_) == prey,
                "unexpected loot release");
            released = true;
            break;
        case Op.logoutResponse:
            enforce(step == Step.save && logoutRefusal(body_) == 0, "logout refused");
            break;
        case Op.logoutComplete:
            enforce(step == Step.save && body_.length == 0, "unexpected logout completion");
            finished = true;
            break;
        default:
            break;
        }
    }

    /// Do what is due after all incoming updates in this poll have been read.
    void tick(MonoTime now, uint clockMs, Send send)
    {
        switch (step)
        {
        case Step.ready:
            if (playerSeen && timeSeen)
                ready(now, clockMs, send);
            break;
        case Step.approach:
            if (now - lastMove >= 200.msecs)
                approach(now, clockMs, send);
            break;
        case Step.fight:
            if (killXp && result.xp >= before.xp + killXp)
            {
                enforce(hitPrey, "no damaging melee swing on the kobold");
                send(Op.loot, Body().u64(prey).data);
                step = Step.loot;
            }
            break;
        case Step.takeMoney:
            if (lootedMoney && result.money == before.money + copper)
            {
                if (released) // The server can close an empty window as soon as the copper is taken.
                    logout(send);
                else
                {
                    send(Op.lootRelease, Body().u64(prey).data);
                    step = Step.release;
                }
            }
            break;
        case Step.release:
            if (released)
                logout(send);
            break;
        default:
            break;
        }
    }

private:
    void ready(MonoTime now, uint clockMs, Send send)
    {
        if (mode == Mode.verify)
        {
            enforce(result.map == expected.map && distance(result.place, expected.place) < 0.1f
                && abs(result.place.facing - expected.place.facing) < 0.01f, "position in world was not saved");
            enforce(result.xp == expected.xp && result.money == expected.money,
                format!"progress was not saved: expected XP %s and copper %s, got XP %s and copper %s"(
                    expected.xp, expected.money, result.xp, result.money));
            logout(send);
            return;
        }
        if (!prey)
            return;
        before = result;
        const dx = destination.x - result.place.x, dy = destination.y - result.place.y;
        initialDistance = sqrt(dx * dx + dy * dy);
        enforce(result.map == encounter.map && initialDistance >= 6 && initialDistance < 20,
            "the warrior did not start near the encounter");
        result.place.facing = atan2(dy, dx);
        startedMoving = lastMove = now;
        step = Step.approach;
        send(Op.moveStartForward, movement(layout, result.guid, Moving.forward, clockMs, result.place));
    }

    void approach(MonoTime now, uint clockMs, Send send)
    {
        const yards = (now - startedMoving).total!"msecs" * 0.004f; // walk the client clock at four yards a second
        const fraction = (initialDistance - 2) / initialDistance;
        const complete = yards >= initialDistance - 2;
        const covered = complete ? fraction : yards / initialDistance;
        result.place.x = before.place.x + covered * (destination.x - before.place.x);
        result.place.y = before.place.y + covered * (destination.y - before.place.y);
        result.place.z = before.place.z + covered * (destination.z - before.place.z);
        const op = complete ? Op.moveStop : Op.moveHeartbeat;
        send(op, movement(layout, result.guid, complete ? 0 : Moving.forward, clockMs, result.place));
        lastMove = now;
        if (complete)
        {
            send(Op.castSpell, castSpell(layout, 1, battleStance, 0));
            step = Step.casting;
        }
    }

    void logout(Send send)
    {
        send(Op.logoutRequest, null);
        step = Step.save;
    }
}
