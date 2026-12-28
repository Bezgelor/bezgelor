defmodule BezgelorWorld.Quest.DoubleAgentsTest do
  @moduledoc """
  "Kill the Double Agent" (5080, Whitevale; GitHub #3322, report 3719: "both targets are friendly and cannot be
  attacked") as recordings of the retail quest show it (`BezgelorWorld.Scripts.DoubleAgents`).
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 51 can take minutes to load on a loaded machine, and the scene takes 13.5 s.
  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.DoubleAgents

  @quest 5080
  @lazilo 20_305
  @zero 20_306
  @zero_at {4974.486, -887.9646, -739.4969}
  # East of the two, 25 m and 6 m from Zero, at his height.
  @outside {4999.4, -887.96, -741.0}
  @inside {4980.4, -887.96, -741.0}
  @friend 171
  @foe 218
  @patience 30_000

  setup do
    id = 85_000 + 10 * System.unique_integer([:positive])

    zone =
      start_zone(
        world_id: 51,
        instance_id: 890_000 + System.unique_integer([:positive]),
        scripts: [
          {:creature, [@zero], DoubleAgents, nil},
          {:creature, [@lazilo], DoubleAgents.Lazilo, nil}
        ],
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone}
  end

  defp player(c, objectives, position, n \\ 0) do
    id = c.id + n
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if objectives,
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    enter(c.zone, connection(),
      id: id,
      position: position,
      character: [level: 23],
      health: 5_000_000
    )
  end

  defp agent(c, creature) do
    [unit] = creatures_of(c.zone, creature, @zero_at, 60.0)
    unit
  end

  defp faction(c, creature), do: agent(c, creature).entity.faction
  defp objectives(c, n \\ 0), do: MemoryStore.dump(c.id + n).quests[@quest].objectives
  defp walk_in(c, guid), do: Instance.player_moved(c.zone, guid, @inside, nil)

  defp said(c) do
    for {_, {:say, _, text}} <- actions(c.zone), do: text
  end

  defp walk_out(c, guid), do: Instance.player_moved(c.zone, guid, @outside, nil)

  # The zone's own clock of the first action of a kind (ms).
  defp at(c, verb) do
    c.zone
    |> Instance.scripts(:log)
    |> Enum.filter(&(elem(&1.action, 0) == verb))
    |> Enum.map(& &1.at)
    |> Enum.min()
  end

  # Both have turned: the player has come and stayed for the talk.
  defp fight(c, guid) do
    walk_in(c, guid)

    assert eventually(
             fn -> faction(c, @zero) == @foe and faction(c, @lazilo) == @foe end,
             @patience
           )
  end

  defp respawn(c, guid),
    do:
      send(
        GenServer.whereis(Instance.via_tuple(elem(c.zone, 0), elem(c.zone, 1))),
        {:respawn_creature, guid}
      )

  test "coming to the place starts their talk, then both attack; the step is done with both dead",
       c do
    guid = player(c, [0, 0], @outside)
    Process.sleep(600)
    assert said(c) == []
    assert faction(c, @zero) == @friend

    walk_in(c, guid)
    assert eventually(fn -> length(said(c)) == 1 end, 3_000)
    assert eventually(fn -> objectives(c) == [1, 0] end, 3_000)

    # friends as long as they talk
    assert faction(c, @zero) == @friend and faction(c, @lazilo) == @friend

    assert eventually(
             fn -> faction(c, @zero) == @foe and faction(c, @lazilo) == @foe end,
             @patience
           )

    # (a late timer of a loaded machine only lengthens it)
    assert (at(c, :turn_foes) - at(c, :say)) in 13_400..23_500

    assert said(c) == [
             "What the...? How'd you get here? Lazilo, you didn't finish the job!",
             "Me? I thought you were handlin' it!",
             "Quick, hide the flowers! Maybe they didn't see 'em yet."
           ]

    for creature <- [@zero, @lazilo],
        do: assert(%{state: :combat, target_guid: ^guid} = agent(c, creature).ai)

    zero = agent(c, @zero).entity.guid
    lazilo = agent(c, @lazilo).entity.guid
    damage(c.zone, zero, guid, 1_000_000)
    assert eventually(fn -> agent(c, @zero).ai.state == :dead end, @patience)
    assert objectives(c) == [1, 0]
    damage(c.zone, lazilo, guid, 1_000_000)
    assert eventually(fn -> objectives(c) == [1, 1] end, @patience), inspect(objectives(c))

    # Zero's time is up before Lazilo's: he waits for him (Zone.KillClusters)
    due = agent(c, @zero).respawn_timer
    respawn(c, zero)
    assert %{ai: %{state: :dead}, respawn_timer: later} = agent(c, @zero)
    assert is_reference(later) and later != due
    assert script_errors(c.zone) == []
  end

  test "a player without the step starts nothing, nor one who takes the quest there; one who comes does",
       c do
    stranger = player(c, nil, @outside, 1)
    done = player(c, [1, 1], @outside, 2)
    walk_in(c, stranger)
    walk_in(c, done)
    Process.sleep(1_000)
    # (as in the recording of a group: the quest taken at the place itself)
    Instance.quest_command(c.zone, stranger, {:add, @quest})
    Process.sleep(1_000)
    assert said(c) == []

    comer = player(c, [1, 0], @outside, 3)
    walk_in(c, comer)
    assert eventually(fn -> length(said(c)) == 1 end, 3_000)
  end

  test "nobody on the step is near at the end of the talk: they let it be", c do
    comer = player(c, [1, 0], @outside)
    walk_in(c, comer)
    assert eventually(fn -> length(said(c)) == 1 end, 3_000)
    walk_out(c, comer)
    assert eventually(fn -> script_state(c.zone, "DoubleAgents") == :idle end, @patience)
    assert faction(c, @zero) == @friend and faction(c, @lazilo) == @friend
    assert script_errors(c.zone) == []
  end

  test "Lazilo falls first and Zero loses the player: a friend again, and the talk starts anew as both are back",
       c do
    guid = player(c, [1, 0], @outside)
    fight(c, guid)
    lazilo = agent(c, @lazilo).entity.guid
    damage(c.zone, lazilo, guid, 1_000_000)
    assert eventually(fn -> agent(c, @lazilo).ai.state == :dead end, @patience)
    assert objectives(c) == [1, 0]

    Instance.player_moved(c.zone, guid, {5074.4, -887.96, -741.0}, nil)
    assert eventually(fn -> faction(c, @zero) == @friend end, @patience)

    # Back before Lazilo is: they need each other for it.
    walk_in(c, guid)
    Process.sleep(1_500)
    assert length(said(c)) == 3
    respawn(c, lazilo)
    assert eventually(fn -> length(said(c)) == 4 end, @patience)
    assert faction(c, @zero) == @friend and faction(c, @lazilo) == @friend
    assert script_errors(c.zone) == []
  end

  test "a player who stands there as Zero comes home from a lost fight is met when Lazilo is back",
       c do
    fled = player(c, [1, 0], @outside)
    fight(c, fled)
    lazilo = agent(c, @lazilo).entity.guid
    damage(c.zone, lazilo, fled, 1_000_000)
    waits = player(c, [1, 0], @outside, 1)
    walk_in(c, waits)
    Instance.player_moved(c.zone, fled, {5074.4, -887.96, -741.0}, nil)
    assert eventually(fn -> faction(c, @zero) == @friend end, @patience)
    respawn(c, lazilo)
    assert eventually(fn -> length(said(c)) == 4 end, @patience)
  end

  test "a player who comes while Lazilo alone is dead is met when he is back", c do
    lazilo = agent(c, @lazilo).entity.guid
    damage(c.zone, lazilo, player(c, nil, @outside, 1), 1_000_000)
    walk_in(c, player(c, [1, 0], @outside))
    Process.sleep(1_500)
    assert said(c) == []
    respawn(c, lazilo)
    assert eventually(fn -> length(said(c)) == 1 end, @patience)
  end

  for {name, creature} <- [zero: @zero, lazilo: @lazilo] do
    test "a death during the talk breaks it off (#{name})", c do
      walk_in(c, player(c, [1, 0], @outside))
      assert eventually(fn -> length(said(c)) == 1 end, 3_000)
      somebody = player(c, nil, @outside, 1)
      damage(c.zone, agent(c, unquote(creature)).entity.guid, somebody, 1_000_000)
      Process.sleep(14_500)
      assert length(said(c)) == 1
      [other] = [@zero, @lazilo] -- [unquote(creature)]
      assert faction(c, other) == @friend
      assert script_errors(c.zone) == []
    end
  end

  test "the scripts are bound to the two" do
    assert [{DoubleAgents, _}] = Registry.lookup(:creature, @zero)
    assert [{DoubleAgents.Lazilo, _}] = Registry.lookup(:creature, @lazilo)
  end
end
