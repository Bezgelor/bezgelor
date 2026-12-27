defmodule BezgelorWorld.Quest.RecommendedDosesTest do
  @moduledoc """
  "Recommended Doses", Exile 8062 with the gun Vera (Spell4 41093) and Dominion 7757 with the Inquisitor (69507): eight
  shots at the corrupted creatures of Twilight Grove (TargetGroup 8954).

  A shot takes the gun in hand, and 500 ms later (the delayTime of its ProxyRandomExclusive row) one of four spells
  goes off at the target: shrink, ice, fire or electric. In recordings of both quests the missile leaves about half a
  second after the gun is up, the count moves with the gun, the target stays and fights, and four shots at one
  creature count four times (the Dominion one: 12, 25, 37 and 50 %).
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  import BezgelorWorld.ScriptCase,
    only: [start_zone: 1, connection: 0, enter: 3, collect_packets: 1]

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.QuestHandler.CastObjectiveAbility
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerQuests}

  @position {2199.8, -775.7, -4495.7}
  # A Corrupted Scrambler, faction 978.
  @scrambler 38_308
  @quests [
    {8062, 41_093, [69_367, 69_368, 69_369, 69_371], 167},
    {7757, 69_507, [69_508, 69_509, 69_510, 69_511], 166}
  ]

  for {quest, gun, outcomes, faction} <- @quests do
    test "#{quest}: the use counts with the gun, the shot leaves after it, and the target stays" do
      shot = shoot(unquote(quest), unquote(gun), unquote(faction))

      # The gun: the caster's DisguiseOutfit row in the spell's own ServerSpellGo.
      early = until(&gun_up?(&1, shot.player))
      refute Enum.any?(early, &outcome?(&1, unquote(outcomes)))
      # The zone credits the step in the callback that sent the gun, so its next answer comes after the count.
      refute hidden?(shot)
      assert objectives(shot) == [1]

      # (the 500 ms between the two: `BezgelorWorld.Spell.ClassMechanicsTest`, "ProxyRandomExclusive")
      late = until(&outcome?(&1, unquote(outcomes)))
      late = late ++ until(&match?({:server_spell_go, _}, &1))

      assert objectives(shot) == [1]
      refute hidden?(shot)
      target = shot.target
      refute Enum.any?(early ++ late, &match?({:server_entity_destroy, <<^target::little-32, _::binary>>}, &1))
    end

    test "#{quest}: every shot at one creature counts" do
      {:ok, info} = Info.get(unquote(quest))
      assert [%{count: 8}] = info.objectives

      log =
        QuestLog.new([%{id: unquote(quest), state: QuestLog.state(:accepted), objectives: [0]}])

      player = %{character: %{id: nil, level: 39}, quests: log, guid: 1}
      unit = {@scrambler, {{@scrambler, :first}, 300_000}, nil}

      Enum.reduce(1..8, player, fn n, player ->
        {player, _out} = PlayerQuests.spell_succeeded(player, unquote(gun), [unit])
        assert [^n] = player.quests.quests[unquote(quest)].objectives
        player
      end)
    end
  end

  # One use of the quest's key at a creature 9 m ahead.
  defp shoot(quest, gun, faction) do
    character = System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)

    MemoryStore.save_quest(character, %{
      id: quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [0],
      reset: nil
    })

    {world, 1} = zone = start_zone(scripts: [])
    {x, y, z} = @position
    {tx, ty, tz} = position = {x, y, z - 9.0}

    target =
      spawn_creature(world, position,
        creature_id: @scrambler,
        faction: 978,
        level: 39,
        health: 14_700
      )

    conn = connection()
    row = [class: 1, level: 39, faction_id: faction]

    player =
      enter(zone, conn, id: character, position: @position, health: 100_000, character: row)

    view(target, conn)
    collect_packets(100)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(17)
      |> PacketWriter.write_bits(gun, 18)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_float32(tx)
      |> PacketWriter.write_float32(ty)
      |> PacketWriter.write_float32(tz)
      |> PacketWriter.to_binary()

    session = %{world_id: world, instance_id: 1, entity_guid: player}
    assert {:ok, _} = CastObjectiveAbility.handle(payload, %{session_data: session})
    %{character: character, quest: quest, zone: zone, player: player, target: target}
  end

  # The packets up to the first for which `wanted` holds, it included.
  defp until(wanted, packets \\ []) do
    receive do
      {:sent, op, data, _} ->
        packets = [{op, data} | packets]
        if wanted.({op, data}), do: Enum.reverse(packets), else: until(wanted, packets)
    after
      10_000 -> flunk("not sent; came: #{inspect(packets |> Enum.reverse() |> Enum.map(&elem(&1, 0)))}")
    end
  end

  defp gun_up?({:server_spell_go, data}, player), do: player in SpellPacketDecode.go(data).target_ids
  defp gun_up?(_packet, _player), do: false

  defp outcome?({:server_spell_start, data}, outcomes), do: SpellPacketDecode.start(data).spell4_id in outcomes
  defp outcome?(_packet, _outcomes), do: false

  defp objectives(shot), do: MemoryStore.dump(shot.character).quests[shot.quest].objectives
  defp hidden?(shot), do: MapSet.member?(Instance.hidden_units(shot.zone, shot.player), shot.target)
end
