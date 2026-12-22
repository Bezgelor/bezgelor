defmodule BezgelorWorld.Scripts.OddSquirgTest do
  @moduledoc """
  "The Squirg and I" (Exile 8811, Dominion 8817; reports 3502, 3347, 3405, 477; #2994, #2800): the attacks
  are done and the player finds nobody to hand the quest in to. Quest2 has no receiver location, so the
  client shows no marker, and the only receiver stood beside the giver, 650 m from the first report.
  `BezgelorWorld.Scripts.OddSquirg` brings the receiver, Creature2 46670, to the player.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.OddSquirg

  @world 51
  @receiver 46_670
  @exile {8811, 167}
  @dominion {8817, 166}
  # Where reports 3502 (8811) and 3347 (8817) stood with the quest achieved.
  @roughwhite {3420.0, -964.4, 93.1}
  @prosperity {3028.0, -1034.2, 746.0}

  setup do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 854_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, OddSquirg, nil}]
      )

    {:ok, zone: zone}
  end

  test "the receiver beside the giver is out of reach of both reports" do
    for spawn <- DesignedSpawns.for_world(@world), spawn.creature_id == @receiver do
      assert distance(List.to_tuple(spawn.position), @roughwhite) > 200.0
      assert distance(List.to_tuple(spawn.position), @prosperity) > 200.0
    end
  end

  for {name, side, at} <- [{"Exile", :exile, :roughwhite}, {"Dominion", :dominion, :prosperity}] do
    test "#{name}: with the attacks done the squirg stands by the player and takes the quest", %{
      zone: zone
    } do
      {quest, _} = side = side(unquote(side))
      spot = spot(unquote(at))
      {id, guid} = player(zone, side, spot)

      {:ok, _} = Instance.quest_command(zone, guid, {:add, quest})
      assert squirgs(zone, guid) == [], "it comes when the attacks are done, not before"

      {:ok, _} = Instance.quest_command(zone, guid, {:complete, quest})
      assert [squirg] = eventually(fn -> one(zone, guid) end, 3_000)
      assert distance(squirg.entity.position, spot) <= OddSquirg.beside() + 0.5

      Instance.quest_complete(zone, guid, quest, 0, false)
      assert eventually(fn -> quest_state(id, quest) == 3 end, 5_000)
      assert eventually(fn -> squirgs(zone, guid) == [] end, 3_000), "it goes with the quest"
      assert script_errors(zone) == []
    end
  end

  test "it comes again where a player who went on stops", %{zone: zone} do
    {quest, _} = @exile
    {_id, guid} = player(zone, @exile, @roughwhite)
    {:ok, _} = Instance.quest_command(zone, guid, {:add, quest})
    {:ok, _} = Instance.quest_command(zone, guid, {:complete, quest})
    assert [first] = eventually(fn -> one(zone, guid) end, 3_000)

    {x, y, z} = @roughwhite
    on = {x + OddSquirg.leash() + 20.0, y, z}
    Instance.update_entity_position(zone, guid, on)

    assert eventually(
             fn ->
               match?([_], squirgs(zone, guid)) and
                 distance(hd(squirgs(zone, guid)).entity.position, on) <=
                   OddSquirg.beside() + 0.5
             end,
             6_000
           )

    refute hd(squirgs(zone, guid)).entity.guid == first.entity.guid
    assert script_errors(zone) == []
  end

  test "each player has their own, and an abandoned quest takes it away", %{zone: zone} do
    {quest, _} = @exile
    {_, one} = player(zone, @exile, @roughwhite)
    {_, two} = player(zone, @exile, @roughwhite)

    for guid <- [one, two] do
      {:ok, _} = Instance.quest_command(zone, guid, {:add, quest})
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, quest})
      assert eventually(fn -> one(zone, guid) end, 3_000)
    end

    Instance.quest_abandon(zone, one, quest)
    assert eventually(fn -> squirgs(zone, one) == [] end, 3_000)
    assert [_] = squirgs(zone, two)
    assert script_errors(zone) == []
  end

  test "it is there again for a player who comes back into the world", %{zone: zone} do
    {quest, _} = @exile
    {id, guid} = player(zone, @exile, @roughwhite)
    {:ok, _} = Instance.quest_command(zone, guid, {:add, quest})
    {:ok, _} = Instance.quest_command(zone, guid, {:complete, quest})
    assert eventually(fn -> one(zone, guid) end, 3_000)

    Instance.leave(zone, guid)
    assert eventually(fn -> squirgs(zone, guid) == [] end, 3_000)

    ^guid = enter_as(zone, id, @exile, @roughwhite)
    assert eventually(fn -> one(zone, guid) end, 3_000)
    assert script_errors(zone) == []
  end

  defp side(:exile), do: @exile
  defp side(:dominion), do: @dominion
  defp spot(:roughwhite), do: @roughwhite
  defp spot(:prosperity), do: @prosperity

  defp player(zone, side, at) do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter_as(zone, id, side, at)}
  end

  defp enter_as(zone, id, {_quest, faction}, at) do
    enter(zone, connection(),
      id: id,
      position: at,
      health: 50_000_000,
      character: [level: 27, faction_id: faction]
    )
  end

  # The receivers for this player alone.
  defp squirgs({world, instance}, guid) do
    state = :sys.get_state(Instance.via_tuple(world, instance))

    for {_, c} <- state.zone_creatures.creatures,
        c.entity.creature_id == @receiver,
        get_in(c, [:spawn_def, :only_for]) == guid,
        c.ai.state != :dead,
        do: c
  end

  defp one(zone, guid), do: with([_] = found <- squirgs(zone, guid), do: found, else: (_ -> nil))

  defp quest_state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
