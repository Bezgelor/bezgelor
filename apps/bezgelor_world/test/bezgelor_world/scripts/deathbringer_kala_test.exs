defmodule BezgelorWorld.Scripts.DeathbringerKalaTest do
  @moduledoc """
  "Enemy at the Gates" (6175 Exile, 6373 Dominion), GitHub #2366, on Wilderrun's own spawns (world 22): the Banner of
  Trials (58529) calls Deathbringer Kala (28167) to the fight (`Scripts.DeathbringerKala`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.DeathbringerKala

  @kala 28_167
  @place {2374.69, -719.6405, -3159.632}
  @banner 58_529
  @banner_at {2362.947, -724.9596, -3176.402}
  @starts [372_285, 372_286]
  @defeats [372_287, 372_288]

  setup do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 872_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, DeathbringerKala, nil},
          {:creature, @kala, DeathbringerKala.Lines, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  for {quest, faction, objectives} <- [{6175, 167, [1, 1, 0, 0]}, {6373, 166, [1, 1, 1, 0, 0]}] do
    test "#{quest}: the banner starts the fight with the Kala who stands there; dead, another comes to finish the quest",
         %{id: id, zone: zone} do
      quest = unquote(quest)
      objectives = unquote(objectives)
      guid = join(zone, id, quest, unquote(faction), objectives)
      [resident] = kalas(zone)
      refute resident.ai.state == :combat

      challenge(zone, guid)
      assert eventually(fn -> fighting?(zone, resident.entity.guid, guid) end, 6_000)
      assert said?(@starts)
      assert [_] = kalas(zone)

      # The banner while she fights: nothing more comes.
      challenge(zone, guid)
      refute eventually(fn -> length(kalas(zone)) > 1 end, 3_000)

      # Her defeat ends the quest's two last steps, and a player who comes right after it needs another one.
      kill(zone, guid, resident)
      assert said?(@defeats)
      assert eventually(fn -> Enum.all?(objectives(id, quest), &(&1 == 1)) end, 3_000)
      Instance.leave(zone, guid)
      guid = join(zone, id, quest, unquote(faction), objectives)

      assert kalas(zone) == []
      challenge(zone, guid)
      assert eventually(fn -> match?([_], kalas(zone)) end, 6_000)
      [called] = kalas(zone)
      assert called.entity.guid != resident.entity.guid
      assert called.entity.level == resident.entity.level
      assert eventually(fn -> fighting?(zone, called.entity.guid, guid) end, 3_000)

      kill(zone, guid, called)
      assert eventually(fn -> Enum.all?(objectives(id, quest), &(&1 == 1)) end, 3_000)
      assert script_errors(zone) == []
    end
  end

  test "the banner answers nobody whose own quest is not at the step", %{id: id, zone: zone} do
    # The quest one step earlier, the fight already won, the other faction's quest there too; no quest at all.
    logs = [
      {6175, 167, [1, 0, 0, 0]},
      {6175, 167, [1, 1, 1, 0]},
      {6373, 166, [1, 1, 0, 0, 0]},
      {6373, 166, [1, 1, 1, 1, 0]},
      nil
    ]

    [resident] = kalas(zone)

    for log <- logs do
      guid = join_with(zone, id, log)
      challenge(zone, guid)
      refute eventually(fn -> Enum.any?(kalas(zone), &(&1.ai.state == :combat)) end, 1_500)
      Instance.leave(zone, guid)
    end

    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    kill(zone, guid, resident)
    Instance.leave(zone, guid)

    for log <- logs do
      guid = join_with(zone, id, log)
      challenge(zone, guid)
      refute eventually(fn -> kalas(zone) != [] end, 1_500)
      Instance.leave(zone, guid)
    end

    assert script_errors(zone) == []
  end

  test "a Kala the banner called counts for the quest and gives nothing else", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    [resident] = kalas(zone)
    kill(zone, guid, resident)
    # (The one who stands there: experience, as before.)
    await_packet(:server_experience_gained)
    Instance.leave(zone, guid)

    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    challenge(zone, guid)
    assert eventually(fn -> match?([_], kalas(zone)) end, 6_000)
    [called] = kalas(zone)
    assert %{script_flags: %{no_loot: true}} = Instance.get_creature(zone, called.entity.guid)

    kill(zone, guid, called)
    assert eventually(fn -> Enum.all?(objectives(id, 6175), &(&1 == 1)) end, 3_000)
    refute_packet(:server_experience_gained)
  end

  test "a Kala the banner called goes when the fight is lost, and the banner calls again", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    [resident] = kalas(zone)
    kill(zone, guid, resident)
    Instance.leave(zone, guid)

    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    challenge(zone, guid)
    assert eventually(fn -> match?([_], kalas(zone)) end, 6_000)
    [called] = kalas(zone)
    assert eventually(fn -> fighting?(zone, called.entity.guid, guid) end, 3_000)
    # (Her line comes with the zone's next tick, which is when the scripts hear of the fight.)
    assert said?(@starts)

    # Nobody left to fight.
    Instance.leave(zone, guid)
    assert eventually(fn -> kalas(zone) == [] end, 10_000)

    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    challenge(zone, guid)
    assert eventually(fn -> match?([_], kalas(zone)) end, 6_000)
    assert script_errors(zone) == []
  end

  test "control: without the banner she starts no fight and the resident stays", %{
    id: id,
    zone: zone
  } do
    {x, y, z} = @place
    join(zone, id, 6175, 167, [1, 1, 0, 0], {x + 3.0, y, z})
    refute eventually(fn -> Enum.any?(kalas(zone), &(&1.ai.state == :combat)) end, 1_500)
    trigger(zone, "DeathbringerKala", :on_timer, [:idle, nil])
    assert [%{entity: %{health: health, max_health: health}}] = kalas(zone)
  end

  test "bound to world 22 and to her" do
    assert {DeathbringerKala, nil} in BezgelorWorld.Script.Registry.lookup(:map, 22)
    assert {DeathbringerKala.Lines, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @kala)
    assert DeathbringerKala.idle_ms() == 180_000
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp save(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp objectives(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]).objectives

  defp join(zone, id, quest, faction, objectives, {x, y, z} \\ @banner_at) do
    save(id, quest, objectives)
    arrive(zone, id, faction, {x, y, z})
  end

  # A player with the quest so far, or (nil) with none.
  defp join_with(zone, id, nil) do
    MemoryStore.reset(id)
    arrive(zone, id, 167, @banner_at)
  end

  defp join_with(zone, id, {quest, faction, objectives}) do
    MemoryStore.reset(id)
    join(zone, id, quest, faction, objectives)
  end

  defp arrive(zone, id, faction, {x, y, z}) do
    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.0, y, z},
        character: [level: 36, faction_id: faction],
        health: 1_000_000
      )

    collect_packets(200)
    guid
  end

  defp kalas(zone),
    do:
      zone
      |> creatures_of(@kala, @place, 60.0)
      |> Enum.filter(&(&1.entity.health > 0 and &1.ai.state != :dead))

  defp challenge(zone, guid) do
    [%{entity: %{guid: banner}}] = creatures_of(zone, @banner, @banner_at, 1.0)
    Instance.activate_unit(zone, guid, banner)
  end

  defp fighting?(zone, unit, guid) do
    match?(%{ai: %{state: :combat, target_guid: ^guid}}, Instance.get_creature(zone, unit))
  end

  defp kill(zone, guid, %{entity: %{guid: unit, max_health: health}}) do
    damage(zone, unit, guid, health * 3)
    assert eventually(fn -> not Enum.any?(kalas(zone), &(&1.entity.guid == unit)) end, 3_000)
  end

  # Is one of the lines `text_ids` said within 4 s?
  defp said?(text_ids) do
    lines = for text_id <- text_ids, {:ok, text} <- [BezgelorData.get_text(text_id)], do: text
    said?(lines, System.monotonic_time(:millisecond) + 4_000)
  end

  defp said?(lines, deadline) do
    receive do
      {:sent, :server_chat, data, _verdict} -> chat_text(data) in lines or said?(lines, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> false
    end
  end

  # ServerChat's text (`BezgelorProtocol.Packets.World.ServerChat.write/2`): channel 14 bits, chat id 64, three
  # flags, the sender's realm 14 and id 64, name and realm (wide strings), presence 3, then the text.
  defp chat_text(data) do
    r =
      Enum.reduce([14, 64, 3, 14, 64], PacketReader.new(data), fn bits, r ->
        {:ok, _, r} = PacketReader.read_bits(r, bits)
        r
      end)

    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end
end
