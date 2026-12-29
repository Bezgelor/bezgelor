"""Tests of check_tables.py. Run: python3 -I -m unittest discover -s tools/extract -p 'test_check_tables.py'"""

import contextlib
import io
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import check_tables  # noqa: E402

RIGHT = {
    'creature_auto_attacks.json': {'attacks': [{'ID': 13, 'spell4Id': 1}, {'ID': 3, 'family': 'A', 'spell4Id': 4699}]},
    'creature_display_attacks.json': {'attacks': [{'ID': 21308, 'spell4Id': 4699}]},
    'Spell4Aura.json': {'spell4aura': [{'ID': i, 'sharedCooldownUsesReduction': i % 2 == 0} for i in range(16513)] + [{'ID': 99999}]},
    'items.json': {'items': [{'id': 1447, 'color_set_id': 2}, {'id': 447, 'color_set_id': 319, 'display_type_id': 3},
                             {'id': 47492, 'color_set_id': 0, 'display_type_id': 5}]},
    'ItemColorSet.json': {'itemcolorset': [{'ID': i, 'dyeColorRampId00': 1} for i in range(341)]},
    'ItemDisplayDye.json': {'itemdisplaydye': [{'ID': i, 'itemColorSetId': 7 if i < 26 else 0} for i in range(40)]},
}


class CheckTables(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = folder.name
        for name, content in RIGHT.items():
            self.write(name, content)

    def write(self, name, content, **options):
        with open(os.path.join(self.dir, name), 'w', encoding='utf-8') as f:
            json.dump(content, f, **options)

    def run_it(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = check_tables.main(list(args or [self.dir]))
        return code, out.getvalue()

    def test_right_tables(self):
        code, out = self.run_it()
        self.assertEqual(code, 0, out)
        self.assertIn('The release can start', out)

    def test_the_layout_of_the_file_does_not_matter(self):
        self.write('items.json', RIGHT['items.json'], indent=2)
        self.write('ItemDisplayDye.json', RIGHT['ItemDisplayDye.json'], separators=(',', ':'))
        self.assertEqual(self.run_it()[0], 0)

    def test_each_table_of_an_older_extractor_stops_the_start(self):
        older = {
            'creature_auto_attacks.json': {'attacks': [{'ID': 3, 'spell4Id': 2605}]},
            'creature_display_attacks.json': {'attacks': [{'ID': 21308, 'spell4Id': 2605}]},
            'Spell4Aura.json': {'spell4aura': [{'ID': 1}]},
            'items.json': {'items': [{'id': 447}, {'id': 47492}]},
            'ItemColorSet.json': {'itemcolorset': []},
            'ItemDisplayDye.json': {'itemdisplaydye': [{'ID': 1, 'dyeChannelFlags': 7}]},
        }
        for name, content in older.items():
            with self.subTest(name):
                self.write(name, content)
                code, out = self.run_it()
                self.assertEqual(code, 1)
                self.assertIn('DO NOT START THE RELEASE', out)
                self.assertIn('WRONG  ' + name, out)
                self.assertRegex(out, r'--only \S')
                self.write(name, RIGHT[name])

    def test_a_missing_or_broken_table_stops_the_start(self):
        os.remove(os.path.join(self.dir, 'ItemColorSet.json'))
        self.assertEqual(self.run_it()[0], 1)
        self.write('ItemColorSet.json', RIGHT['ItemColorSet.json'])
        with open(os.path.join(self.dir, 'Spell4Aura.json'), 'wb') as f:
            f.write(b'\xff\xfe')
        self.assertEqual(self.run_it()[0], 1)

    def test_a_parsed_copy_from_before_the_new_table_stops_the_start(self):
        os.mkdir(os.path.join(self.dir, '.cache'))
        table = os.path.join(self.dir, 'Spell4Aura.json')
        cached = os.path.join(self.dir, '.cache', 'Spell4Aura.etf')
        open(cached, 'wb').close()
        now = os.stat(table).st_mtime
        # written an hour ago from the table before; the new one was copied just now with its own, older time
        os.utime(cached, (now - 3600, now - 3600))
        os.utime(table, (now - 7200, now - 7200))
        code, out = self.run_it()
        self.assertEqual(code, 1, out)
        self.assertIn('touch Spell4Aura.json', out)
        os.utime(table)
        self.assertEqual(self.run_it()[0], 0)
        # a copy the server wrote from this very table is right
        os.utime(cached, (now + 3600, now + 3600))
        self.assertEqual(self.run_it()[0], 0)

    def test_wrong_use(self):
        self.assertEqual(self.run_it('/no/such/folder')[0], 2)
        self.assertEqual(self.run_it('--help')[0], 2)


if __name__ == '__main__':
    unittest.main()
