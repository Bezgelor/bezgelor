defmodule BezgelorWorld.E2E.FrozenAnimalsSessionTest do
  @moduledoc """
  "Thawing Out the Wildlife" (Quest2 5061, Exile) and "Finding Frozen Fuzzies" (5367, Dominion) in Whitevale, from the
  first frozen animal to the hand-in, by a client session: each cast of the quest's tool ends the ice of one animal and
  counts one; then the character logs in again beside the quest's receiver and hands in. A thawed animal of 5367 runs
  and leaves; one of 5061 does what the line on the screen says: it dies, attacks (and is killed) or runs, as in a
  recording of the live game (https://www.youtube.com/watch?v=t2PDOLE3u0E&t=1130).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.{StandingSpells, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{GroupRun, TestClient}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 600_000
  @world 51

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_frozen_animals_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_frozen_animals_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_frozen_animals_listener)}
  end

  setup do
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)

    pid =
      case InstanceSupervisor.start_instance(@world, 1, %{id: @world, name: "Alizar"}) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    :sys.get_state(pid, 240_000)
    :ok
  end

  # {quest, faction, tool, how many, its animals, where to begin, the receiver, where it stands}
  for {quest, faction, tool, count, animals, start, receiver, at} <- [
        {5061, 167, 28_356, 7, [19_950, 19_968, 19_969, 19_970], {5188.4, -944.2, -245.9}, 19_922,
         {5195.2, -970.7, -104.2}},
        {5367, 166, 29_633, 8, [22_764, 22_765, 22_766, 22_767], {2468.6, -976.8, -138.4}, 22_465,
         {2398.6, -981.5, -160.9}}
      ] do
    test "#{quest}: #{count} animals thawed, each to its end, then handed in", %{port: port} do
      {quest, tool, count, animals} = {unquote(quest), unquote(tool), unquote(count), unquote(animals)}
      {start, {rx, ry, rz}} = {unquote(Macro.escape(start)), unquote(Macro.escape(at))}
      p = GroupRun.player("Thaw", 1, 1, 24, unquote(faction), at: {@world, 0, start})
      id = p.character.id
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: quest,
        state: QuestLog.state(:accepted),
        flags: 2,
        objectives: [0],
        reset: nil
      })

      client = GroupRun.enter(port, p)

      {client, _} =
        Enum.reduce(1..count, {client, []}, fn n, {client, done} ->
          {unit, {x, y, z}} = nearest(animals, start, done)
          client = client |> GroupRun.move({x + 3.0, y, z}) |> TestClient.collect(1_000) |> elem(0)
          cast = Wire.cast_objective_ability(100 + n, tool, unit)
          client = TestClient.send_packet(client, :client_cast_objective_ability, cast)
          ice = StandingSpells.cast_id(unit)
          client = await(client, :server_spell_buff_remove, &match?(<<^ice::little-32, _::binary>>, &1))
          client = thawed(quest, client, p, unit)
          GroupRun.until(fn -> [n] == MemoryStore.dump(id).quests[quest].objectives end, "animal #{n} counted")
          # (the tool's own cooldown of 4 s)
          {client, _} = TestClient.collect(client, 4_500)
          {client, [unit | done]}
        end)

      assert MemoryStore.dump(id).quests[quest].state == QuestLog.state(:achieved)
      TestClient.close(client)

      # Beside the receiver, after a new login.
      {:ok, _} =
        BezgelorDb.Repo.update(
          Ecto.Changeset.change(BezgelorDb.Repo.reload!(p.character), %{
            location_x: rx + 2.0,
            location_y: ry,
            location_z: rz
          })
        )

      client = GroupRun.enter(port, p)
      assert [_ | _] = units([unquote(receiver)], {rx, ry, rz}, 20.0)
      client = TestClient.send_packet(client, :client_quest_complete, Wire.quest_complete(quest, 0, false))

      client =
        await(client, :server_quest_state_change, &(Wire.quest_state(&1) == {quest, QuestLog.state(:completed)}))

      TestClient.close(client)
    end
  end

  # What the thawed animal does, to its end. LocalizedText 175184 "The sudden thawing process kills the animal.", 175185
  # "The animal, confused and disoriented, attacks you.", 175186 "Terrified by the thawing process, the animal runs for
  # its life."
  defp thawed(5367, client, _p, unit), do: await_unit(client, :server_entity_destroy, unit)

  defp thawed(5061, client, p, unit) do
    {client, <<text::little-32, _::binary>>} = TestClient.expect(client, :server_story_panel_custom_show, 20_000)

    case text do
      175_184 ->
        await_unit(client, :server_entity_death_state, unit)

      175_185 ->
        client = await_unit(client, :server_entity_faction, unit)
        Instance.damage_creature({@world, 1}, unit, EntityId.player(p.character.id), 1_000_000)
        await_unit(client, :server_entity_death_state, unit)

      175_186 ->
        await_unit(client, :server_entity_destroy, unit)
    end
  end

  # The nearest animal of the quest nobody of this session used yet.
  defp nearest(animals, start, done) do
    animals
    |> units(start, 600.0)
    |> Enum.reject(fn {guid, _} -> guid in done end)
    |> Enum.min_by(fn {_, {x, _, z}} -> :math.pow(x - elem(start, 0), 2) + :math.pow(z - elem(start, 2), 2) end)
  end

  defp units(ids, at, range) do
    for c <- Instance.creatures_in_range({@world, 1}, at, range, true),
        c.entity.creature_id in ids,
        do: {c.entity.guid, c.entity.position}
  end

  defp await_unit(client, opcode, unit), do: await(client, opcode, &match?(<<^unit::little-32, _::binary>>, &1))

  # The next packet of `opcode` that is the one meant.
  defp await(client, opcode, meant?, tries \\ 400) do
    {client, data} = TestClient.expect(client, opcode, 20_000)

    cond do
      meant?.(data) -> client
      tries > 0 -> await(client, opcode, meant?, tries - 1)
      true -> flunk("no #{opcode} for the unit meant")
    end
  end
end
