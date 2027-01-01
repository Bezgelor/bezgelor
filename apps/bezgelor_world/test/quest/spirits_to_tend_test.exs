defmodule BezgelorWorld.Quest.SpiritsToTendTest do
  @moduledoc """
  "Spirits To Tend" (6593, Ellevar, #1362): a Primal Water Vessel that is used lets a spirit out
  (`BezgelorWorld.Scripts.SpiritsToTend`), a friendly one that goes along with the player or a hostile one that
  attacks them.
  """
  use BezgelorWorld.ScriptCase, async: false

  defmodule Runner do
    @moduledoc "Does the actions a test hands it."
    use BezgelorWorld.Script, map: 22

    @impl true
    def on_signal(:run, actions, _ctx), do: actions
  end

  # A zone of a continent can take up to a minute to load on a loaded machine.
  @moduletag timeout: 180_000

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.SpiritsToTend

  @quest 6593
  @vessel 30_493
  @friend 47_696
  @foe 30_533
  # The middle of the vessels' area (WorldLocation2 41135), 158 m round.
  @village {-2907.7, -822.3, -3559.6}
  @patience 30_000

  setup tags do
    id = 96_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # (`@tag spirits: [foe_in: 1]` lets hostile ones out only.)
    scripts =
      for {module, args} <- Registry.lookup(:map, 22) do
        args = if module == SpiritsToTend, do: tags[:spirits] || args, else: args
        {:map, :all, module, args}
      end

    zone =
      start_zone(
        world_id: 22,
        instance_id: 890_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, Runner, []} | scripts],
        load_timeout: 60_000
      )

    take_quest(id)
    vessels = creatures_of(zone, @vessel, @village, 200.0)

    guid = come(zone, id, hd(vessels))

    {:ok, id: id, zone: zone, guid: guid, vessels: vessels}
  end

  test "each vessel used lets one spirit out, five for the quest, and the sixth none", c do
    for {vessel, n} <- c.vessels |> Enum.take(5) |> Enum.with_index(1) do
      use_vessel(c, vessel)
      assert eventually(fn -> objectives(c.id) == [n] end, @patience), "use #{n}"
      assert eventually(fn -> length(let_out(c)) == n end, @patience), "spirit #{n}"
    end

    use_vessel(c, Enum.at(c.vessels, 5))
    Process.sleep(1_000)
    assert length(let_out(c)) == 5
    assert script_errors(c.zone) == []
  end

  test "a vessel used again lets no second spirit out", c do
    vessel = hd(c.vessels)
    use_vessel(c, vessel)
    assert eventually(fn -> length(let_out(c)) == 1 end, @patience)
    use_vessel(c, vessel)
    Process.sleep(1_000)
    assert length(let_out(c)) == 1
  end

  test "a player without the quest lets no spirit out", c do
    Instance.quest_abandon(c.zone, c.guid, @quest)
    use_vessel(c, hd(c.vessels))
    Process.sleep(1_000)
    assert let_out(c) == []
  end

  test "the friendly spirit goes along, and leaves when the quest is dropped", c do
    run(c, SpiritsToTend.spirit(:companion, c.guid, hd(c.vessels).entity))
    assert eventually(fn -> companion?(c) end, @patience)

    Instance.quest_abandon(c.zone, c.guid, @quest)
    assert eventually(fn -> not companion?(c) end, @patience)
    assert script_errors(c.zone) == []
  end

  @tag spirits: [foe_in: 1]
  test "a player who leaves takes their hostile spirit along, and nobody else's", c do
    other_id = c.id + 1
    MemoryStore.reset(other_id)
    on_exit(fn -> MemoryStore.reset(other_id) end)
    take_quest(other_id)
    [first, second | _] = c.vessels
    other = %{c | id: other_id, guid: come(c.zone, other_id, second)}

    use_vessel(c, first)
    assert eventually(fn -> length(foes(c)) == 1 end, @patience)
    [mine] = foes(c)
    use_vessel(other, second)
    assert eventually(fn -> length(foes(c)) == 2 end, @patience)

    Instance.leave(c.zone, c.guid)
    assert eventually(fn -> length(foes(c)) == 1 end, @patience)
    refute mine in foes(c)
    assert script_errors(c.zone) == []
  end

  @tag spirits: [foe_in: 1]
  test "a player who comes back finds their spirit gone and each vessel good for one still", c do
    [first, second | _] = c.vessels
    use_vessel(c, first)
    assert eventually(fn -> length(foes(c)) == 1 end, @patience)

    Instance.leave(c.zone, c.guid)
    assert eventually(fn -> foes(c) == [] end, @patience)
    assert come(c.zone, c.id, first) == c.guid

    use_vessel(c, first)
    Process.sleep(1_000)
    assert foes(c) == []
    use_vessel(c, second)
    assert eventually(fn -> length(foes(c)) == 1 end, @patience)
  end

  test "a player who comes with the quest done lets none out", c do
    Instance.leave(c.zone, c.guid)
    take_quest(c.id, 2, 5)
    come(c.zone, c.id, hd(c.vessels))
    use_vessel(c, hd(c.vessels))
    Process.sleep(1_000)
    assert let_out(c) == []
  end

  @tag spirits: [foe_in: 1, foe_ms: 1_500, foe_again_ms: 500]
  test "a hostile spirit whose time is up stays while it fights, and goes after", c do
    use_vessel(c, hd(c.vessels))
    assert eventually(fn -> length(foes(c)) == 1 end, @patience)
    Process.sleep(4_000)
    assert length(foes(c)) == 1

    # (Out of its reach: it gives up.)
    {x, y, z} = hd(c.vessels).entity.position
    Instance.player_moved(c.zone, c.guid, {x + 400.0, y, z}, nil)
    assert eventually(fn -> foes(c) == [] end, @patience)
    assert script_errors(c.zone) == []
  end

  test "the client has the one hostile to the Dominion and the other not" do
    dominion = %{type: :player, faction: 166, reputation: %{}}

    hostile? = fn id ->
      {:ok, creature} = BezgelorData.Store.get_creature_full(id)
      unit = %{type: :creature, faction: creature.factionId, creature_id: id}
      Faction.units_hostile?(dominion, unit)
    end

    assert hostile?.(@foe)
    refute hostile?.(@friend)
  end

  test "a hostile spirit attacks the player who let it out", c do
    run(c, SpiritsToTend.spirit(:foe, c.guid, hd(c.vessels).entity))

    assert eventually(
             fn ->
               case creatures_of(c.zone, @foe, @village, 250.0) do
                 [%{ai: %{state: :combat, threat_table: threat}}] -> is_map_key(threat, c.guid)
                 _ -> false
               end
             end,
             @patience
           )
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp take_quest(id, state \\ 1, count \\ 0) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: [count],
      checklist: %{},
      reset: nil
    })
  end

  defp come(zone, id, vessel) do
    enter(zone, connection(),
      id: id,
      position: vessel.entity.position,
      character: [level: 7, faction_id: 166],
      health: 5_000_000
    )
  end

  defp foes(c),
    do: for(%{entity: %{guid: guid}} <- creatures_of(c.zone, @foe, @village, 400.0), do: guid)

  defp use_vessel(c, vessel) do
    Instance.player_moved(c.zone, c.guid, vessel.entity.position, nil)
    Instance.activate_unit(c.zone, c.guid, vessel.entity.guid)
  end

  defp run(c, actions), do: trigger(c.zone, "Runner", :on_signal, [:run, actions])

  # What came out so far, by the script's own actions.
  defp let_out(c) do
    Enum.flat_map(actions(c.zone), fn
      {_, {:companion, _, @friend, _}} -> [:companion]
      {_, {:spawn, @friend, _, _}} -> [:passing]
      {_, {:spawn, @foe, _, _}} -> [:foe]
      _ -> []
    end)
  end

  defp objectives(id) do
    with %{objectives: objectives} <- Enum.find(MemoryStore.load(id), &(&1.id == @quest)),
         do: objectives
  end

  defp companion?(c) do
    {world, instance} = c.zone
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)), @patience)
    BezgelorWorld.Zone.Pets.companion?(state.player_info[c.guid], @friend)
  end
end
