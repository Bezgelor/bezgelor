#!/usr/bin/env python3
"""Are the extracted tables in a data directory the ones this release reads?

A server starts with tables of an older extractor too, and then behaves as before the change that needed the new ones.
Run this on the server after copying the tables and before the new release starts. It changes nothing.

    python3 -I check_tables.py /var/lib/bezgelor/<instance>/data

Exit 0: every table is right. Exit 1: at least one is not, do not start the release. Exit 2: wrong use.

Needs Python 3.8 and nothing else, so the file can be copied to a server alone.
"""

import json
import os
import re
import sys

# Client build 16042. Each check: the file, what it counts or reads, the expected value, and the name that
# extract_game_data.py takes after `--only`.
CHECKS = [
    ('creature_auto_attacks.json', "the attack of model 3 (an Aggressor's own)", lambda t: row(t, 3).get('spell4Id'), 4699,
     'CreatureAutoAttacks'),
    ('creature_display_attacks.json', "the attack of display 21308 (an Aggressor's own)",
     lambda t: row(t, 21308).get('spell4Id'), 4699, 'CreatureDisplayAttacks'),
    ('Spell4Aura.json', 'spells that say whether cooldown reduction counts', lambda t: count(t, 'sharedCooldownUsesReduction'),
     16513, 'Spell4Aura'),
    ('items.json', 'the color set of item 447', lambda t: row(t, 447).get('color_set_id'), 319, 'Item2.tbl'),
    ('items.json', "the slot of item 47492's own model", lambda t: row(t, 47492).get('display_type_id'), 5, 'Item2.tbl'),
    ('ItemColorSet.json', 'color sets', lambda t: count(t, 'dyeColorRampId00'), 341, 'ItemColorSet.tbl'),
    ('ItemDisplayDye.json', 'models with a color set', lambda t: len(re.findall(r'"itemColorSetId":\s*[1-9]', t)), 26,
     'ItemDisplayDye'),
]


def row(text, row_id):
    """The first flat row with this id, read without parsing the whole file (items.json has 45 MB)."""
    for found in re.finditer(r'\{[^{}]*?"(?:ID|id)":\s*%d\b[^{}]*\}' % row_id, text):
        return json.loads(found.group())
    return {}


def count(text, key):
    return len(re.findall(r'"%s":' % re.escape(key), text))


def check(data_dir, checks=CHECKS):
    """[(file, problem, name for --only)]; prints a line for each check."""
    problems, texts = [], {}
    for name, what, read, expected, only in checks:
        path = os.path.join(data_dir, name)
        try:
            if name not in texts:
                with open(path, encoding='utf-8') as f:
                    texts[name] = f.read()
            found = read(texts[name])
        except (OSError, ValueError) as error:
            problems.append((name, 'cannot be read (%s)' % error, only))
            print('WRONG  %s: cannot be read (%s)' % (name, error))
            continue
        if found == expected:
            print('ok     %s: %s: %s' % (name, what, found))
        else:
            problems.append((name, '%s: %s, expected %s' % (what, found, expected), only))
            print('WRONG  %s: %s: %s, expected %s' % (name, what, found, expected))
    for name in dict.fromkeys(c[0] for c in checks):
        if hidden_by_cache(data_dir, name):
            problems.append((name, 'an older copy in .cache would be used', None))
            print('WRONG  %s: its parsed copy in .cache is from before it was copied here, and would be used' % name)
    return problems


def hidden_by_cache(data_dir, name):
    """The server reads .cache/<name>.etf instead of the file while that is not older than the file's time. A file copied
    with its old time (rsync -a) is therefore not read. The time of the copy itself shows in ctime."""
    try:
        file = os.stat(os.path.join(data_dir, name))
        cached = os.stat(os.path.join(data_dir, '.cache', os.path.splitext(name)[0] + '.etf'))
    except OSError:
        return False
    return int(cached.st_mtime) >= int(file.st_mtime) and file.st_ctime > cached.st_mtime


def main(argv):
    if len(argv) != 1 or argv[0].startswith('-') or not os.path.isdir(argv[0]):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    problems = check(argv[0])
    if not problems:
        print('\nAll tables are right. The release can start.')
        return 0
    print('\nDO NOT START THE RELEASE: %d problem%s.' % (len(problems), '' if len(problems) == 1 else 's'))
    again = list(dict.fromkeys(only for _, _, only in problems if only))
    if again:
        print('Write these tables again with the extractor of this release and copy them here:')
        print('  python3 -I tools/tbl_extractor/extract_game_data.py "<unpacked>/DB" "<output dir>" --only ' + ' '.join(again))
    print('After copying: touch ' + ' '.join(dict.fromkeys(name for name, _, _ in problems)))
    return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
