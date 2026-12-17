/**
 * How the two sides of a link prove to each other that they know the cluster's key (`cluster.key`, docs/CLUSTER.md)
 * without sending it: each makes a keyed hash (HMAC-SHA256) of what both have said, with a random number from each side.
 *
 * The dialer says hello; the dialed side answers with a `LinkChallenge` and admits nobody yet. The dialer returns its
 * `LinkProof` with a random number of its own. Only then does the dialed side look at who it is, and answers with its
 * proof and its hello. A recorded proof is of no use on another link, whose random numbers differ, and neither is a side's
 * own proof sent back to it, as the two sides' are made differently.
 *
 * This says who is at the other end when the link opens. It does not hide or seal what is sent afterwards.
 */
module dmangos.cluster.linkkey;

@safe:

/// Shorter keys could be guessed.
enum size_t minKeyLength = 16;

/// Which side of a link makes a proof.
enum LinkSide : ubyte
{
    dialer = 1,
    dialed = 2,
}

/**
 * The proof of `side` that it knows `key`: over both random numbers and the `Hello` (as sent) with which it says who it is.
 */
ubyte[32] linkProof(scope const(char)[] key, LinkSide side, ref const ubyte[32] dialersNonce,
    ref const ubyte[32] dialedNonce, scope const(ubyte)[] hello)
{
    import std.digest.hmac : HMAC;
    import std.digest.sha : SHA256;
    import std.string : representation;

    auto mac = HMAC!SHA256(key.representation);
    mac.put("dmangos cluster link".representation);
    mac.put(side);
    mac.put(dialersNonce[]);
    mac.put(dialedNonce[]);
    mac.put(hello);
    return mac.finish();
}

unittest
{
    const ubyte[32] a = 1, b = 2;
    const ubyte[] hello = [1, 2, 3];
    const proof = linkProof("a key of the cluster", LinkSide.dialer, a, b, hello);
    assert(proof == linkProof("a key of the cluster", LinkSide.dialer, a, b, hello));
    assert(proof != linkProof("another key entirely", LinkSide.dialer, a, b, hello));
    assert(proof != linkProof("a key of the cluster", LinkSide.dialed, a, b, hello));
    assert(proof != linkProof("a key of the cluster", LinkSide.dialer, b, a, hello));
    assert(proof != linkProof("a key of the cluster", LinkSide.dialer, a, b, hello[0 .. 2]));
}
