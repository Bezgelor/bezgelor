#!/usr/bin/env python3
"""The rules the patch notes state, each with its date and address, beside what the server does (#216).

    python3 -I tools/ground_truth/patch_rules.py           # writes docs/research/2026-12-30-patch-note-rules.md
    python3 -I tools/ground_truth/patch_rules.py --check   # fails when the page is stale or a quote is not on its page

`RULES` is a curated list: what a patch note says about creatures, threat, evading, respawns, loot, vendors and
instances. Numbers of one boss fight are in guide_facts.py. Each row has a short `quote` that must stand on the cached page
(tools/ground_truth/harvest.py pages; $GT_CACHE). Without the cache the tool still writes the page and says that it
checked no quote. A patch note tells what changed on its day; a later one can change it again, so the newest wins.

The state of a row, compared with the code and docs/design/designed-values.md by hand:

  as stated   the server does this
  differs     the server does something else
  open        nobody has compared it yet, or the server has no such rule
"""
import argparse
import collections
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gt_common as gt  # noqa: E402
import guide_facts  # noqa: E402

PAGE = os.path.join(gt.ROOT, 'docs', 'research', '2026-12-30-patch-note-rules.md')
STATES = ('as stated', 'differs', 'open')
TOPICS = ('Respawn and corpses', 'Threat, evading and defence', 'Who gets the loot', 'What drops', 'Vendors', 'Instances', 'Paths and holdouts')

# page id -> (cache folder, date, address); those of guide_facts.PAGE_META are read from there
PAGES = {
    'patch-2014-06-20-build-6745': ('dulfy', '2014-06-20', 'http://dulfy.net/2014/06/20/wildstar-build-6745-june-20-patch-notes'),
    'patch-2014-07-01-strain': ('dulfy', '2014-07-01', guide_facts.PAGE_META['patch-2014-07-01-strain'][1]),
    'patch-2014-07-15': ('dulfy', '2014-07-15', 'http://dulfy.net/2014/07/15/wildstar-patch-notes-july-15'),
    'patch-2014-07-16': ('dulfy', '2014-07-16', guide_facts.PAGE_META['patch-2014-07-16'][1]),
    'patch-2014-07-31-sabotage': ('dulfy', '2014-07-31', 'http://dulfy.net/2014/07/31/wildstar-drop-2-sabotage-patch-notes'),
    'patch-2014-09-11': ('fandom', '2014-09-11', 'https://wildstar.fandom.com/wiki/Patch_09/11/2014'),
    'patch-2015-05-05': ('fandom', '2015-05-05', guide_facts.PAGE_META['patch-2015-05-05'][1]),
    'patch-2015-06-02': ('fandom', '2015-06-02', guide_facts.PAGE_META['patch-2015-06-02'][1]),
    'patch-2015-09-29-reloaded': ('fandom', '2015-09-29', guide_facts.PAGE_META['patch-2015-09-29-reloaded'][1]),
    'patch-2015-10-21': ('fandom', '2015-10-21', guide_facts.PAGE_META['patch-2015-10-21'][1]),
    'patch-2015-12-09': ('fandom', '2015-12-09', 'https://wildstar.fandom.com/wiki/Patch_12/09/2015'),
    'patch-2016-08-31': ('fandom', '2016-08-31', guide_facts.PAGE_META['patch-2016-08-31'][1]),
    'patch-2017-03-08': ('fandom', '2017-03-08', guide_facts.PAGE_META['patch-2017-03-08'][1]),
}

# (topic, page id, what the note says, quote, state, where or why)
RULES = [
    ('Respawn and corpses', 'patch-2014-07-01-strain', 'A world boss nobody defeats (Kraggar) stands for a week, then resets.',
     'remain up until defeated or 1 week has passed', 'as stated', '`Scripts.WorldBoss`, the week for all thirteen'),
    ('Respawn and corpses', 'patch-2015-05-05', 'Project: Mutt, a group boss of Western Grimvault, comes back after 30 to 60 seconds, before after 4 to 6 minutes.',
     'has a respawn timer hastened from 4-6 minutes to 30-60 seconds', 'as stated', '`designed_spawns.json`, creature 47597: 60 s'),
    ('Respawn and corpses', 'patch-2015-09-29-reloaded', 'The Eradicator Warbot of "Warbot Worries" comes back after 30 seconds; its corpse lies for 20.',
     "corpse despawn time to 20 seconds", 'open', 'the general rule (half the respawn, 30 s at most) would give 15 s; the unit of the Arkship was not compared'),
    ('Respawn and corpses', 'patch-2014-07-31-sabotage', 'A cluster of units comes back whole when players killed a part of it and then died.',
     'respawn correctly if Players partially kill the cluster, then wipe', 'open', 'said of dungeons'),
    ('Respawn and corpses', 'patch-2015-09-29-reloaded', 'The rare Old Scrappy comes back after every kill.',
     'preventing Old Scrappy from respawning after the first time', 'as stated', '`Zone.Respawn`: every open-world spawn does'),
    ('Threat, evading and defence', 'patch-2014-07-31-sabotage', 'An absorb makes half the threat.',
     'Reduced the threat caused by Absorption effects by 50%', 'as stated', 'combat audit, row 37'),
    ('Threat, evading and defence', 'patch-2015-10-21', 'The extra strike of a Multi-Hit counts for the threat.',
     'Multihits will now be properly factored into threat generation', 'as stated', '`Spell.DamageCalculator.land/2` adds it to the damage the threat is made of'),
    ('Threat, evading and defence', 'patch-2015-09-29-reloaded', 'A creature that evades has all its cooldowns cleared.',
     "All cooldowns on NPC's should now be properly being cleared on evasion", 'as stated', 'combat audit, row 48'),
    ('Threat, evading and defence', 'patch-2015-09-29-reloaded', 'A pet that is Passive never draws creatures; one that is Defensive only while its owner fights them.',
     'Player Pets will never be aggro', 'as stated', 'combat audit, row 68: no pet draws them'),
    ('Threat, evading and defence', 'patch-2015-09-29-reloaded', 'A creature can notice a player first and attack only when the player stays near for too long (Big Graw).',
     'will aggro players that hang out in his aware radius for too long', 'differs', 'combat audit, row 41: a creature attacks at once'),
    ('Threat, evading and defence', 'patch-2015-09-29-reloaded', 'A walking creature keeps its path when a player it chased goes into stealth.',
     'will no longer have their paths interrupted when a player stealths', 'open', ''),
    ('Threat, evading and defence', 'patch-2014-07-15', 'Housing and Renown Flasks make no threat.',
     'Flasks no longer generate threat when used', 'open', ''),
    ('Threat, evading and defence', 'patch-2014-09-11', "Using a Settler's Campfire makes no great threat.",
     'The campfire will no longer generate massive amounts of threat', 'open', ''),
    ('Threat, evading and defence', 'patch-2015-05-05', "A Soldier's Frag Grenade makes a neutral creature attack.",
     'now causes aggro when used on neutral creatures', 'open', ''),
    ('Threat, evading and defence', 'patch-2015-05-05', 'A mount is held by a tether as its rider is.',
     'Mounts will now be affected by tether', 'open', ''),
    ('Who gets the loot', 'patch-2014-07-31-sabotage', 'A pack of rares gives its loot only when all of it is dead.',
     'Rare mob packs will no longer drop loot until the entire group has been killed', 'open', 'the server has no rule for a pack'),
    ('Who gets the loot', 'patch-2015-06-02', "The loot is shared as ever when a pet strikes the last blow.",
     'Loot distributes properly if a pet gets the killing blow', 'open', ''),
    ('Who gets the loot', 'patch-2015-05-05', 'Creatures that another creature calls up give no loot, and some no experience.',
     'will no longer drop loot or grant XP when summoned by World Boss Zoetic', 'as stated', 'designed-values, "no loot at all": `Zone.Summons`'),
    ('Who gets the loot', 'patch-2014-07-01-strain', 'What trash in dungeons and raids drops is for the group to roll on, not for one player.',
     'instead of being available to the group to roll on', 'as stated', "the group's loot rules (designed-values, \"A new group's loot rules\")"),
    ('Who gets the loot', 'patch-2016-08-31', 'Reputation comes with the kill, not with picking up the loot.',
     'Reputation gains will no longer require interaction with the loot vacuum', 'as stated', 'designed-values, "Kill reputation"'),
    ('What drops', 'patch-2014-07-16', 'The bosses of three dungeons drop at least two items on normal.',
     'will now drop at least 2 items, instead of 1, when defeated', 'open', ''),
    ('What drops', 'patch-2014-07-16', 'A medal adds rolls: bronze one on a table of the whole instance, silver two, gold three, beside one on the last boss.',
     'Gold Medal: 1 roll on the final boss table, 3 rolls on an instance-wide loot table', 'open', ''),
    ('What drops', 'patch-2015-05-05', "Creatures of Genetic Archives and Datascape don't draw from the world's loot.",
     'no longer pull from World Loot tables', 'open', ''),
    ('What drops', 'patch-2015-09-29-reloaded', "Items that unlock an AMP or an ability drop nowhere in the world or from bosses, and no vendor has them.",
     'Removed all Amp Ability Unlock items from world loot, bosses, and vendors', 'open', ''),
    ('What drops', 'patch-2015-10-21', 'AMP and Ability Points drop more seldom in the world than they did right after Reloaded.',
     'AMP and Ability Points were dropping far too frequently in the world', 'open', 'the note gives no rate'),
    ('What drops', 'patch-2015-05-05', "Cloth and Survivalist materials drop from creatures of a fitting level only.",
     'Cloth materials dropped from creatures with inappropriate levels', 'open', ''),
    ('Threat, evading and defence', 'patch-2015-09-29-reloaded', "All of a creature's base mitigation comes from its armor, none from resistances.",
     'Creatures now gain all of their base mitigation from Armor Rating', 'open', ''),
    ('Vendors', 'patch-2015-10-21', "Runecrafting Bags can't be sold to a vendor.",
     'Runecrafting Bags can no longer be sold to vendors', 'as stated', '`BezgelorWorld.Vendor`'),
    ('Vendors', 'patch-2014-06-20-build-6745', 'A riding skill is bought as a licence to be used, not learned on the spot.',
     'are no longer learned immediately after purchasing them', 'open', ''),
    ('Instances', 'patch-2015-12-09', 'Raid lockouts end on Wednesday.',
     'adjusted to match our new maintenance window on Wednesdays', 'as stated', '`Instances.Rules`: Wednesday, 10:00 UTC'),
    ('Instances', 'patch-2014-07-31-sabotage', "A raid boss's challenge pays its loot only when the room's event is done.",
     'Centrifuge Challenge loot will no longer be awarded until the event room is complete', 'open', ''),
    ('Instances', 'patch-2017-03-08', 'Some challenges of raid bosses drop loot when they are done, the Immortal ones none.',
     'Loot will now drop upon completion of certain boss challenges', 'open', ''),
    ('Paths and holdouts', 'patch-2014-07-31-sabotage', "A holdout's time for an enemy that evades starts when it begins to evade, not when it is back.",
     'will now start as soon as the enemy begins evading', 'open', 'no holdout script reads an evade'),
    ('Paths and holdouts', 'patch-2014-07-31-sabotage', 'Many SWAT weapons take one Interrupt Armor.',
     'Many SWAT weapons now destroy one Interrupt Armor', 'open', ''),
    ('Paths and holdouts', 'patch-2014-07-31-sabotage', 'Creatures of a higher level count for "SURVEY: Malgrave Anthropology" too.',
     'Higher level creatures now count toward the mission', 'open', ''),
    ('Paths and holdouts', 'patch-2015-09-29-reloaded', "A scan makes the webwood spiders attack nobody.",
     'webwood spiders no longer aggro when scanned by a scientist', 'open', ''),
]


def problems(rules, pages, text_of):
    """What is wrong with the list: an unknown topic, page or state, a quote too long, one twice, or not on its page.
    `text_of(page id)` is the page's text, or None when it is not cached. -> (problems, quotes checked)."""
    found, checked, seen = [], 0, set()
    for topic, page_id, _says, quote, state, where in rules:
        name = '%s, "%s"' % (page_id, quote)
        if topic not in TOPICS or state not in STATES or page_id not in pages:
            found.append('%s: unknown topic, state or page' % name)
            continue
        if state != 'open' and not where:
            found.append('%s: say where the server does it' % name)
        if (page_id, quote) in seen:
            found.append('%s: listed twice' % name)
        if len(quote.split()) > 18:
            found.append('%s: a short quote is enough' % name)
        seen.add((page_id, quote))
        text = text_of(page_id)
        if text is not None:
            checked += 1
            if normal(quote) not in normal(text):
                found.append('%s: not on the page' % name)
    return found, checked


def normal(text):
    """Text to compare: the page's typographic quotes, spaces and case do not matter."""
    text = text.replace('\u2019', "'").replace('\u2018', "'").replace('\u2013', '-')
    return re.sub(r'\s+', ' ', text).strip().lower()


def cached_text(page_id):
    return guide_facts.page_text(PAGES[page_id][0], page_id)[0]


def page(rules, pages):
    states = collections.Counter(r[4] for r in rules)
    L = ['# Rules the patch notes state (#216)', '',
         'Generated by `tools/ground_truth/patch_rules.py`; change the list there, not this page.', '',
         'WildStar\'s patch notes say in prose how retail behaved: when a unit comes back, what makes threat, who gets the loot. This',
         'page lists those rules with their dates, in the project\'s words with a short quote, beside what the server does. It was',
         'read from the %d notes the archive has copies of that hold such a rule; numbers of single boss fights are in the' % len({r[1] for r in rules}),
         '[reconciliation](../community/ground-truth-reconciliation.md). A note tells what changed on its day, and a later one can',
         'change it again.', '',
         '%d rules: %s.' % (len(rules), ', '.join('%d %s' % (states[s], s) for s in STATES if states[s])), '',
         '* **as stated**: the server does this; the last column says where.',
         '* **differs**: the server does something else.',
         '* **open**: not compared yet, or the server has no such rule. A place to start from, not a known fault.', '']
    for topic in TOPICS:
        rows = [r for r in rules if r[0] == topic]
        if not rows:
            continue
        L += ['## ' + topic, '', '| Date | Rule | Quote | Server | Where |', '|---|---|---|---|---|']
        for _topic, page_id, says, quote, state, where in sorted(rows, key=lambda r: (pages[r[1]][1], r[3])):
            L.append('| [%s](%s) | %s | "%s" | %s | %s |' % (pages[page_id][1], pages[page_id][2], says, quote, state, where or '-'))
        L.append('')
    return '\n'.join(L)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--check', action='store_true', help='fail when the page is stale or a quote is not on its page')
    args = ap.parse_args(argv)
    found, checked = problems(RULES, PAGES, cached_text)
    for p in found:
        print('patch_rules: ' + p, file=sys.stderr)
    print('patch_rules: %d of %d quotes checked on the cached pages' % (checked, len(RULES)), file=sys.stderr)
    if found:
        return 1
    text = page(RULES, PAGES)
    if args.check:
        old = open(PAGE, encoding='utf8').read() if os.path.isfile(PAGE) else ''
        if old != text:
            print('patch_rules: %s is stale; run the tool' % os.path.relpath(PAGE, gt.ROOT), file=sys.stderr)
            return 1
        return 0
    with open(PAGE, 'w', encoding='utf8') as f:
        f.write(text)
    print('wrote %s: %d rules' % (os.path.relpath(PAGE, gt.ROOT), len(RULES)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
