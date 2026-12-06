"""The cases the dependency ratchets must read right (tools/harness/deps.py): python3 -m unittest test_deps"""
import os, sys, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import deps

CHARACTER = '''
mixin template Saving()
{
    void saveRecords(int occasion) {}
}

final class Character
{
    Auras auras;
    Spells spells;
    version (unittest) {} else
    {
        @property Pets pets() { return pets_; }
    }
    mixin imported!"dmangos.world.character.records".Saving;
    void send(Packet p) { int notAMember = 1; }
}
'''
SPELLING = deps.type_spelling('Character', 'dmangos.world.character')
MEMBERS = deps.class_members('Character', [CHARACTER])


def read(source):
    text = deps.without_unittests(deps.strip(source))
    return deps.uses(text, deps.holders(text, SPELLING), MEMBERS)


class Members(unittest.TestCase):
    def test_own_mixed_and_conditional(self):
        self.assertTrue({'auras', 'spells', 'pets', 'send', 'saveRecords'} <= MEMBERS)
        self.assertNotIn('notAMember', MEMBERS)


class Holders(unittest.TestCase):
    def test_qualified_type(self):
        wiring, used = read('''
class Part
{
    private imported!"dmangos.world.character".Character me;
    void f() { me.auras.clear(); }
}
''')
        self.assertEqual(used, {'auras'})

    def test_renamed_field(self):
        _, used = read('''
class Part
{
    private dmangos.world.character.Character owner;
    void f() { owner.spells.learn(1); }
}
''')
        self.assertEqual(used, {'spells'})

    def test_local_copy(self):
        _, used = read('''
class Part
{
    private Character me;
    void f() { auto c = me; c.send(p); }
}
''')
        self.assertEqual(used, {'send'})

    def test_inner_class_reach(self):
        _, used = read('''
class Part
{
    private Character me;
    class Host { void f() { this.outer.me.pets.dismiss(); } }
}
''')
        self.assertEqual(used, {'pets'})

    def test_other_types_and_text_do_not_count(self):
        _, used = read('''
class Part
{
    private Player me;
    void f() { me.auras.clear(); } // me.spells
    string s = "me.send";
}
''')
        self.assertEqual(used, set())

    def test_not_a_member(self):
        _, used = read('''
class Part
{
    private Character me;
    void f() { me.notAMember(); me.saveRecords(1); }
}
''')
        self.assertEqual(used, {'saveRecords'})

    def test_unittests_do_not_count(self):
        _, used = read('''
class Part
{
    private Character me;
    unittest { me.auras.clear(); }
}
''')
        self.assertEqual(used, set())


class Wiring(unittest.TestCase):
    def test_constructor_apart(self):
        wiring, used = read('''
class Part
{
    private Character me;
    private Auras auras;
    this(Character me)
    {
        this.me = me;
        auras = me.auras;
    }
    void f() { me.send(p); }
}
''')
        self.assertEqual(wiring, {'auras'})
        self.assertEqual(used, {'send'})


class Compare(unittest.TestCase):
    def test_equal_count_swap_fails(self):
        worse, better = deps.compare({'a.d': ({'spells'}, set())}, {'a.d': ({'auras'}, set())}, 'Character', '')
        self.assertTrue(worse and better)

    def test_fewer_is_reported(self):
        worse, better = deps.compare({'a.d': (set(), set())}, {'a.d': ({'auras'}, set())}, 'Character', '')
        self.assertFalse(worse)
        self.assertTrue(better)

    def test_record_round_trip(self):
        import tempfile
        path = os.path.join(tempfile.mkdtemp(), 'r.txt')
        now = {'a.d': ({'auras', 'send'}, {'spells'}), 'b.d': ({'pets'}, set())}
        deps.write_record(path, 'test', now)
        self.assertEqual(deps.read_record(path), now)


if __name__ == '__main__':
    unittest.main()
