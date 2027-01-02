"""Tests of the units that Elixir code places. Run: python -I -m unittest discover -s tools/placement_check -v

The reading of the source needs `elixir` (ELIXIR names another command) and nothing compiled; those tests are skipped
without it. They use small sources written here.
"""

import os
import shlex
import shutil
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import placement_check as pc  # noqa: E402
import script_units  # noqa: E402
import units  # noqa: E402

ELIXIR = shutil.which(shlex.split(os.environ.get('ELIXIR') or 'elixir')[0])
CHALLENGES = '''
defmodule BezgelorWorld.Housing.PlugChallenges do
  @ring for step <- 0..1, x = step * 2.0, do: {7, {x, 1.0, 0.0}, 0.0}
  @layouts %{605 => [{6, {-1.0, 0.0, 0.5}, 0.0, %{display_info: 21_780}} | @ring]}
end
'''
PLUGS = '''
defmodule BezgelorWorld.Housing.Plugs do
  @seats %{700 => [{8, [{41, {1.0, 0.5, 2.0}, 0.35}]}]}
  @prop_units Map.new(@seats, fn {world, kinds} ->
                {world,
                 for {id, seats} <- kinds, {prop, offset, yaw} <- seats do
                   unit = %{creature_id: id, offset: offset, yaw: yaw}
                   Map.put(unit, :spawn, %{active_prop_id: prop})
                 end}
              end)
end
'''


@unittest.skipUnless(ELIXIR, 'needs elixir')
class Source(unittest.TestCase):
    def read(self, *scripts, files=None):
        lib = os.path.join(script_units.LIB, 'bezgelor_world')
        files = dict({'%s/housing/plug_challenges.ex' % lib: CHALLENGES, '%s/housing/plugs.ex' % lib: PLUGS}, **(files or {}))
        files.update({'%s/scripts/s%d.ex' % (lib, n): s for n, s in enumerate(scripts)})
        with tempfile.TemporaryDirectory() as root:
            for path, source in files.items():
                os.makedirs(os.path.dirname(os.path.join(root, path)), exist_ok=True)
                with open(os.path.join(root, path), 'w') as f:
                    f.write(source)
            return script_units.read(root)

    def script(self, body, use='map: 51', name='A'):
        return self.read('defmodule BezgelorWorld.Scripts.%s do\n  use BezgelorWorld.Script, %s\n%s\nend' % (name, use, body))

    def places(self, doc):
        return sorted((u['creature'], tuple(u['position'])) for u in doc['units'])

    def test_a_place_in_an_attribute_is_read_with_its_line_and_options(self):
        doc = self.script('  @at {1.0, 2.5, -3}\n  @unit 9_001\n'
                          '  def on_load(_ctx), do: [{:spawn, @unit, @at, tag: :x, keep_height: true, yaw: -@unit / 2}]')
        self.assertEqual(doc['units'], [{
            'file': script_units.LIB + '/bezgelor_world/scripts/s0.ex', 'line': 5, 'creature': 9001,
            'position': [1.0, 2.5, -3.0], 'plot': False, 'bound': {'map': [51]},
            'opts': {'keep_height': True, 'yaw': -4500.5}}])
        self.assertEqual(doc['open'], [])

    def test_a_loop_and_a_helper_place_each_of_their_units(self):
        doc = self.script('''
  @spots [{1.0, 2.0, 3.0}, {4.0, 5.0, 6.0}]
  def on_load(_ctx), do: for({at, i} <- Enum.with_index(@spots), do: {:spawn, 10 + i, at, tag: {:a, i}})
  def on_wake(_who, _ctx), do: Enum.map(@spots, &{:spawn, 20, &1, %{}})
  def on_login(_who, _ctx), do: [put(:left), put(:right)]
  defp put(side) do
    {x, y, z} = hd(@spots)
    {:spawn, 30, {x + aside(side), y, z}, []}
  end
  defp aside(:left), do: -1.0
  defp aside(_), do: 1.0''')
        self.assertEqual(self.places(doc), [(10, (1, 2, 3)), (11, (4, 5, 6)), (20, (1, 2, 3)), (20, (4, 5, 6)),
                                            (30, (0, 2, 3)), (30, (2, 2, 3))])

    def test_a_table_asked_with_an_unknown_key_gives_each_of_its_rows(self):
        doc = self.script('''
  @pods %{a: %{unit: 1, at: {1.0, 0.0, 0.0}}, b: %{unit: 2, at: {2.0, 0.0, 0.0}}}
  def on_timer(name, _data, _ctx) do
    pod = @pods[name]
    [{:spawn, pod.unit, pod.at, []}]
  end''')
        self.assertEqual(self.places(doc), [(1, (1, 0, 0)), (2, (2, 0, 0))])

    def test_a_place_known_only_while_the_server_runs_is_listed(self):
        doc = self.script('''
  def on_load(ctx), do: [{:spawn, 1, Context.owner(ctx).position, []}, {:spawn, 1, :self, []},
    {:spawn, 1, {1.0, 2.0, 3.0}, aboard: :ship}, {:spawn, 1, {:rand.uniform(), 2.0, 3.0}, []}]''')
        self.assertEqual(doc['units'], [])
        self.assertEqual([o['line'] for o in doc['open']], [4, 5], 'one entry for each line')

    def test_a_script_of_two_worlds_places_in_each_what_it_says_for_it(self):
        doc = self.script('  @at %{51 => {1.0, 0.0, 0.0}, 22 => {2.0, 0.0, 0.0}}\n'
                          '  def on_load(ctx), do: [{:spawn, 1, @at[ctx.world_id], []}]', use='map: [51, 22]')
        self.assertEqual(sorted((u['bound']['map'], u['position'][0]) for u in doc['units']), [([22], 2.0), ([51], 1.0)])

    def test_a_part_of_a_script_runs_where_the_script_does(self):
        doc = self.read('defmodule BezgelorWorld.Scripts.A do\n  use BezgelorWorld.Script, map: 3404\nend',
                        'defmodule BezgelorWorld.Scripts.A.Room do\n'
                        '  def go, do: [{:spawn, 1, {1.0, 2.0, 3.0}, []}]\nend')
        self.assertEqual([u['bound'] for u in doc['units']], [{'map': [3404]}])

    def test_the_units_of_the_housing_plugs_are_read_from_their_tables(self):
        doc = self.read('defmodule BezgelorWorld.Scripts.A do\n  use BezgelorWorld.Script, creature: [6]\n'
                        '  def go(area), do: [{:spawn, 1, PlugChallenges.place({1.0, 2.0, 3.0}, area), []}]\nend')
        self.assertEqual([(p['world'], p['creature'], p['position']) for p in doc['plugs']], [
            (605, 6, [-1.0, 0.0, 0.5]), (605, 7, [0.0, 1.0, 0.0]), (605, 7, [2.0, 1.0, 0.0]), (700, 8, [1.0, 0.5, 2.0])])
        self.assertEqual(doc['plugs'][0]['opts'], {'display_info': 21780, 'keep_height': True})
        self.assertEqual(doc['plugs'][3]['opts'], {'active_prop_id': 41, 'keep_height': True, 'yaw': 0.35})
        self.assertEqual([(u['plot'], u['position']) for u in doc['units']], [(True, [1.0, 2.0, 3.0])])

    def test_a_plug_table_that_can_no_longer_be_read_fails_loudly(self):
        path = script_units.LIB + '/bezgelor_world/housing/plugs.ex'
        with self.assertRaisesRegex(RuntimeError, 'prop_units can no longer be worked out'):
            self.read(files={path: PLUGS.replace('Map.new(@seats', 'Elsewhere.new(@seats')})


class Worlds(unittest.TestCase):
    HOMES = {5: [(22, [0.0, 0.0, 0.0])], 6: [(22, [0.0, 0.0, 0.0]), (51, [5000.0, 0.0, 0.0])]}

    def test_the_world_comes_from_what_the_script_is_bound_to(self):
        def worlds(bound, pos=(10.0, 0.0, 0.0)):
            return script_units.worlds(bound, pos, self.HOMES, {203: 22})
        self.assertEqual(worlds({'map': [3404]}), [3404])
        self.assertEqual(worlds({'public_event': [203]}), [22])
        self.assertEqual(worlds({'creature': [5]}, (9000.0, 0.0, 0.0)), [22], 'its creature stands in one world')
        self.assertEqual(worlds({'creature': [6]}), [22], 'the creature near the place')
        self.assertEqual(worlds({'creature': [6]}, (4990.0, 0.0, 0.0)), [51])
        self.assertEqual(worlds({'creature': [7]}), [])
        self.assertEqual(worlds({'quest': [1]}), [])

    def unit(self, **more):
        return dict({'file': 'apps/bezgelor_world/lib/bezgelor_world/scripts/a.ex', 'line': 3, 'creature': 1,
                     'position': [1.0, 2.0, 3.0], 'plot': False, 'bound': {'map': [51]}, 'opts': {}}, **more)

    def test_units_are_as_those_of_the_data_files(self):
        doc = {'units': [self.unit(opts={'keep_height': True, 'active_prop_id': 7}), self.unit(line=9, bound={'quest': [1]}),
                         self.unit(line=12, bound={'creature': [6]}, plot=True), self.unit(opts={'active_prop_id': True})],
               'plugs': [dict(self.unit(creature=6, opts={'display_info': 21780}), world=605)],
               'open': [{'file': 'apps/bezgelor_world/lib/bezgelor_world/tutorial.ex', 'line': 4, 'why': 's.at'}]}
        got, unseen = script_units.collect(doc, self.HOMES, {})
        self.assertEqual([(u['id'], u['world'], u['prop'], u['plot']) for u in got], [
            ('scripts/a.ex:3', 605, None, True), ('scripts/a.ex:3', 51, 7, False), ('scripts/a.ex:12', 605, None, True),
            ('scripts/a.ex:3', 51, None, False)])
        self.assertEqual(unseen, ['scripts/a.ex:9: world not known', 'tutorial.ex:4: s.at'])
        self.assertEqual([pc.not_judged(u) for u in got], [True, True, False, False],
                         'not the invisible man, nor a unit in place of a prop')
        self.assertTrue(got[1]['keep_height'])
        self.assertEqual(units.changed(got, got[1:]), got[:1])

    def test_a_plugs_unit_lies_in_the_cell_of_its_own_map(self):
        rows = {605: {'chunkBounds00': 23, 'chunkBounds01': 87, 'chunkBounds02': 24, 'chunkBounds03': 89, 'plugAverageHeight': 8192},
                1: {'chunkBounds02': 0}}
        got = script_units.lay_out([dict(world=605, pos=[1.0, 2.0, 3.0], plot=True), dict(world=1, pos=[1, 2, 3], plot=True),
                                    dict(world=605, pos=[1.0, 2.0, 3.0])], rows)
        self.assertEqual([u['pos'] for u in got], [[-32015.0, -1022.0, -29949.0], [1, 2, 3], [1.0, 2.0, 3.0]])

    def test_without_elixir_the_check_says_what_is_missing(self):
        with mock.patch.dict(os.environ, {'ELIXIR': '/nowhere/elixir'}), self.assertRaises(script_units.NoElixir):
            script_units.read(HERE)

    def test_the_report_counts_what_the_check_does_not_see(self):
        report = pc.render([], {}, set(), set(), 0.0, 'x', ['a.ex:1: at'])
        self.assertIn('does not see (1)', report)
        self.assertNotIn('does not see', pc.render([], {}, set(), set(), 0.0, 'x'))


if __name__ == '__main__':
    unittest.main()
