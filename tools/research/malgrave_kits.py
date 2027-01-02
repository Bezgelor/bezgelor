"""Trash kits of the Malgrave Trail from the archived Jabbithole ability lists (Level 2).

A creature of the adventure has one Creature2 row for both difficulties, so a kit binds to one id; veteran-only abilities that the veteran page adds
are played on veteran (the encounter binds once and goes by the run's difficulty, `EncounterSpec.for_run/2`). The kit's slug is the creature's name with the page's zone suffix: `-24` is "The Malgrave Trail".
"""
import re

from malgrave_common import *  # noqa: F401,F403
from malgrave_common import cname, ids, JH  # noqa: E402
from crimelords_common import ph  # noqa: E402
from crimelords_kits import kit  # noqa: E402,F401
from crimelords_jh import ABIL  # noqa: E402


def slug_of(cid):
    name = re.sub(r'\{[a-z]:[^}]*\}', '', cname(cid)).strip()
    s = name.lower().replace("'", '').replace('’', '')
    s = re.sub(r'[^a-z0-9]+', '-', s).strip('-')
    return s + '-24'


# names whose page carries another name (Jabbithole renamed the creature after the Creature2 row)
SLUG_ALIAS = {19516: 'blisterbone-freak-24', 19777: 'blisterbone-freak-24', 44800: 'blisterbone-freak-24', 20598: 'blisterbone-pariah-24', 44803: 'blisterbone-pariah-24',
              19471: 'sandyhive-combguard-24', 20470: 'sandyhive-combguard-24'}


def kit_for(cid, **kw):
    """A kit for a hostile creature whose archived page lists abilities; None when no page does."""
    slug = SLUG_ALIAS.get(cid, slug_of(cid))
    if not slug or slug not in ABIL:
        return None
    vet = slug + '-veteran'
    return kit('mg-%d' % cid, cname(cid), ids(cid), slug, vet if vet in ABIL else None,
               note='Creature2 %d "%s"; ability list: the archived Jabbithole page %s (reference), spells and telegraphs from the Spell4 rows (derived); first casts and repeats are ours (guess)'
                    % (cid, re.sub(r'\{[a-z]:[^}]*\}', '', cname(cid)), slug), **kw)
