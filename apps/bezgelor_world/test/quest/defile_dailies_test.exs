defmodule BezgelorWorld.Quest.DefileDailiesTest do
  @moduledoc """
  Three dailies of the Defile that could not be finished, as the units of their steps stood nowhere (GitHub #1678): the
  crates of "Prose in Peril" (9631) and "Constructive Criticism" (9632), and the weapon parts of "Depleted Shell Game"
  (9634, 9635), which come out of their cases (`BezgelorWorld.Scripts.DepletedShellGame`). Each test walks a quest's steps in
  the zone as the world's own spawns fill it, with the units the player sees.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script
  alias BezgelorWorld.Scripts.DepletedShellGame
  alias BezgelorWorld.Zone.ClientSideInteractions

  @moduletag timeout: 300_000

  @world 1061
  @exile 167
  @dominion 166
  @case 64_877
  @opening 74_427
  # Each part of the gun and its step's place (WorldLocation2), by the steps' order.
  @parts [{64_878, 47_319}, {64_934, 47_320}, {64_935, 47_322}, {64_936, 47_321}]

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # {quest, faction, the steps' markers, the second and the third step's crate}
  for {quest, faction, markers, crates} <- [
        {9631, @dominion, [46_919, 46_916, 46_918], [64_810, 64_812]},
        {9632, @exile, [46_950, 46_951, 46_952], [64_824, 64_825]}
      ] do
    test "#{quest}: a crate of books is there on the second and on the third step", %{id: id} do
      quest = unquote(quest)
      [first, second, third] = unquote(markers)
      [crate2, crate3] = unquote(crates)

      accept(id, quest, [0, 0, 0])
      zone = defile()
      player = arrive(zone, id, marker(first), unquote(faction))
      assert seen(zone, player, crate2) == [], "the second crate shows before its step"

      # The first and the third step count for who is at the place.
      move(zone, player, marker(first))
      assert eventually(fn -> steps(id, quest) == [1, 0, 0] end, 15_000)

      assert eventually(fn -> match?([_], seen(zone, player, crate2)) end, 3_000)
      [unit] = seen(zone, player, crate2)
      assert distance(unit.entity.position, marker(second)) < 1.0
      use_unit(zone, player, unit)
      assert eventually(fn -> steps(id, quest) == [1, 1, 0] end, 15_000)

      assert eventually(fn -> match?([_], seen(zone, player, crate3)) end, 3_000)
      [last] = seen(zone, player, crate3)
      assert distance(last.entity.position, marker(third)) < 1.0
      move(zone, player, marker(third))
      assert eventually(fn -> steps(id, quest) == [1, 1, 1] end, 15_000)
    end
  end

  test "four cases stand in the area of each part's step, and hold that part" do
    cases =
      for s <- world_spawns(), s.creature_id == @case, do: s.position

    assert length(cases) == 16

    for {{part, place}, step} <- Enum.with_index(@parts) do
      here = Enum.filter(cases, &(DepletedShellGame.part_at(&1) == {step, part}))
      assert length(here) == 4, "#{part}: #{inspect(here)}"

      for at <- here,
          do: assert(distance(at, marker(place)) <= radius(place), "#{part}: #{inspect(at)}")
    end
  end

  for {quest, faction} <- [{9634, @dominion}, {9635, @exile}] do
    test "#{quest}: each case gives its part, and the part counts its step", %{id: id} do
      quest = unquote(quest)
      accept(id, quest, [0, 0, 0, 0, 0, 0])
      zone = defile()
      {_, place} = hd(@parts)
      player = arrive(zone, id, marker(place), unquote(faction))

      for {{part, place}, step} <- Enum.with_index(@parts) do
        opened = a_case(zone, place)
        open_case(zone, player, opened)

        assert eventually(fn -> match?([_], out(zone, part)) end, 8_000), "no #{part} comes out"
        assert Enum.at(steps(id, quest), step) == 0, "opening the case counted"

        [unit] = out(zone, part)
        assert distance(unit.entity.position, opened.entity.position) < 1.5
        use_unit(zone, player, unit)

        assert eventually(fn -> Enum.at(steps(id, quest), step) == 1 end, 15_000),
               "#{part}: #{inspect(steps(id, quest))}"

        assert eventually(fn -> out(zone, part) == [] end, 3_000), "#{part} stays"
      end

      assert script_errors(zone) == []
    end
  end

  test "a case whose part the player has gives none, and a part nobody takes goes", %{id: id} do
    accept(id, 9634, [1, 0, 0, 0, 0, 0])
    zone = defile()
    [{barrel, barrels}, {trigga, triggas} | _] = @parts
    player = arrive(zone, id, marker(barrels), @dominion)

    open = fn opened ->
      view = Map.take(opened.entity, [:guid, :creature_id, :position, :rotation])
      trigger(zone, "DepletedShellGame", :on_activate, [%{guid: player}, view, :activate])
      _ = Instance.info(zone)
      opened.entity.guid
    end

    open.(a_case(zone, barrels))
    assert out(zone, barrel) == []

    # (Opened twice, one comes out.)
    opened = a_case(zone, triggas)
    guid = open.(opened)
    open.(opened)
    assert [_] = out(zone, trigga)

    ms = DepletedShellGame.part_ms()
    assert_action(zone, {:timer, {:part, ^guid, ^player}, ^ms})
    trigger(zone, "DepletedShellGame", :on_timer, [{:part, guid, player}, nil])
    assert eventually(fn -> out(zone, trigga) == [] end, 3_000)
  end

  test "the script is bound to the world of the Defile" do
    assert {DepletedShellGame, nil} in Script.Registry.lookup(:map, @world)
  end

  # -- the zone ------------------------------------------------------------------------------------------------

  defp defile do
    start_zone(
      world_id: @world,
      instance_id: 870_000 + System.unique_integer([:positive]),
      scripts: [{:map, @world, DepletedShellGame, nil}],
      load_timeout: 240_000
    )
  end

  # 40 m from the marker: being within 15 m does a step of a place.
  defp arrive(zone, id, {x, y, z}, faction) do
    player =
      enter(zone, connection(),
        id: id,
        position: {x + 40.0, y, z},
        health: 5_000_000,
        character: [level: 50, faction_id: faction]
      )

    _ = collect_packets(200)
    player
  end

  defp world_spawns do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(@world)
    defs
  end

  defp a_case(zone, place),
    do: zone |> creatures_of(@case, marker(place), radius(place)) |> Enum.min_by(& &1.entity.guid)

  defp out(zone, creature) do
    for c <- creatures_of(zone, creature, {0.0, 0.0, 0.0}, 100_000.0), c.ai.state != :dead, do: c
  end

  defp seen(zone, player, creature) do
    hidden = Instance.hidden_units(zone, player)
    zone |> out(creature) |> Enum.reject(&MapSet.member?(hidden, &1.entity.guid))
  end

  # (A case opens from 2 m at most, and not before the cooldown that all casts share is over.)
  defp use_unit(zone, player, %{entity: %{guid: unit, position: {x, y, z}}}) do
    _ = collect_packets(1_100)
    move(zone, player, {x + 1.5, y, z})
    Instance.activate_unit(zone, player, unit)
  end

  # A case's spell opens the client's memory game (ClientSideInteraction 1159): started, then solved.
  defp open_case(zone, player, unit) do
    use_unit(zone, player, unit)
    <<cast_id::little-32, _::binary>> = await_spell_start([@opening])

    for answer <- [:started, :succeeded],
        do: Instance.client_side_interaction(zone, player, cast_id, ClientSideInteractions.code(answer))
  end

  defp move(zone, player, position) do
    Instance.player_moved(zone, player, position, nil)
    _ = Instance.info(zone)
    :ok
  end

  # -- the player's quest and the markers ------------------------------------------------------------------------

  defp accept(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp steps(id, quest), do: MemoryStore.dump(id).quests[quest].objectives

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp radius(id) do
    {:ok, l} = Store.get_world_location(id)
    l.radius / 1
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
