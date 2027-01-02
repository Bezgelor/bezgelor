defmodule BezgelorWorld.Spell.LateHitTest do
  @moduledoc """
  Attacks of creatures that strike after the client has taken their red away (`TelegraphRows.red_ends/2`): a late hit takes who
  stood in the red as it vanished and still stands there, and nobody who walked in later.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, TelegraphRows}

  # {spell, name, when (ms) its hits come, wherever they strike}
  @attacks [
    {42_079, "Wildfire", [4_234, 4_534, 5_034, 5_334]},
    {77_170, "Directed Rage", [4_633, 5_533, 6_099, 6_800, 7_366, 8_076, 8_633]},
    {56_926, "Symbiotic Shockwave", [1_500]},
    {69_980, "Flame Paths", [2_000, 2_058, 2_116, 2_166, 2_224, 2_500]},
    {66_371, "Rush Down", [2_200, 2_300]},
    {55_539, "Murghderer's Rush Down", [2_200, 2_300]}
  ]

  @player 0x2000_0001
  @beside 0x2000_0002
  @at {812.4, 31.0, -1_290.7}
  @yaw 0.9
  # Where the unit the attack is cast at stands all the time, and where the player comes from.
  @target Telegraph.point_for_telegraph(@at, @yaw + :math.pi() / 2, 6.0)
  @away {1_500.0, 31.0, -1_290.7}

  @enemy %{
    guid: 0x4000_0100,
    type: :creature,
    entity_type: 0,
    position: @at,
    rotation: {@yaw, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 1264,
    level: 50,
    health: 1_000_000,
    max_health: 1_000_000,
    shield: 0,
    max_shield: 0,
    properties: %{35 => 1_000.0, 36 => 1_000.0},
    alive?: true,
    abilities: [],
    action_set: [],
    vitals: %{},
    auras: [],
    class: nil
  }

  for {spell, name, hits} <- @attacks do
    test "#{name} (#{spell}): who stands there from the start takes every hit" do
      taken = for spot <- spots(unquote(spell)), hit <- struck(unquote(spell), spot, 0), uniq: true, do: hit
      assert Enum.sort(taken) == unquote(hits)
    end

    test "#{name} (#{spell}): a late hit takes who was there when the last red over the spot vanished, and nobody else" do
      reds = for t <- telegraphs(unquote(spell)), drawn?(t.telegraph_damage), do: t
      ends = reds |> Enum.map(&red_end/1) |> Enum.uniq()

      late =
        for spot <- spots(unquote(spell)),
            all = struck(unquote(spell), spot, 0),
            all != [],
            came <- Enum.flat_map(ends, &[&1 - 10, &1 + 10]) do
          expected = Enum.filter(all, &(&1 >= came and fair?(reds, spot, came, &1)))

          assert struck(unquote(spell), spot, came) == expected,
                 "#{inspect(spot)}: who comes after #{came} ms takes #{inspect(struck(unquote(spell), spot, came))}, not #{inspect(expected)}; who is there all the time #{inspect(all)}"

          Enum.count(all, &(&1 >= came)) - length(expected)
        end

      assert Enum.sum(late) > 0, "no spot and time had a hit to spare"
    end
  end

  # {a drawn row over the spot, when the player comes, when they are struck}
  test "Directed Rage: each hit goes by the red of its own circle, not by the first one's" do
    # The first circle (907) is red until 2,600 ms. 908 is red from 2,533 to 3,533 and struck at 5,533, 910 from 3,600 to 4,600 and
    # struck at 6,800, 911 from 4,200 to 5,200 and struck at 7,366.
    for {row, came, hits} <- [
          {907, 0, [4_633, 8_633]},
          {907, 2_700, [8_633]},
          {910, 0, [6_800]},
          {910, 3_000, [6_800]},
          {910, 4_500, [6_800]},
          {910, 4_700, []},
          {911, 4_700, [7_366]},
          {911, 5_300, []}
        ] do
      # (0.3 m farther out than its middle, as the circle between 910 and 911 ends there)
      spot = if row == 907, do: middle(77_170, row), else: farther(middle(77_170, 918), middle(77_170, row), 0.3)
      assert {row, came, struck(77_170, spot, came)} == {row, came, hits}
    end
  end

  @arm [4_234, 5_334]
  test "Wildfire: the cross that is red to the end counts on its arms, whose own red goes sooner" do
    # 939 lies at the end of an arm and is red until 3,100 ms, the cross over all of it (3101) until 4,234.
    for {came, hits} <- [{0, @arm}, {3_200, @arm}, {4_200, @arm}, {4_300, []}] do
      assert {came, struck(42_079, middle(42_079, 939), came)} == {came, hits}
    end
  end

  test "Flame Paths: its lane is looked at to its far end, and the strike 58 ms after its red is a late one" do
    for {ahead, hit} <- [{5.0, 2_058}, {40.0, 2_224}] do
      spot = Telegraph.point_for_telegraph(@at, @yaw + :math.pi() / 2, ahead)
      all = struck(69_980, spot, 0)
      assert hit in all
      assert struck(69_980, spot, 1_990) == all
      assert struck(69_980, spot, 2_010) == []
    end
  end

  test "a creature that dies before its red is gone looks no more" do
    units = fn _now -> [@enemy, player(@beside, @target)] end
    cast = %{spell4_id: 56_926, target_id: @beside, target_position: @target, user_initiated: false}
    {caster, actions} = Caster.cast(Caster.new(), cast, @enemy, 0, world(units.(0)))
    [id] = Map.keys(caster.pending)
    [delay] = for {:schedule, delay, ^id} <- actions, do: delay
    assert delay == Enum.min(for t <- telegraphs(56_926), drawn?(t.telegraph_damage), do: red_end(t))
    {caster, actions} = Caster.execute(caster, id, %{@enemy | alive?: false}, delay, world(units.(delay)))
    assert caster.pending == %{}
    assert for({:schedule, _, _} = again <- actions, do: again) == []
  end

  test "who stood in the red and has left is not struck" do
    assert struck(42_079, middle(42_079, 939), 0, 4_300) == [4_234]
    assert struck(56_926, middle(56_926, 8_233, 10.0), 0, 1_200) == []
    assert struck(56_926, middle(56_926, 8_233, 10.0), 0) == [1_500]
  end

  test "no other attack looks at its red" do
    for spell <- [28_657, 66_388, 44_449], do: assert(TelegraphRows.red_ends(spell, telegraphs(spell)) == [])
  end

  # Is the hit at `at` one who came at `came` has to take? Yes while a red lies over the spot.
  defp fair?(reds, spot, came, at) do
    over = for t <- reds, red_start(t) <= at, Telegraph.inside?(t, spot, 1.0), do: red_end(t)
    last = Enum.max(over)
    at <= last or came <= last
  end

  defp drawn?(td), do: Bitwise.band(td.telegraphDamageFlags, 0x40) == 0 and (td[:telegraphTimeEndMs] || 0) > 0
  defp red_start(t), do: t.telegraph_damage[:telegraphTimeStartMs] || 0
  defp red_end(t), do: t.telegraph_damage[:telegraphTimeEndMs] || 0

  defp telegraphs(spell) do
    {:ok, spell4} = Store.get(:spells, spell)
    Caster.telegraphs(spell4, @enemy, @target)
  end

  # The middle of a row, or (for a cone) a spot `ahead` metres before it.
  defp middle(spell, row, ahead \\ 0.0) do
    {:ok, td} = Store.get(:telegraph_damage, row)
    t = Enum.find(telegraphs(spell), &(&1.telegraph_damage == td))
    if ahead == 0.0, do: t.position, else: Telegraph.point_for_telegraph(t.position, t.yaw + :math.pi() / 2, ahead)
  end

  defp farther({x0, _, z0}, {x, y, z}, metres) do
    length = :math.sqrt((x - x0) ** 2 + (z - z0) ** 2)
    {x + (x - x0) / length * metres, y, z + (z - z0) / length * metres}
  end

  # For each of its telegraphs the first, the middle and the last spot of a grid of one metre that it covers.
  defp spots(spell) do
    {x, y, z} = @at
    grid = for dx <- -52..52, dz <- -52..52, do: {x + dx, y, z + dz}

    for(t <- telegraphs(spell), do: Enum.filter(grid, &Telegraph.inside?(t, &1, 1.0)))
    |> Enum.reject(&(&1 == []))
    |> Enum.flat_map(&[hd(&1), Enum.at(&1, div(length(&1), 2)), List.last(&1)])
    |> Enum.uniq()
  end

  # When (ms after the cast began) one cast strikes a player who stands at `spot` from `came` to `left`.
  defp struck(spell, spot, came, left \\ 60_000) do
    units = fn now -> [@enemy, player(@beside, @target), player(@player, if(now >= came and now < left, do: spot, else: @away))] end
    cast = %{spell4_id: spell, target_id: @beside, target_position: @target, user_initiated: false}
    {caster, actions} = Caster.cast(Caster.new(), cast, @enemy, 0, world(units.(0)))
    [id] = Map.keys(caster.pending)
    run(caster, id, actions, 0, units)
  end

  defp run(caster, id, actions, now, units) do
    case for({:schedule, delay, ^id} <- actions, do: delay) do
      [delay | _] ->
        now = now + delay
        {caster, actions} = Caster.execute(caster, id, @enemy, now, world(units.(now)))
        List.duplicate(now, hits(actions)) ++ run(caster, id, actions, now, units)

      [] ->
        []
    end
  end

  # Damage to the player, landed now or held for the client's timing (`{:impact, ...}`).
  defp hits(actions) do
    Enum.sum(
      for action <- actions do
        case action do
          {:damage, @player, _, _} -> 1
          {:impact, _ms, @player, landed, _} -> hits(landed)
          _ -> 0
        end
      end
    )
  end

  defp player(guid, position) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: 50_000_000,
      max_health: 50_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true
    }
  end

  defp world(units) do
    %{
      units_near: fn position, radius -> Enum.filter(units, &(Telegraph.distance(position, &1.position) <= radius)) end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
      end
    }
  end
end
