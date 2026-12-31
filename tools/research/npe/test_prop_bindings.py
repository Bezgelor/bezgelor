"""Tests of prop_bindings.py's rule for props that draw nothing. No client files needed.

    python3 -I tools/research/npe/test_prop_bindings.py
"""
import os, struct, sys, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import prop_bindings  # noqa: E402


def m3(flags):
    """A model file with one part for each of `flags`, laid out as the client's."""
    geometry, offset = 0x40, 0x20
    b = bytearray(0x630 + geometry + 0xd0 + offset + len(flags) * 0x70)
    b[:4] = b'LDOM'
    struct.pack_into('<Q', b, 0x258, geometry)
    struct.pack_into('<QQ', b, 0x630 + geometry + 0x80, len(flags), offset)
    parts = (0x630 + geometry + 0xd0 + 15) // 16 * 16 + offset
    b.extend(bytes(16))
    for k, flag in enumerate(flags):
        b[parts + k * 0x70 + 0x38] = flag
    return bytes(b)


class DrawsNothing(unittest.TestCase):
    def test_every_part_left_out(self):
        self.assertTrue(prop_bindings.draws_nothing(m3([0x0a, 0x0a, 0x0b])))

    def test_one_part_drawn(self):
        self.assertFalse(prop_bindings.draws_nothing(m3([0x0a, 0x00, 0x0a])))

    def test_both_flags_are_needed(self):
        self.assertFalse(prop_bindings.draws_nothing(m3([0x02])))
        self.assertFalse(prop_bindings.draws_nothing(m3([0x08])))

    def test_no_parts_or_no_model(self):
        self.assertFalse(prop_bindings.draws_nothing(m3([])))
        self.assertFalse(prop_bindings.draws_nothing(bytes(0x800)))


class AreaBindings(unittest.TestCase):
    PROPS = {7: ((1.0, 2.0, 3.0), 'Ship_collision.m3', 0), 8: ((5.0, 2.0, 3.0), 'Pod.m3', 0)}
    SPAWNS = [{'id': 1, 'creature_id': 100, 'position': [1.0, 2.0, 3.0]},
              {'id': 2, 'creature_id': 200, 'position': [5.0, 2.0, 3.01]}]

    def bound(self, undrawn):
        found = prop_bindings.area_bindings(self.PROPS, self.SPAWNS, undrawn, 990, strict=False)
        return {(b['creature_id'], b['active_prop_id']) for b in found}

    def test_a_unit_on_a_prop_is_bound_to_it(self):
        self.assertEqual(self.bound(lambda model: False), {(100, 7), (200, 8)})

    def test_but_not_to_a_prop_that_draws_nothing(self):
        self.assertEqual(self.bound(lambda model: model == 'Ship_collision.m3'), {(200, 8)})


if __name__ == '__main__':
    unittest.main()
