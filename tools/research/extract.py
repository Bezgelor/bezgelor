import sys, json, pickle
sys.path.insert(0, __import__('os').path.join(__import__('os').path.dirname(__import__('os').path.abspath(__file__)), '..', 'tbl_extractor'))
from tbl_extractor import TblExtractor
from language_extractor import LanguageExtractor
D = __import__('os').path.join(__import__('os').environ.get('WILDSTAR_DATA', __import__('os').path.join(__import__('os').environ.get('XDG_DATA_HOME') or __import__('os').path.expanduser('~/.local/share'), 'bezgelor', 'client-data')), 'DB') + '/'
S = __import__('os').environ.get('RESEARCH_CACHE', __import__('os').path.join(__import__('os').path.dirname(__import__('os').path.abspath(__file__)), '.cache')) + '/'
tabs = ['World', 'WorldZone', 'WorldLocation2', 'InstancePortal', 'Creature2', 'Spell4', 'Spell4Base',
        'Spell4Effects', 'Spell4Telegraph', 'TelegraphDamage', 'PublicEvent', 'PublicEventObjective',
        'MatchingGameMap', 'MatchingGameType', 'MatchingMapPrerequisite', 'Creature2Difficulty',
        'Creature2Tier', 'Creature2ArcheType', 'TargetGroup', 'MapZone', 'MapZonePOI', 'Creature2Action',
        'Creature2ActionSet', 'Creature2ActionText', 'PublicEventStatDisplay', 'PublicEventCustomStat',
        'Achievement', 'LiveEvent', 'Prerequisite', 'Quest2', 'SpellCoolDown', 'Spell4Thresholds',
        'Spell4SpellTypes', 'Spell4Visual', 'Spell4VisualGroup', 'UnitProperty2', 'Spell4Tag',
        'PublicEventTeam', 'WorldSocket', 'ZoneCompletion', 'Creature2Affiliation', 'Item2', 'VeteranTier',
        'SpellEffectType', 'Spell4EffectGroupList', 'MapZoneWorldJoin', 'Spell4CCConditions', 'CCStates', 'SpellPhase',
        'Spell4AoeTargetConstraints']
out = {}
for t in tabs:
    try:
        out[t] = TblExtractor(D + t + '.tbl').extract()
        print(t, len(out[t]))
    except Exception as e:
        print('FAIL', t, e)
out['text'] = LanguageExtractor(__import__('os').path.join(__import__('os').environ.get('WILDSTAR_DATA', __import__('os').path.join(__import__('os').environ.get('XDG_DATA_HOME') or __import__('os').path.expanduser('~/.local/share'), 'bezgelor', 'client-data')), 'lang', 'en-US.bin')).extract()
print('text', len(out['text']))
__import__('os').makedirs(S, exist_ok=True)
pickle.dump(out, open(S + 'tbl.pkl', 'wb'))
