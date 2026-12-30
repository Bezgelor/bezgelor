#!/usr/bin/env python3
"""python3 -I tools/loot/test_veteran_imbuements.py"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import veteran_imbuements as v  # noqa: E402

PAGE = ('<title>%s : WildStar NPC</title><p>Found in: <a>%s</a> Level: 50</p>'
        '<a href="/items/some-support-system-41205">x</a><a href="/items/other-thing-7">y</a>')


class VeteranImbuements(unittest.TestCase):
    def test_only_a_row_of_the_veteran_run_alone(self):
        document = {'spawns': [{'creature_id': {'normal': 1, 'veteran': 2}}, {'creature_id': {'normal': 3, 'veteran': 3}},
                               {'creature_id': 4}, {'creature_id': {'veteran': 4}}, {'creature_id': 5}]}
        rows = {1: ('A', '', 3), 2: ('A', '', 3), 3: ('B', '', 3), 4: ('C', '', 3), 5: ('D', 'D - Veteran - W1', 5)}
        self.assertEqual(v.veterans(document, rows), {'A': {2}, 'D': {5}})

    def test_the_pages(self):
        with tempfile.TemporaryDirectory() as d:
            for f, name in (('a-1-veteran@2017.html', 'The &quot;A&quot;'), ('b-1@2017.html', 'B')):
                with open(os.path.join(d, f), 'w', encoding='utf8') as out:
                    out.write(PAGE % (name, 'Rage Factory'))
            self.assertEqual(v.recorded(d, {41205}), {('Rage Factory', 'The "A"'): {41205}})


if __name__ == '__main__':
    unittest.main()
