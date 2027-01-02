#!/usr/bin/env python3
"""Tests of generate.py's choice of a display. Run: python3 -I tools/designed_spawns/test_generate.py"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate  # noqa: E402


def entry(row, display):
    return {'id': row, 'creature2DisplayInfoId': display}


class DisplayOf(unittest.TestCase):
    def test_the_first_display_of_the_group(self):
        self.assertEqual(generate.display_of(1, [entry(9, 200), entry(4, 100)], {100, 200}), 100)

    def test_a_display_the_client_lacks_is_passed_over(self):
        self.assertEqual(generate.display_of(1, [entry(4, 100), entry(9, 200)], {200}), 200)

    def test_none_the_client_has(self):
        self.assertEqual(generate.display_of(1, [entry(4, 100)], {200}), 0)
        self.assertEqual(generate.display_of(1, [], {200}), 0)

    def test_the_battlebots_stand_in(self):
        self.assertEqual(generate.display_of(2368, [entry(21573, 21560)], {25001}), 25001)


if __name__ == '__main__':
    unittest.main()
