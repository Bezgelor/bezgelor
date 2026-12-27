"""The `@stated_units` of `BezgelorData.UnitNameGroups`, for the tools that need the creatures of a TargetGroup.

One reader for all of them, so that the server and the tools have one list. It is a library: it prints nothing and
writes nothing. Standard library only.
"""
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
UNIT_NAME_GROUPS = os.path.join(ROOT, 'apps', 'bezgelor_data', 'lib', 'bezgelor_data', 'unit_name_groups.ex')


def stated_units():
    """TargetGroup id -> the creatures that take the place of its members: the `@stated_units` of
    BezgelorData.UnitNameGroups, read from the module so that the server and this tool have one list. With the
    members themselves, seven units of other content stood at the marker of Xenophobia (7896: group 7090 lists a
    Dominion Scientist, a Turbine Engine and the troopers of quest 8945)."""
    with open(UNIT_NAME_GROUPS) as f:
        block = re.search(r'^  @stated_units %\{\n(.*?)^  \}', f.read(), re.S | re.M)
    if not block:
        sys.exit('no @stated_units in %s' % UNIT_NAME_GROUPS)
    rows = re.sub(r'\s+', '', re.sub(r'#.*', '', block.group(1)))
    entry = r'(\d[\d_]*)=>\[((?:\d[\d_]*(?:,\d[\d_]*)*)?)\]'
    # Anything but plain numbers in there (a range, an attribute, a sum of lists) would be read wrong without a word.
    if not re.fullmatch('%s(?:,%s)*,?' % (entry, entry), rows):
        sys.exit('@stated_units in %s is not a plain table of `id => [ids]`' % UNIT_NAME_GROUPS)
    return {int(gid): [int(i) for i in ids.split(',') if i] for gid, ids in re.findall(entry, rows)}
