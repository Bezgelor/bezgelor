defmodule BezgelorWorld.Scripts.DeathbringerKalaTest do
  @moduledoc """
  "Enemy at the Gates" (6175 Exile, 6373 Dominion), GitHub #2366 and #3312, on Wilderrun's own spawns (world 22): the
  Banner of Trials (58529) calls Deathbringer Kala (28167), who gives up instead of dying and hands over the sword
  (`Scripts.DeathbringerKala`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.DeathbringerKala

  @kala 28_167
  @place {2374.69, -719.6405, -3159.632}
  @foot {2355.718, -724.9596, -3170.137}
  @banner 58_529
  @banner_at {2362.947, -724.9596, -3176.402}
  @challenge [438_283, 438_284, 438_285]
  @surprised 376_701
  @gives_sword 376_808
  # For what has to come; nothing else brings it.
  @long 30_000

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
          {:creature, @kala, DeathbringerKala.Fight, nil},
          {:creature, @banner, DeathbringerKala.Flag, 60.0}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  for {quest, faction, objectives, defeat, listen} <- [
        {6175, 167, [1, 1, 0, 0], 2, 3},
        {6373, 166, [1, 1, 1, 0, 0], 3, 4}
      ] do
    test "#{quest}: the banner brings her down to be fought, and defeated she gives the sword", %{
      id: id,
      zone: zone
    } do
      quest = unquote(quest)
      guid = join(zone, id, quest, unquote(faction), unquote(objectives))
      [kala] = kalas(zone)
      # As the captured one: level 36, 15,088 health.
      assert %{level: 36, max_health: 15_088} = kala.entity

      challenge(zone, guid)
      # The banner while the scene runs: nothing more comes.
      challenge(zone, guid)
      for text_id <- @challenge, do: assert(said?([text_id], @long))

      # She comes to the foot of the stairs, and starts no fight.
      assert eventually(fn -> near?(zone, @foot, 1.0) end, @long)
      assert [%{ai: %{state: state}}] = kalas(zone)
      refute state == :combat

      # The player starts the fight, and the hit that would kill her comes later: she lives, whole, and the first step
      # is done alone.
      damage(zone, kala.entity.guid, guid, 100)
      assert eventually(fn -> fighting?(zone, kala.entity.guid, guid) end, 3_000)
      Process.sleep(1_200)
      hit(zone, guid, kala, 3)
      assert said?([@surprised])

      assert eventually(
               fn -> match?([%{entity: %{health: 15_088, max_health: 15_088}}], kalas(zone)) end,
               3_000
             )

      assert [%{ai: %{state: state}}] = kalas(zone)
      refute state == :combat
      assert Enum.at(objectives(id, quest), unquote(defeat)) == 1
      assert Enum.at(objectives(id, quest), unquote(listen)) == 0
      # Nobody can hurt her any more, and the banner does not call her.
      hit(zone, guid, kala, 3)
      challenge(zone, guid)

      # The sword, the second step; then she goes, and comes back on the banner only.
      assert said?([@gives_sword], @long)
      assert eventually(fn -> Enum.at(objectives(id, quest), unquote(listen)) == 1 end, 2_000)
      assert [_] = kalas(zone)
      assert eventually(fn -> kalas(zone) == [] end, @long)
      refute_packet(:server_experience_gained)
      assert script_errors(zone) == []
    end
  end

  test "she can be fought on her platform without the banner, and a fight nobody wins sends her away",
       %{
         id: id,
         zone: zone
       } do
    guid = join(zone, id, 6175, 167, [1, 1, 0, 0], @place)
    [kala] = kalas(zone)
    refute eventually(fn -> fighting?(zone, kala.entity.guid, guid) end, 1_500)
    damage(zone, kala.entity.guid, guid, 100)
    assert eventually(fn -> fighting?(zone, kala.entity.guid, guid) end, 3_000)

    Instance.leave(zone, guid)
    assert eventually(fn -> kalas(zone) == [] end, 10_000)

    # The banner has her back at once, on her platform.
    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    challenge(zone, guid)
    assert eventually(fn -> near?(zone, @place, 1.0) end, 6_000)
    assert [_] = kalas(zone)
    # So has the time: with her there, it brings no second one.
    trigger(zone, "DeathbringerKala", :on_timer, [:return, nil])
    assert [_] = kalas(zone)
    assert script_errors(zone) == []
  end

  test "who left before she gave the sword fights her again for it", %{id: id, zone: zone} do
    guid = join(zone, id, 6373, 166, [1, 1, 1, 1, 0], @place)
    [kala] = kalas(zone)
    hit(zone, guid, kala, 3)
    assert said?([@gives_sword], @long)
    assert eventually(fn -> objectives(id, 6373) == [1, 1, 1, 1, 1] end, 2_000)
  end

  test "both who fought her get both steps, and who leaves before the sword gets it in another fight",
       %{id: id, zone: zone} do
    other = id + 500_000
    on_exit(fn -> MemoryStore.reset(other) end)
    guid = join(zone, id, 6175, 167, [1, 1, 0, 0], @place)
    second = join(zone, other, 6175, 167, [1, 1, 0, 0], @place)
    [kala] = kalas(zone)
    damage(zone, kala.entity.guid, second, 100)
    assert eventually(fn -> fighting?(zone, kala.entity.guid, second) end, 3_000)
    hit(zone, guid, kala, 3)

    assert eventually(
             fn ->
               objectives(id, 6175) == [1, 1, 1, 0] and objectives(other, 6175) == [1, 1, 1, 0]
             end,
             3_000
           )

    Instance.leave(zone, second)
    assert said?([@gives_sword], @long)
    assert eventually(fn -> objectives(id, 6175) == [1, 1, 1, 1] end, 2_000)
    assert objectives(other, 6175) == [1, 1, 1, 0]
    assert script_errors(zone) == []
  end

  test "the burnt banner is offered to nobody until she has gone, nor to who comes later", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    challenge(zone, guid)
    assert in_use?(true)

    # Who comes near it later is told by her script too (`Flag`).
    [%{entity: %{guid: banner}}] = creatures_of(zone, @banner, @banner_at, 1.0)
    trigger(zone, "DeathbringerKala", :on_signal, [:near_banner, %{player: guid, banner: banner}])
    assert in_use?(true)

    trigger(zone, "DeathbringerKala", :on_timer, [:idle, nil])
    assert in_use?(false)
    trigger(zone, "DeathbringerKala", :on_signal, [:near_banner, %{player: guid, banner: banner}])
    refute in_use?(true, 500)
    assert script_errors(zone) == []
  end

  test "the signals of the world's other scripts pass her by", %{zone: zone} do
    for _ <- 1..6, do: trigger(zone, "DeathbringerKala", :on_signal, [:baited, %{}])
    assert script_errors(zone) == []
  end

  test "the banner answers nobody whose own quest is not at the step", %{id: id, zone: zone} do
    # The quest one step earlier, the fight already won, the other faction's quest there too; no quest at all.
    for log <- [
          {6175, 167, [1, 0, 0, 0]},
          {6175, 167, [1, 1, 1, 0]},
          {6373, 166, [1, 1, 0, 0, 0]},
          {6373, 166, [1, 1, 1, 1, 0]},
          nil
        ] do
      guid = join_with(zone, id, log)
      challenge(zone, guid)
      refute said?([hd(@challenge)], 3_500)
      Instance.leave(zone, guid)
    end

    assert script_errors(zone) == []
  end

  test "left alone after the banner she goes, and is back after a while", %{id: id, zone: zone} do
    guid = join(zone, id, 6175, 167, [1, 1, 0, 0])
    challenge(zone, guid)
    assert said?([hd(@challenge)], 6_000)
    trigger(zone, "DeathbringerKala", :on_timer, [:idle, nil])
    assert eventually(fn -> kalas(zone) == [] end, 3_000)
    trigger(zone, "DeathbringerKala", :on_timer, [:return, nil])
    assert eventually(fn -> near?(zone, @place, 1.0) end, 3_000)
    assert script_errors(zone) == []
  end

  test "bound to world 22, and the only one to do her four steps" do
    assert {DeathbringerKala, nil} in BezgelorWorld.Script.Registry.lookup(:map, 22)
    assert {DeathbringerKala.Fight, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @kala)

    for id <- [9618, 9774, 17_953, 17_957],
        do: assert(BezgelorWorld.Script.Registry.owned_objective?(id))

    assert DeathbringerKala.idle_ms() == 180_000
    assert DeathbringerKala.return_ms() == 300_000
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

  defp hit(zone, guid, %{entity: %{guid: unit, max_health: health}}, times),
    do: damage(zone, unit, guid, health * times)

  defp near?(zone, {x, _, z}, range) do
    Enum.any?(kalas(zone), fn %{entity: %{position: {kx, _, kz}}} ->
      :math.sqrt((kx - x) ** 2 + (kz - z) ** 2) <= range
    end)
  end

  # Is one of the lines `text_ids` said in time?
  defp said?(text_ids, ms \\ 4_000) do
    lines = for text_id <- text_ids, {:ok, text} <- [BezgelorData.get_text(text_id)], do: text
    said_by?(lines, System.monotonic_time(:millisecond) + ms)
  end

  defp said_by?(lines, deadline) do
    receive do
      {:sent, :server_chat, data, _verdict} ->
        chat_text(data) in lines or said_by?(lines, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> false
    end
  end

  # Is a client told in time that the banner is (or is no longer) in use? ServerUnitInUse: the unit 32 bits, 1 bit.
  defp in_use?(want, ms \\ 10_000) do
    receive do
      {:sent, :server_unit_in_use, data, _verdict} ->
        {:ok, _unit, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, bit, _} = PacketReader.read_bits(r, 1)
        bit == if(want, do: 1, else: 0) or in_use?(want, ms)
    after
      ms -> false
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
