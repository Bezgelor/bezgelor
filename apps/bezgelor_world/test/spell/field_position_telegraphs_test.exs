defmodule BezgelorWorld.Spell.FieldPositionTelegraphsTest do
  @moduledoc """
  A player's Multiphase cast keeps its field rows (TelegraphDamage targetTypeFlags 0x8) where the cast
  began, with the client's tables.

  Tier 8 Bum Rush casts 58512: five phases (0, 266, 377, 488 and 599 ms), a 20 m ForcedMove in phase 1
  and a Snare in phases 1 to 4 on the foes in that phase's segment. The segments (TelegraphDamage 724,
  1767, 1768, 14940, one per phase) are 5 m long and lie 0, 5, 10 and 15 m ahead. The move
  takes the caster to the end of the rush before the last three are placed.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, CastMethod, PlayerProperties}

  @bum_rush_t8 59_120
  @rush 58_512
  @fissure_wave 41_844
  @shred 38_767

  @pos {100.0, 0.0, 100.0}
  @snare 21

  defp player(class) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 5_000,
      max_health: 5_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 50) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: class,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp foe(n, position) do
    %{
      guid: 0x4000_0000 + n,
      type: :creature,
      entity_type: 0,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 50_000,
      max_health: 50_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{}
    }
  end

  # `along` m ahead of where the caster starts, `side` m to one side.
  defp at(along, side \\ 0.0) do
    @pos
    |> Telegraph.point_for_telegraph(:math.pi() / 2, along)
    |> Telegraph.point_for_telegraph(0.0, side)
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        lo, _hi -> lo
      end
    }
  end

  # Runs every phase of `spell4_id`, moving the caster as its own ForcedMove does, and to `walk` (when
  # given) after the first phase. `{phase, action}` in order.
  defp phases(spell4_id, unit, foes, walk \\ nil) do
    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: false}, unit, 0)

    [id] = for {:schedule, _, id} <- actions, do: id
    {:ok, spell4} = Store.get(:spells, spell4_id)

    {_, _, done} =
      Enum.reduce(CastMethod.schedule(spell4, 0).steps, {caster, unit, []}, fn step,
                                                                               {caster, unit,
                                                                                done} ->
        {caster, actions} = Caster.execute(caster, id, unit, step.at, world(foes))
        moved = for {:forced_move, guid, to} <- actions, guid == unit.guid, do: to
        to = List.last(moved) || walk || unit.position
        {caster, %{unit | position: to}, done ++ Enum.map(actions, &{step.phase, &1})}
      end)

    done
  end

  defp snared_in(done, foe),
    do:
      for({phase, {:apply_aura, guid, %{cc_state: @snare}}} <- done, guid == foe.guid, do: phase)

  defp hurt_in(done, foe),
    do: for({phase, {:damage, guid, _, _}} <- done, guid == foe.guid, do: phase)

  test "the data: Bum Rush's segments are field rows, one per phase, along the 20 m its phase 1 moves" do
    segments =
      for %{targetTypeFlags: 8, telegraphDamageFlags: 576} = td <-
            Store.get_spell4_telegraphs(@rush),
          do: td

    assert Enum.sort(for td <- segments, do: {td.phaseFlags, td.zPositionOffset, td.param02}) ==
             [{2, 0.0, 5.0}, {4, 5.0, 5.0}, {8, 10.0, 5.0}, {16, 15.0, 5.0}]

    assert [%{phaseFlags: 2}] =
             for(%{effectType: 0x03} = e <- Store.get_spell4_effects(@rush), do: e)
  end

  test "Bum Rush Snares a foe in each segment of its path, each in that segment's phase" do
    foes = for {d, n} <- Enum.with_index([2.5, 7.5, 12.5, 17.5], 1), do: foe(n, at(d))
    done = phases(@rush, player(1), foes)

    assert Enum.map(foes, &snared_in(done, &1)) == [[1], [2], [3], [4]]
  end

  test "Bum Rush Snares nobody past its end or beside its lane" do
    past = for {d, n} <- Enum.with_index([22.5, 27.5, 32.5, 37.5], 1), do: foe(n, at(d))
    beside = for {d, n} <- Enum.with_index([2.5, 12.5, 22.5], 10), do: foe(n, at(d, 8.0))
    done = phases(@rush, player(1), past ++ beside)

    assert Enum.flat_map(past ++ beside, &snared_in(done, &1)) == []
  end

  test "a foe where two segments meet is taken once in each of the two phases, not in every phase" do
    between = foe(1, at(5.0))
    assert snared_in(phases(@rush, player(1), [between]), between) == [1, 2]
  end

  test "Fissure's waves stay where the Medic cast them when the Medic walks off" do
    assert [_ | _] = rows = Store.get_spell4_telegraphs(@fissure_wave)
    assert Enum.any?(rows, &(&1.targetTypeFlags == 8))

    foes = for n <- 1..12, do: foe(n, at(n * 1.0))
    still = phases(@fissure_wave, player(4), foes)
    walked = phases(@fissure_wave, player(4), foes, at(0.0, 40.0))

    hits = fn done -> Enum.map(foes, &hurt_in(done, &1)) end

    assert Enum.any?(List.flatten(hits.(still)), &(&1 > 0)),
           "a later wave hits: #{inspect(hits.(still))}"

    assert hits.(walked) == hits.(still)
  end

  test "a row on the caster still follows them, and an every-phase row still hits in every phase (Shred)" do
    assert Enum.all?(Store.get_spell4_telegraphs(@shred), &(&1.targetTypeFlags != 8))
    [near_start, near_end] = foes = [foe(1, at(2.0)), foe(2, at(2.0, 40.0))]

    assert hurt_in(phases(@shred, player(5), foes), near_start) == [0, 1, 2]

    walked = phases(@shred, player(5), foes, at(0.0, 40.0))
    assert hurt_in(walked, near_start) == [0]
    assert hurt_in(walked, near_end) == [1, 2]
  end

  test "Bum Rush snares a foe near a joint of its segments once" do
    for d <- [3.0, 4.4, 5.6, 9.4, 10.6, 14.4, 15.6] do
      foe = foe(1, at(d))
      assert [_once] = snared_in(phases(@rush, player(1), [foe]), foe), "#{d} m"
    end
  end

  test "in a zone, a tier 8 Bum Rush leaves one Snare on each foe it passes and none past its end" do
    {zone, world_id} = start_zone()
    start = {1000.0, 10.0, 1000.0}
    guid = enter_player(zone, 56_291_101, level: 50, position: start)

    [first, second, third, last, past] =
      for d <- [3.0, 7.5, 12.5, 17.0, 27.0],
          do: spawn_creature(world_id, ahead(start, 0.0, d), level: 50, health: 50_000_000)

    snares = fn foe ->
      for a <- Map.values(Map.get(creature(zone, foe), :auras) || %{}),
          a.spell4_id == @rush,
          do: {a.cc_state, a.duration}
    end

    cast(zone, guid, {:spell4, @bum_rush_t8})
    # The last segment is the last phase: nothing of the rush is left to land after it.
    eventually(fn -> snares.(last) != [] or snares.(past) != [] end)

    assert Enum.map([first, second, third, last], snares) == List.duplicate([{@snare, 3_000}], 4)
    assert snares.(past) == []
    assert_in_delta Telegraph.distance(start, player(zone, guid).position), 20.0, 0.6
  end
end
