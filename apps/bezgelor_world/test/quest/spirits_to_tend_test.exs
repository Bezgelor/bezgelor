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

  setup do
    id = 96_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    scripts = for {module, args} <- Registry.lookup(:map, 22), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 22,
        instance_id: 890_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, Runner, []} | scripts],
        load_timeout: 60_000
      )

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0],
      checklist: %{},
      reset: nil
    })

    vessels = creatures_of(zone, @vessel, @village, 200.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: hd(vessels).entity.position,
        character: [level: 7, faction_id: 166],
        health: 5_000_000
      )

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
