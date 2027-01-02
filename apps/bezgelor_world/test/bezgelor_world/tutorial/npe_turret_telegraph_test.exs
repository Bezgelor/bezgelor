defmodule BezgelorWorld.Tutorial.NpeTurretTelegraphTest do
  @moduledoc """
  Where a creature's telegraph is drawn, where it is tested, and which way the creature faces
  meanwhile, on the New Player Experience's Sim-Turrets (playtest of the Exile lane: the line
  first drawn the opposite way yet hitting; hit from just outside the line; the model turning
  after the player while the line stayed put; a creature's telegraph filling on over its corpse).

  The turret's Charging (86978 here, 85469 in the Exile lane: an 8 s cast, one Spell4Telegraph row,
  TelegraphDamage 16212, a Rectangle 3 / 10 / 30 with targetTypeFlags 0x1) is placed on the caster.
  The client draws such a row itself, on the caster each frame along its current heading
  (0x140546e60 -> 0x14054b1b0 -> 0x1405b42d0). The server places it at the cast's start along the
  yaw to the target and tests it there at the end. These turrets are spawned by the instance data
  as entity type 0, so the client turns them as any creature (the Exile lane's captured turrets,
  entity type 13, are aimed by the client instead: `NpeExileTurretAimTest`). So:

    * the creature is turned to that yaw (a SetRotation) before the start goes out, which also ends
      the client's turning it to its target (SetRotationFaceUnit, sent when it took the player on);
    * it holds that facing for the whole cast: no command turns it until the cast is done, and then
      it faces its target again;
    * a creature that dies mid-cast ends the cast on its viewers' clients at once
      (ServerSpellInterrupted1 with CastResult CasterMovement, the result for which the client ends
      every telegraph of the spell), and nothing lands from it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.{Encounter, EncounterSpec}
  alias BezgelorWorld.Scripts.TutorialMap
  alias BezgelorWorld.Test.SpellPacketDecode

  @turret 74_862
  @charging 86_978
  @quest 10_524
  @turret_spot {80.83, -864.21, 426.11}
  @far {150.0, -855.0, 470.0}
  @caster_movement 0x22

  setup do
    id = 62_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for q <- [10_521, 10_532, 10_533],
        do: MemoryStore.save_quest(id, %{id: q, state: 3, flags: 0, objectives: [], reset: nil})

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: [5, 1, 1, 1, 0, 0],
      reset: nil
    })

    bindings =
      for {_source, spec} <- EncounterSpec.load_instance_encounters(),
          spec.creature_id in [73_494, @turret],
          do: {:creature, [spec.creature_id], Encounter, spec}

    zone =
      start_zone(
        world_id: 3460,
        instance_id: 720_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, TutorialMap, nil} | bindings]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: @far,
        character: [faction_id: 166, race: 12, class: 4, level: 1],
        health: 100_000,
        luck: false
      )

    [turret | _] =
      eventually(
        fn -> match?([_ | _], l = creatures_of(zone, @turret, @turret_spot, 3.0)) && l end,
        2_000
      ) ||
        flunk("no turret")

    {:ok, zone: zone, guid: guid, turret: turret.entity.guid}
  end

  defp stand(zone, guid, at) do
    Instance.player_moved(zone, guid, at, {Telegraph.angle_to(at, @turret_spot), 0.0, 0.0})
    _ = Instance.info(zone)
  end

  defp offset({x, y, z}, {dx, dy, dz}), do: {x + dx, y + dy, z + dz}

  # Packets up to and including the turret's next Charging start (at most `ms`).
  defp until_charging(turret, ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    take_until_charging(turret, deadline, [])
  end

  defp take_until_charging(turret, deadline, acc) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        acc = [{op, data} | acc]

        if op == :server_spell_start and
             match?(%{caster_id: ^turret, spell4_id: @charging}, SpellPacketDecode.start(data)),
           do: Enum.reverse(acc),
           else: take_until_charging(turret, deadline, acc)
    after
      left ->
        flunk(
          "no Charging from the turret within the wait: #{inspect(Enum.map(acc, &elem(&1, 0)))}"
        )
    end
  end

  # The turret's facing commands among `packets`, in order.
  defp turns(packets, turret) do
    for {:server_entity_command, data} <- packets,
        %{guid: ^turret, commands: commands} <- [SpellPacketDecode.entity_command(data)],
        command <- commands,
        match?({:set_rotation, _}, command) or match?({:face_unit, _}, command),
        do: command
  end

  defp interrupted(packets) do
    for {:server_spell_interrupted1, data} <- packets do
      r = PacketReader.new(data)
      {:ok, id, r} = PacketReader.read_uint32(r)
      {:ok, result, r} = PacketReader.read_bits(r, 9)
      {:ok, caster, _} = PacketReader.read_uint32(r)
      {id, result, caster}
    end
  end

  defp same_angle?(a, b),
    do: abs(:math.fmod(a - b + 3 * :math.pi(), 2 * :math.pi()) - :math.pi()) < 0.01

  defp now, do: System.monotonic_time(:millisecond)

  test "the turret turns to the player before its Charging starts, and the telegraph is placed along that facing",
       %{zone: zone, guid: guid, turret: turret} do
    collect_packets(0)
    # South of it (+z), 20 m away, inside its 30 m line.
    me = offset(@turret_spot, {0.0, 0.0, 20.0})
    stand(zone, guid, me)

    packets = until_charging(turret, 6_000)
    {:server_spell_start, start} = List.last(packets)
    %{telegraphs: [%{telegraph_id: 16_212, yaw: telegraph_yaw}]} = SpellPacketDecode.start(start)
    want = Telegraph.angle_to(@turret_spot, me)
    assert same_angle?(telegraph_yaw, want), "telegraph yaw #{telegraph_yaw}, want #{want}"

    # The last facing command before the start is a fixed facing along the telegraph: the client
    # draws the line from the facing it sees, and is no longer turning the turret after the player.
    case List.last(turns(packets, turret)) do
      {:set_rotation, yaw} ->
        assert same_angle?(yaw, telegraph_yaw), "turned to #{yaw}, the telegraph #{telegraph_yaw}"

      other ->
        flunk(
          "the turret was not turned to its telegraph before the start: last facing #{inspect(other)}"
        )
    end
  end

  # Playtest (Dominion lane): "They aim at me, telegraph starts, I move out of the telegraph, then
  # right as they fire the telegraph re-aims at me and hits." The turn back to the player went out
  # as the cast bar ended, before or with the shot, and the client swung the line with the turret.
  test "a player who leaves the line during the wind-up is not hit, and the turret turns to them only after the cast has finished",
       %{zone: zone, guid: guid, turret: turret} do
    collect_packets(0)
    me = offset(@turret_spot, {0.0, 0.0, 20.0})
    stand(zone, guid, me)
    packets = until_charging(turret, 6_000)
    {:server_spell_start, start} = List.last(packets)
    %{server_unique_id: cast_id, telegraphs: [%{yaw: yaw}]} = SpellPacketDecode.start(start)
    started = now()
    {:ok, %{health: before}} = Instance.get_entity(zone, guid)

    # Out of the line, 4.5 m to its side, while it charges.
    aside = offset(me, {4.5, 0.0, 0.0})
    stand(zone, guid, aside)

    # The server keeps the yaw it will test with.
    assert {rotation_yaw, _, _} = Instance.get_creature(zone, turret).entity.rotation
    assert same_angle?(rotation_yaw, yaw)

    # It fires and misses (checked as the zone has it, before its next charge, aimed at the player
    # where they now stand, can land).
    until = charging_until(zone, turret) || flunk("not charging")
    Process.sleep(until - now() + 800)
    assert {:ok, %{health: ^before}} = Instance.get_entity(zone, guid)

    # Through the cast, its shot (ServerSpellGo) and on to its ServerSpellFinish no command turns it,
    # unless its next charge has begun by then (every 10 s, 2 s after the shot, as the finish waits
    # for its 2 s Fluff row). (Packets in the order they were sent: the oracle's check of each can
    # make them arrive here late.)
    packets = collect_packets(max(12_500 - (now() - started), 0))
    {to_go, from_go} = Enum.split_while(packets, &(not go_of?(&1, cast_id)))
    assert from_go != [], "no ServerSpellGo of the Charging"

    # The shot lists the player for its Fluff alone, without 0x4: the client plays no hit reaction (#1622).
    {:server_spell_go, go} = hd(from_go)
    assert [0x2] = for(%{unit_id: ^guid, flags: flags} <- SpellPacketDecode.go(go).targets, do: flags)

    {window, rest} =
      Enum.split_while(packets, &(not (finish_of?(&1, cast_id) or charging_start_of?(&1, turret, cast_id))))

    assert rest != [], "neither a ServerSpellFinish nor a next charge"
    assert length(to_go) < length(window)

    # The next charge's own turn goes out just before its start: that one is not a re-aim of this one.
    {early, next_turn} =
      case {Enum.reverse(turns(window, turret)), hd(rest)} do
        {[{:set_rotation, y} | earlier], {:server_spell_start, d}} ->
          %{telegraphs: [%{yaw: next_yaw}]} = SpellPacketDecode.start(d)
          if same_angle?(y, next_yaw), do: {Enum.reverse(earlier), [{:set_rotation, y}]}, else: {turns(window, turret), []}

        _ ->
          {turns(window, turret), []}
      end

    assert early == [], "turned before its cast finished: #{inspect(early)}"
    refute Enum.any?(interrupted(packets), &(elem(&1, 0) == cast_id))

    # Then it turns to the player again: to face them, or to aim its next charge at them.

    case next_turn ++ turns(rest, turret) do
      [{:face_unit, ^guid} | _] -> :ok
      [{:set_rotation, y} | _] -> assert same_angle?(y, Telegraph.angle_to(@turret_spot, aside))
      other -> flunk("not turned to the player after the cast: #{inspect(other)}")
    end
  end

  defp charging_start_of?({:server_spell_start, data}, turret, cast_id) do
    match?(%{caster_id: ^turret, spell4_id: @charging}, s = SpellPacketDecode.start(data)) and s.server_unique_id != cast_id
  end

  defp charging_start_of?(_packet, _turret, _cast_id), do: false

  defp finish_of?({:server_spell_finish, <<id::little-32, _::binary>>}, cast_id), do: id == cast_id
  defp finish_of?(_packet, _cast_id), do: false

  defp go_of?({:server_spell_go, data}, cast_id),
    do: SpellPacketDecode.go(data).server_unique_id == cast_id

  defp go_of?(_packet, _cast_id), do: false

  # The turret's cast under way, as the zone has it: when its cast bar ends, or nil.
  defp charging_until(zone, turret) do
    case Instance.get_creature(zone, turret) do
      %{casting_until: until} when is_integer(until) -> if until > now(), do: until
      _ -> nil
    end
  end

  test "a player inside the line when it fires is hit; one who stepped just outside it is not",
       %{zone: zone, guid: guid, turret: turret} do
    me = offset(@turret_spot, {0.0, 0.0, 20.0})
    stand(zone, guid, me)
    until = eventually(fn -> charging_until(zone, turret) end, 6_000) || flunk("no charge")
    {:ok, %{health: before}} = Instance.get_entity(zone, guid)

    # 4.5 m to the side of the line's axis: outside its 3 m half-width and the 0.5 m of the
    # player's hit radius. (Rectangle 16212: param00 3 each side of the axis, as NexusForever.)
    stand(zone, guid, offset(me, {4.5, 0.0, 0.0}))
    Process.sleep(until - now() + 800)
    assert {:ok, %{health: ^before}} = Instance.get_entity(zone, guid)

    # The next charge, standing on the axis: hit.
    stand(zone, guid, me)

    assert eventually(
             fn ->
               match?({:ok, %{health: h}} when h < before, Instance.get_entity(zone, guid))
             end,
             12_000
           ),
           "not hit inside the line"
  end

  test "a turret destroyed mid-charge ends its telegraph on the client at once, and nothing lands",
       %{zone: zone, guid: guid, turret: turret} do
    collect_packets(0)
    stand(zone, guid, offset(@turret_spot, {0.0, 0.0, 20.0}))
    eventually(fn -> charging_until(zone, turret) end, 6_000) || flunk("no charge")
    Process.sleep(1_000)
    {:ok, %{health: before}} = Instance.get_entity(zone, guid)

    :ok =
      Instance.update_creature(zone, turret, fn c -> %{c | entity: %{c.entity | health: 1}} end)

    {:ok, :killed, _} = damage(zone, turret, guid, 10)

    # Through what would have been the rest of its cast. (A fixed time: the zone's other units keep sending.)
    packets = collect_packets_for(9_000)

    {before_death, _} =
      Enum.split_while(packets, fn {op, d} ->
        not (op == :server_spell_interrupted1 and
               match?([{_, _, ^turret}], interrupted([{op, d}])))
      end)

    starts =
      for {:server_spell_start, d} <- Enum.reverse(before_death),
          %{caster_id: ^turret, spell4_id: @charging} = s <- [SpellPacketDecode.start(d)],
          do: s.server_unique_id

    cast_id = List.first(starts) || flunk("no Charging start before the death")

    assert {cast_id, @caster_movement, turret} in interrupted(packets),
           "no end of the cast: #{inspect(interrupted(packets))}"

    refute Enum.any?(
             for({:server_spell_go, d} <- packets, do: SpellPacketDecode.go(d).server_unique_id),
             &(&1 == cast_id)
           ),
           "the dead turret's Charging went off"

    assert {:ok, %{health: ^before}} = Instance.get_entity(zone, guid)
  end
end
