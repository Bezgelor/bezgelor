defmodule BezgelorWorld.Quest.TimelyObservationsTest do
  @moduledoc """
  Timely Observations (7090 Dominion, 7091 Exile; Northern Wastes; GitHub #3940): "Extract samples from dead Augmented
  Exiles in the Kinetic Enhancement Lab" (spell 38090, 8 times). Four kinds of Augmented stand in the lab on the live
  servers, and one of them, the Augmented Aurin (34083), stood nowhere here. A recording has them on the lab's west side
  (https://www.youtube.com/watch?v=ZkX6_zUPNNc&t=733, 12:13 to 12:29).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.QuestHandler.CastObjectiveAbility
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 1658
  @aurin 34_083
  @sample 38_090
  @lasting 100_000_000
  # The middle of its two rooms; every Augmented the archive has here stands within 210 m of it.
  @lab {-28_730.0, -848.0, -29_570.0}

  for {quest, faction, side} <- [{7090, 166, "a Dominion"}, {7091, 167, "an Exile"}] do
    test "#{side} player takes the sample of #{quest} from an Augmented Aurin of the lab" do
      quest = unquote(quest)
      id = 76_600 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 0, objectives: [0], reset: nil})

      instance = 870_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: @world, instance_id: instance, load_timeout: 60_000)

      aurins = creatures_of(zone, @aurin, @lab, 210.0)
      assert aurins != [], "no Augmented Aurin in the Kinetic Enhancement Lab"
      %{entity: aurin} = hd(aurins)

      guid =
        enter(zone, connection(),
          id: id,
          position: aurin.position,
          character: [level: 50, faction_id: unquote(faction)]
        )

      # The others of the room attack, as they should, and can kill a player of 10,000 health in the two seconds the
      # sample takes. The zone works a player's health out itself as they enter; one that lasts is set here.
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: @lasting, max_health: @lasting})

      damage(zone, aurin.guid, guid, 10_000_000)
      assert eventually(fn -> dead?(zone, aurin.guid) end, 3_000)

      take_sample(aurin, %{world_id: @world, instance_id: instance, entity_guid: guid})
      progress = fn -> get_in(MemoryStore.dump(id), [:quests, quest, :objectives]) end
      counted? = eventually(fn -> progress.() == [1] end, 10_000)
      {:ok, %{health: health}} = Instance.get_entity(zone, guid)
      assert health > 0, "the lab killed the player before the sample was taken"
      assert counted?, "#{inspect(progress.())}, not [1]"
      assert script_errors(zone) == []
    end
  end

  defp dead?(zone, guid), do: match?(%{entity: %{health: 0}}, Instance.get_creature(zone, guid))

  # The quest's ability (the T key) at the body, as the client sends it.
  defp take_sample(%{guid: target, position: {x, y, z}}, session) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(17)
      |> PacketWriter.write_bits(@sample, 18)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_float32(x)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)
      |> PacketWriter.to_binary()

    assert {:ok, _} = CastObjectiveAbility.handle(payload, %{session_data: session})
  end
end
