/**
 * World packet layouts and framing for 1.12.x clients.
 *
 * Framing:
 * $(UL
 *   $(LI server -> client: `uint16` size, big-endian, counting the opcode; `uint16` opcode; body;)
 *   $(LI client -> server: `uint16` size, big-endian, counting the opcode; `uint32` opcode; body.)
 * )
 * The headers are encrypted once the session is authenticated; see `dmangos.world.session.crypt`.
 */
module dmangos.world.session.packets;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;

/// Largest client packet accepted, counting the opcode (`0x2800`).
enum maxClientPacketSize = 0x2800;

/// Declares the opcode of a server packet (`dmangos.protocol.packet.ServerPacket`).
public import dmangos.protocol.packet : ClientGuid, ServerPacket;

// The packets themselves are the protocol package's (docs/PROTOCOL.md); imported here while game modules name
// them from here.
public import dmangos.protocol.session;
public import dmangos.protocol.charscreen;
public import dmangos.protocol.login;
public import dmangos.protocol.teleport;
public import dmangos.protocol.group;
public import dmangos.protocol.channel;
public import dmangos.protocol.framing;
public import dmangos.protocol.npc;
public import dmangos.protocol.item;
public import dmangos.protocol.experience;
public import dmangos.protocol.query;
public import dmangos.protocol.client;
public import dmangos.protocol.update;
public import dmangos.protocol.reputation;
public import dmangos.protocol.unit;
public import dmangos.protocol.instance;
public import dmangos.protocol.auction;
public import dmangos.protocol.chat;
public import dmangos.protocol.spell;
public import dmangos.protocol.movement;
