defmodule BezgelorWorld.Quest.RollCallSheetTest do
  @moduledoc """
  "Unlikely Heroes" (4944), objective 7038 "Use the Roll Call Sheet to muster recruits": three
  Potential Recruits (TargetGroup 1892: creatures 19197, 19199, 19201) at Galeras East Gate, each
  mustered by using the Roll Call Sheet (Item2 12573, ItemSpecial spell 27237: a 2 s cast, a 5 s
  cooldown, one RavelSignal row and no Activate row). Players reported that the sheet worked on
  one recruit and then never again, or on none.

  End to end on the real zone: a player at the reports' quest state (the two talks before the
  sequential objective done, the rest at 0) stands where a reporter stood and uses the sheet from
  the bags on each recruit the zone spawned there; each use credits one, the client sees only the
  mustered recruits done (the objective is a checklist, one bit per unit), and the third completes
  the objective.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 4944
  @objective 7038
  @item 12_573
  @recruits [19_197, 19_199, 19_201]
  # Where the first report was filed (Galeras, East Gate).
  @pos {4294.4, -811.4, -2162.2}

  setup do
    instance_id = 940_000 + System.unique_integer([:positive])
    zone = {51, instance_id}
    {:ok, pid} = InstanceSupervisor.start_instance(51, instance_id, %{id: 51, name: "Test"})
    # The zone has loaded its spawns.
    _ = :sys.get_state(pid, 180_000)
    on_exit(fn -> InstanceSupervisor.stop_instance(51, instance_id) end)

    {:ok, info} = Info.get(@quest)
    index = Enum.find_index(info.objectives, &(&1.id == @objective))
    {:ok, zone: zone, index: index}
  end

  test "the sheet musters each of the three recruits, and the third completes the objective",
       %{zone: zone, index: index} do
    # The data the rule rests on: a quest-gated item whose spell has no Activate row.
    assert BezgelorData.Store.item_quest_activation_required(@item) == @quest
    assert %{spell4IdOnActivate: 27_237} = BezgelorData.Store.get_item_special(@item)

    player = add_player(zone)
    recruits = recruits(zone)

    # The client reads the objective's progress as a checklist, one bit per recruit
    # (Info.checklist?/1): each recruit needs a bit of its own.
    bits = Enum.map(recruits, &elem(&1, 2))
    assert Enum.all?(bits, &(is_integer(&1) and &1 in 0..31)), inspect(recruits)
    assert length(Enum.uniq(bits)) == 3, inspect(recruits)

    muster_all(player, recruits, index)
    # A quest clicky: using it costs nothing.
    assert Enum.any?(bag_items(player.character.id), &(&1.item_id == @item))
  end

  test "a recruit another player mustered can still be mustered", %{zone: zone, index: index} do
    first = add_player(zone)
    second = add_player(zone)
    recruits = recruits(zone)

    muster_all(first, recruits, index)
    muster_all(second, recruits, index)
  end

  # GitHub #4059: a mustered recruit vanished at once and was back a minute later, and the squad stood there for good.
  test "the mustered recruits stay until the signal, and then leave with their sergeant",
       %{zone: zone, index: index} do
    player = add_player(zone)
    guid = player.state.session_data.entity_guid
    recruits = recruits(zone)

    sergeant =
      Enum.find(Instance.creatures_in_range(zone, @pos, 30.0), &(&1.entity.creature_id == 18_651))

    assert sergeant, "Sergeant Renzig is not at East Gate"
    squad = [sergeant.entity.guid | Enum.map(recruits, &elem(&1, 1))]

    muster_all(player, recruits, index)
    hidden = Instance.hidden_units(zone, guid)
    for unit <- squad, do: refute(MapSet.member?(hidden, unit), "gone after the roll call")

    # Kriton's Command Post is signaled: every step is done.
    {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})
    hidden = Instance.hidden_units(zone, guid)
    for unit <- squad, do: assert(MapSet.member?(hidden, unit), "still there after the signal")
  end

  # `{creature_id, guid, QuestChecklistIdx}` of the three recruits the zone spawned at East Gate.
  defp recruits(zone) do
    for creature_id <- @recruits do
      assert %{entity: %{guid: guid}} =
               creature =
               Enum.find(Instance.creatures_in_range(zone, @pos, 30.0), fn c ->
                 c.entity.creature_id == creature_id
               end),
             "recruit #{creature_id} is not spawned at East Gate"

      # The QuestChecklistIdx the client is sent for the unit (ServerEntityCreate).
      {creature_id, guid, creature.spawn_def[:quest_checklist_idx]}
    end
  end

  # Uses the sheet on each recruit in turn: each use credits one, and the client sees the
  # recruits mustered so far done and the others still open.
  defp muster_all(%{character: character, state: state}, recruits, index) do
    for {{creature_id, guid, _bit}, n} <- Enum.with_index(recruits, 1) do
      use_until(state, character.id, guid, fn -> progress(character.id, index) >= n end)
      assert progress(character.id, index) == n, "recruit #{creature_id}"

      for {{other, _guid, bit}, m} <- Enum.with_index(recruits, 1) do
        assert done_for_client?(character.id, index, bit) == m <= n,
               "after #{n} use(s), recruit #{other}"
      end
    end

    assert progress(character.id, index) == 3
  end

  # A level 14 player at East Gate with the sheet, at the reports' quest state.
  defp add_player({51, instance_id} = zone) do
    {:ok, account} =
      Accounts.create_account(
        "rollcall#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "RollCall", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Muster#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 1
      })

    on_exit(fn -> MemoryStore.reset(character.id) end)

    {:ok, info} = Info.get(@quest)

    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: QuestLog.tracked_flag(),
      # As both reports had it: the talks before the sequential 7038 done (7149 to the three
      # captains, 7039 to 18651), every other objective at 0.
      objectives:
        Enum.map(info.objectives, fn o ->
          if o.id in [7149, 7039], do: Info.max_progress(o), else: 0
        end)
    })

    {:ok, model} = Inventory.create(Inventory.load(character.id), @item, 1, :quest)
    {:ok, _packets} = Inventory.commit(model)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 14,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 100_000,
      max_health: 100_000
    }

    char = %{id: character.id, class: 1, race: 1, level: 14, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, entity, char, fake_connection())

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: 51,
        instance_id: instance_id,
        entity_guid: guid
      }
    }

    %{character: character, state: state}
  end

  defp progress(character_id, index) do
    case MemoryStore.dump(character_id).quests[@quest] do
      %{objectives: objectives} -> Enum.at(objectives, index, 0)
      _ -> nil
    end
  end

  defp done_for_client?(character_id, index, bit) do
    {:ok, info} = Info.get(@quest)
    quest = MemoryStore.dump(character_id).quests[@quest]
    QuestLog.checklist_bit?(quest, Enum.at(info.objectives, index), index, bit)
  end

  defp bag_items(character_id), do: BezgelorDb.Inventory.get_items(character_id, :bag)

  # The sheet's spell has a 2 s cast and a 5 s cooldown: a press the cooldown refuses is
  # pressed again, as a player waits it out. Twelve presses a second apart cover both.
  defp use_until(state, character_id, target, fun, tries \\ 12) do
    %{slot: slot} = Enum.find(bag_items(character_id), &(&1.item_id == @item))
    use_item(state, slot, target)

    cond do
      poll_until(fun, 3_000) ->
        :ok

      tries > 1 ->
        use_until(state, character_id, target, fun, tries - 1)

      true ->
        flunk(
          "the sheet never credited the recruit #{inspect(target)}: #{inspect(sent())}, #{inspect(MemoryStore.dump(character_id).quests[@quest])}"
        )
    end
  end

  # ClientItemUse: CastingId, Location (bags), TargetUnitId, no target location, position.
  defp use_item(state, slot, target) do
    {x, y, z} = @pos

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(x)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    ItemUseHandler.handle(payload, state)
  end

  defp sent(acc \\ []) do
    receive do
      {:sent, opcode, data}
      when opcode in [
             :server_spell_cast_result,
             :server_spell_start,
             :server_spell_go,
             :server_spell_finish,
             :server_quest_objective_update
           ] ->
        sent([{opcode, Base.encode16(data)} | acc])

      {:sent, _, _} ->
        sent(acc)
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp poll_until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    poll(fun, deadline)
  end

  defp poll(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(50) && poll(fun, deadline)
    end
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end
end
