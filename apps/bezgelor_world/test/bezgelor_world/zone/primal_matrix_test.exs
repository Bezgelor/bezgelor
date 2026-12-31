defmodule BezgelorWorld.Zone.PrimalMatrixTest do
  @moduledoc """
  Buying Primal Matrix nodes in a zone, against the database: what a save charges and keeps, what it gives
  the player at once, and what the next entry gives again.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.PrimalMatrix
  alias BezgelorDb.{AccountCurrencies, Characters, Repo}
  alias BezgelorDb.Schema.Character
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorProtocol.Packets.World.{ClientPrimalMatrixSave, ClientRequestActionSetChanges}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @essences [15, 16, 17, 18]
  @atomic_slash 63026
  @to_ability [{1, 1}, {6, 1}, {8, 1}, {13, 1}, {12, 1}, {11, 1}, {18, 1}]
  # On to node 28 and node 38, the Atomic Slash's other two.
  @to_second [{2, 1}, {9, 1}, {25, 1}, {26, 1}, {21, 1}, {28, 1}]

  setup tags do
    previous = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :db)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    {_, character} = account_with_character(%{level: tags[:level] || 50, class: 1})

    for id <- @essences,
        do: {:ok, _} = AccountCurrencies.add(character.account_id, id, 100_000, "test")

    ctx = enter(character)
    drain()
    {:ok, ctx}
  end

  defp enter(character) do
    world_id = 970_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Primal Matrix"})

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: character.level,
      position: {1000.0, 10.0, 1000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 1000,
      max_health: 1000
    }

    :ok = Instance.enter({world_id, 1}, entity, character, self())
    %{character: character, zone: {world_id, 1}, pid: pid, guid: guid}
  end

  defp save(ctx, additions) do
    Instance.spec_request(
      ctx.zone,
      ctx.guid,
      {:save_matrix, %ClientPrimalMatrixSave{additions: additions}}
    )

    # (the health and the quest step are messages the zone sends itself)
    for _ <- 1..3, do: :sys.get_state(ctx.pid)
    ctx
  end

  defp info(ctx), do: :sys.get_state(ctx.pid).player_info[ctx.guid]
  defp max_health(ctx), do: :sys.get_state(ctx.pid).entities[ctx.guid].max_health
  defp stored(ctx), do: PrimalMatrix.allocations(Repo.get!(Character, ctx.character.id))

  defp balances(ctx),
    do: Map.take(AccountCurrencies.balances(ctx.character.account_id), @essences)

  # The boards sent, oldest first.
  defp boards do
    receive do
      {:"$gen_cast", {:send_packet, :server_primal_matrix_update, data}} ->
        [board(data) | boards()]

      {:ability_slots_changed, _ref, _slots, packets} ->
        for({:server_primal_matrix_update, data} <- packets, do: board(data)) ++ boards()

      _ ->
        boards()
    after
      50 -> []
    end
  end

  defp drain, do: boards()

  defp board(data) do
    <<count::little-32, _::binary>> = data
    ids = for <<id::little-32 <- binary_part(data, 4, count * 4)>>, do: id
    totals = :binary.bin_to_list(data, 4 + count * 4, count)
    <<power::little-32>> = binary_part(data, 4 + count * 5, 4)
    {Map.new(Enum.zip(ids, totals)), power}
  end

  test "a save charges the account, keeps the nodes and gives what they give at once", ctx do
    health = max_health(ctx)
    refute @atomic_slash in info(ctx).spells.abilities
    points = AbilityPackets.ability_points_packet(info(ctx).spec, 50).total_ability_points

    save(ctx, @to_ability)

    assert boards() == [{Map.new(@to_ability), 1}]
    assert stored(ctx) == Map.new(@to_ability)
    assert balances(ctx) == %{15 => 87_500, 16 => 87_500, 17 => 92_500, 18 => 87_500}
    assert @atomic_slash in info(ctx).spells.abilities
    assert max_health(ctx) > health
    assert info(ctx).spec.matrix_power == 1

    # Node 10, past 2, 3 and 4, gives an ability point.
    save(ctx, [{2, 1}, {3, 1}, {4, 1}, {10, 1}])

    assert AbilityPackets.ability_points_packet(info(ctx).spec, 50).total_ability_points ==
             points + 1
  end

  test "the next entry has the same abilities, points and health", ctx do
    save(ctx, @to_ability)

    before =
      {max_health(ctx), info(ctx).spec.matrix_power,
       Enum.sort(AbilityPackets.present(info(ctx).spells.abilities))}

    again = enter(Repo.get!(Character, ctx.character.id))

    assert before ==
             {max_health(again), info(again).spec.matrix_power,
              Enum.sort(AbilityPackets.present(info(again).spells.abilities))}
  end

  test "the login sends the board to a level 50 character only", ctx do
    save(ctx, [{1, 1}])
    character = Repo.get!(Character, ctx.character.id)

    sent = fn character ->
      for {:server_primal_matrix_update, data} <- AbilityPackets.initial_packets(character),
          do: board(data)
    end

    assert sent.(character) == [{%{1 => 1}, 0}]
    assert sent.(%{character | primal_matrix: %{}}) == [{%{}, 0}]
    assert sent.(%{character | level: 49}) == []
  end

  test "a refused save costs nothing and answers with the board as it is", ctx do
    full = balances(ctx)
    save(ctx, [{1, 1}])
    assert boards() == [{%{1 => 1}, 0}]
    paid = %{full | 15 => full[15] - 5000}

    for additions <- [[{18, 1}], [{1, 1}], [{6, 2}], [{5, 1}], [{9999, 1}], []] do
      save(ctx, additions)
      assert {additions, boards()} == {additions, [{%{1 => 1}, 0}]}
      assert {additions, stored(ctx), balances(ctx)} == {additions, %{1 => 1}, paid}
    end
  end

  test "one essence short refuses the whole save", ctx do
    # Violet: nodes 8 and 18 cost 5,000 and 7,500.
    {:ok, _} = AccountCurrencies.subtract(ctx.character.account_id, 18, 87_501, "test")
    before = balances(ctx)
    save(ctx, @to_ability)
    assert boards() == [{%{}, 0}]
    assert stored(ctx) == %{}
    assert balances(ctx) == before
    refute @atomic_slash in info(ctx).spells.abilities
  end

  test "a row changed since the zone read it keeps its nodes, and nothing is charged", ctx do
    :ok = Characters.save_primal_matrix(ctx.character.id, %{}, %{1 => 1, 2 => 1})
    before = balances(ctx)
    save(ctx, [{1, 1}])
    assert stored(ctx) == %{1 => 1, 2 => 1}
    assert balances(ctx) == before
  end

  @tag level: 49
  test "a character below level 50 cannot buy", ctx do
    before = balances(ctx)
    save(ctx, [{1, 1}])
    assert stored(ctx) == %{}
    assert balances(ctx) == before
  end

  test "nor can one in combat", ctx do
    :sys.replace_state(
      ctx.pid,
      &%{&1 | players_in_combat: MapSet.put(&1.players_in_combat, ctx.guid)}
    )

    save(ctx, [{1, 1}])
    assert stored(ctx) == %{}
  end

  test "an ability's tiers wait for its nodes", ctx do
    save(ctx, @to_ability)

    tier = fn tier ->
      request = %ClientRequestActionSetChanges{
        actions: [@atomic_slash],
        action_set_index: 0,
        action_tiers: [{@atomic_slash, tier}],
        amps: []
      }

      Instance.spec_request(ctx.zone, ctx.guid, {:changes, request})
      Map.get(info(ctx).spec.sets[0].tiers, @atomic_slash, 1)
    end

    assert tier.(2) == 1
    save(ctx, @to_second)
    assert tier.(5) == 5
    assert tier.(6) == 5
  end
end
