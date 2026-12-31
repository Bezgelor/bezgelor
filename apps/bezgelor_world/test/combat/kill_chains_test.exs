defmodule BezgelorWorld.Combat.KillChainsTest do
  @moduledoc """
  Double Kill, Triple Kill and so on (`BezgelorWorld.Zone.KillChains`), in a real zone: what the
  player is sent for each kill, and what it counts for.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureManager, Progress}
  alias BezgelorWorld.Progress.{Achievements, MemoryStore}
  alias BezgelorWorld.Quest.MemoryStore, as: QuestStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, KillChains}

  @player 4351
  @other 4352
  @level 6
  @position {1000.0, 10.0, 1000.0}

  # Famished Boreal Snowstalker, a Challenger.
  @creature 11_441
  @kill_chain 25
  @double 4
  @triple 5
  @super 20
  @uber 7
  @mega 6
  @epic 21
  @godly 22

  # "Triple Threat" and "Multiplicity", contracts: "Achieve 10 Triple Kills [10 Super Multi Kills] on creatures that
  # grant experience"
  @contracts [9937, 9938]

  setup do
    world_id = 970_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    reset()

    on_exit(fn ->
      Enum.each([@player, @other], &Progress.stop/1)
      InstanceSupervisor.stop_instance(world_id, 1)
      reset()
    end)

    {:ok, world: world_id}
  end

  defp reset do
    for id <- [@player, @other], store <- [MemoryStore, QuestStore], do: store.reset(id)
  end

  test "the second and the third kill are told to the killer, who alone gets them", %{world: w} do
    guid = join(w, @player)
    _other = join(w, @other)

    kill(w, guid)
    assert steps(@player) == []

    kill(w, guid)
    assert steps(@player) == [{:reward, @kill_chain, 2, @double}]

    kill(w, guid)
    assert steps(@player) == [{:reward, @kill_chain, 3, @triple}]

    assert steps(@other) == []
  end

  test "a long chain is told at its steps alone", %{world: w} do
    guid = join(w, @player)

    for _ <- 1..8, do: kill(w, guid)
    assert told(@player) == [{2, @double}, {3, @triple}, {5, @super}, {8, @uber}]

    for _ <- 9..20, do: kill(w, guid)
    assert told(@player) == [{12, @mega}, {16, @epic}, {20, @godly}]

    for _ <- 21..24, do: kill(w, guid)
    assert told(@player) == []
  end

  test "a kill seven seconds after the last goes on with the chain, a later one does not", %{
    world: w
  } do
    guid = join(w, @player)
    %{entity: creature} = Instance.get_creature({w, 1}, creature(w, @level))
    state = :sys.get_state(Instance.via_tuple(w, 1))

    # The third kill comes 7 s after the second, the fourth 7.001 s after the third, the fifth with it.
    Enum.reduce([0, 0, 7_000, 14_001, 14_001], state, fn at, state ->
      KillChains.killed(state, guid, creature, at, fn state, _effect -> state end)
    end)

    assert told(@player) == [{2, @double}, {3, @triple}, {2, @double}]
  end

  test "a Godly Kill is told again every seven seconds of the chain, and counts once", %{world: w} do
    guid = join(w, @player)
    %{entity: creature} = Instance.get_creature({w, 1}, creature(w, @level))
    state = :sys.get_state(Instance.via_tuple(w, 1))
    test = self()

    # Forty kills, one a second.
    Enum.reduce(1..40, state, fn n, state ->
      KillChains.killed(state, guid, creature, n * 1_000, fn state, {:player_quests, ^guid, _} ->
        send(test, {:objective, n})
        state
      end)
    end)

    steps = [{2, @double}, {3, @triple}, {5, @super}, {8, @uber}, {12, @mega}, {16, @epic}]
    assert told(@player) == steps ++ [{20, @godly}, {27, @godly}, {34, @godly}]

    assert %{godly: 1} = counted(@player)
    assert objectives() == [2, 3, 5, 8, 12, 16, 20]
  end

  test "another player's kill does not lengthen the chain", %{world: w} do
    guid = join(w, @player)
    other = join(w, @other)

    kill(w, guid)
    kill(w, other)
    assert steps(@player) == []
    assert steps(@other) == []
  end

  test "a creature that gives no experience does not count", %{world: w} do
    guid = join(w, @player)

    kill(w, guid)
    kill(w, guid, @level - 4)
    assert steps(@player) == []

    # (and does not end the chain)
    kill(w, guid)
    assert steps(@player) == [{:reward, @kill_chain, 2, @double}]
  end

  test "a script's spawn that pays no experience does not count", %{world: w} do
    guid = join(w, @player)

    kill(w, guid)
    unpaid = creature(w, @level, %{experience: false})
    {:ok, :killed, _} = CreatureManager.damage_creature(w, unpaid, guid, 30)
    assert steps(@player) == []

    kill(w, guid)
    assert steps(@player) == [{:reward, @kill_chain, 2, @double}]
  end

  test "a creature a script finishes is nobody's kill in a chain", %{world: w} do
    guid = join(w, @player)

    # Both were fought by the player, and then died without a blow (a script's damage has no attacker).
    for _ <- 1..2 do
      creature = creature(w, @level)
      {:ok, _, _} = CreatureManager.damage_creature(w, creature, guid, 10)
      {:ok, :killed, _} = CreatureManager.damage_creature(w, creature, nil, 20)
    end

    assert steps(@player) == []

    # Nor does it lengthen the player's own chain.
    kill(w, guid)
    assert steps(@player) == []
  end

  test "each step counts once for its achievements and for the contracts", %{world: w} do
    for contract <- @contracts do
      QuestStore.save_quest(@player, %{
        id: contract,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })
    end

    guid = join(w, @player)

    # Four kills are a Double and a Triple Kill, and no more.
    for _ <- 1..4, do: kill(w, guid)
    assert counted(@player) == %{double: 1, triple: 1}

    for _ <- 5..24, do: kill(w, guid)

    steps = [:double, :triple, :super, :uber, :mega, :epic, :godly]
    assert counted(@player) == Map.new(steps, &{&1, 1})

    assert eventually(fn ->
             quests = QuestStore.dump(@player).quests
             Enum.map(@contracts, &quests[&1].objectives) == [[1], [1]]
           end)
  end

  # How often each step has counted. Its first achievement ("You performed your first ...") is done with one; the
  # second ("... 100 ...") goes on counting.
  defp counted(id) do
    {:ok, %{achievements: achievements}} = Progress.state(id)

    for {step, first, hundred} <- [
          {:double, 4810, 4811},
          {:triple, 4815, 4816},
          {:mega, 4820, 4821},
          {:uber, 4825, 4826},
          {:super, 4830, 4831},
          {:epic, 4835, 4836},
          {:godly, 4840, 4841}
        ],
        Achievements.completed?(achievements, first),
        into: %{},
        do: {step, achievements.rows[hundred].data0}
  end

  defp join(world_id, id) do
    player = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Tester#{id}",
      level: @level,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: id,
      name: "Tester#{id}",
      class: 1,
      race: 1,
      level: @level,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: world_id,
      world_zone_id: 0,
      title: 0
    }

    connection = connection(id)
    :ok = Instance.enter({world_id, 1}, player, character, connection)
    {:ok, _} = Progress.start_tracker(connection, character)
    Progress.attach_zone(id, {world_id, 1}, player.guid)
    player.guid
  end

  defp kill(world_id, killer, level \\ @level) do
    guid = creature(world_id, level)
    {:ok, :killed, _} = CreatureManager.damage_creature(world_id, guid, killer, 30)
  end

  defp creature(world_id, level, extra \\ %{}) do
    {:ok, guid} = CreatureManager.spawn_creature(1, {1060.0, 10.0, 1000.0}, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        c
        |> Map.put(:entity, %{c.entity | creature_id: @creature, level: level, health: 30})
        |> Map.put(:spawn_def, Map.merge(%{faction1: 171, faction2: 171, entity_type: 0}, extra))
      end)

    guid
  end

  # The steps a player was told of, as {kills, row}.
  defp told(id),
    do: Enum.map(steps(id), fn {:reward, @kill_chain, kills, row} -> {kills, row} end)

  # The kills that counted for the objectives.
  defp objectives do
    receive do
      {:objective, n} -> [n | objectives()]
    after
      0 -> []
    end
  end

  # The kill chain packets a player got so far, in order: the rewards, and any combat log line of a
  # streak (type 20), which the client makes from the reward itself: with both it showed two.
  defp steps(id) do
    receive do
      {:sent, ^id, :server_combat_reward, data} ->
        r = PacketReader.new(data)
        {:ok, stat, r} = PacketReader.read_bits(r, 5)
        {:ok, count, r} = PacketReader.read_bits(r, 64)
        {:ok, reward, _} = PacketReader.read_bits(r, 32)
        [{:reward, stat, count, reward} | steps(id)]

      {:sent, ^id, :server_combat_log, data} ->
        r = PacketReader.new(data)
        {:ok, type, r} = PacketReader.read_bits(r, 6)

        if type == 20 do
          {:ok, unit, r} = PacketReader.read_bits(r, 32)
          {:ok, stat, r} = PacketReader.read_bits(r, 5)
          {:ok, amount, _} = PacketReader.read_bits(r, 32)
          [{:log, unit, stat, amount} | steps(id)]
        else
          steps(id)
        end
    after
      200 -> []
    end
  end

  # Forwards every packet the zone sends the player to the test.
  defp connection(id) do
    test = self()
    spawn_link(fn -> forward(test, id) end)
  end

  defp forward(test, id) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, id, opcode, data})
      _other -> :ok
    end

    forward(test, id)
  end

  defp eventually(fun, tries \\ 50) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(100) && eventually(fun, tries - 1)
    end
  end
end
