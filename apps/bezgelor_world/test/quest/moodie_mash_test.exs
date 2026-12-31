defmodule BezgelorWorld.Quest.MoodieMashTest do
  @moduledoc """
  "Moodie Mash" (7083 Dominion, 7084 Exile; Northern Wastes, the Ghostpyre Plains). Two of the units it counts are the
  frozen dead of an earlier expedition, the Risen Granok (33978) and the Risen Aurin (33988). The Aurin stood nowhere, and
  fifteen Released Granok (34133) stood about the plains for good.

  Recordings of the live game show what a Released one is: the ghost a Risen leaves where it falls, 0.3 to 0.65 s after
  the last hit. It says one of two lines of its own, in the chat and over its head, and is gone 6 s after that hit
  (https://www.youtube.com/watch?v=fDv2jhiOCh0&t=1201, https://www.youtube.com/watch?v=ZkX6_zUPNNc&t=962; 18 ghosts).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 1658
  @plains {-28_330.0, -742.0, -29_140.0}
  # NPCSay
  @say 20
  @friendly_to_all 219

  # {the Risen, its ghost, what the ghost says}
  @granok {33_978, 34_133, ["Ah, freedom at last.", "Finally free!"]}
  @aurin {33_988, 34_134, ["Finally free from that icy prison.", "Now I may rest."]}
  # A Moodie of the same quest.
  @moodie 33_990

  setup do
    id = 98_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 891_000 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 60_000
      )

    {:ok, id: id, zone: zone}
  end

  test "both kinds of Risen stand about the plains, and no ghost before one dies", %{zone: zone} do
    assert length(risen(zone, @granok)) == 14
    assert length(risen(zone, @aurin)) == 14
    assert ghosts(zone, @granok) == []
    assert ghosts(zone, @aurin) == []
  end

  for {quest, faction, side, kind} <- [
        {7083, 166, "a Dominion", :aurin},
        {7084, 167, "an Exile", :granok}
      ] do
    test "a Risen #{kind} counts for #{side} player and leaves its ghost for six seconds", ctx do
      {_, _, lines} = kind = kind(unquote(kind))
      quest = unquote(quest)
      on_quest(ctx.id, quest)
      [%{entity: %{guid: unit, position: {x, y, z}}} | _] = risen(ctx.zone, kind)
      guid = enter_at(ctx, unquote(faction), {x + 9.0, y, z})

      # It fights first, so it falls turned to the player (and an Aurin, who fights with its claws, beside them).
      damage(ctx.zone, unit, guid, 1)
      assert eventually(fn -> fighting?(ctx.zone, unit) end, 5_000), "the Risen does not fight"

      if unquote(kind) == :aurin,
        do: assert(eventually(fn -> away?(ctx.zone, unit, {x, y, z}) end, 5_000)),
        else: Process.sleep(500)

      flush_chat()

      died = kill(ctx.zone, guid, unit)
      assert %{entity: ghost} = eventually(fn -> List.first(ghosts(ctx.zone, kind)) end, 2_000)
      assert (now() - died) in 300..900

      # Where the Risen lies, turned as it is, and nobody's enemy.
      body = body(ctx.zone, unit)
      assert body, "the ghost took the body"
      assert distance(ghost.position, body.position) < 0.5
      assert abs(elem(body.rotation, 0)) > 0.5, "the Risen did not fall turned to the player"
      assert_in_delta elem(ghost.rotation, 0), elem(body.rotation, 0), 0.01
      assert ghost.faction == @friendly_to_all

      {channel, speaker, line} = said!()
      assert {channel, speaker} == {@say, ghost.guid}
      assert line in lines

      # The body is not the ghost's to take: it lies there when the ghost has gone.
      assert eventually(fn -> ghosts(ctx.zone, kind) == [] end, 7_000), "the ghost stays"
      assert (now() - died) in 5_700..6_600
      assert body(ctx.zone, unit), "the ghost took the body with it"

      # (the step is a bar, not a count of heads)
      assert eventually(fn -> hd(counted(ctx.id, quest)) > 0 end, 2_000),
             "the kill counted nothing"

      assert script_errors(ctx.zone) == []
    end
  end

  test "two that die one after the other leave a ghost each, for its own six seconds", ctx do
    [%{entity: first}, %{entity: second} | _] = risen(ctx.zone, @granok)
    guid = enter_at(ctx, 167, first.position)

    died = kill(ctx.zone, guid, first.guid)
    Process.sleep(2_000)
    kill(ctx.zone, guid, second.guid)
    assert eventually(fn -> length(ghosts(ctx.zone, @granok)) == 2 end, 2_000), "not two ghosts"

    assert eventually(fn -> length(ghosts(ctx.zone, @granok)) == 1 end, 6_000)
    assert (now() - died) in 5_700..6_600
    [%{entity: left}] = ghosts(ctx.zone, @granok)
    assert distance(left.position, second.position) < 5.0, "the second one's ghost went first"

    assert eventually(fn -> ghosts(ctx.zone, @granok) == [] end, 4_000)
    assert (now() - died) in 7_700..8_900
  end

  test "a Moodie leaves none", ctx do
    [%{entity: moodie} | _] = creatures_of(ctx.zone, @moodie, @plains, 300.0)
    guid = enter_at(ctx, 167, moodie.position)
    kill(ctx.zone, guid, moodie.guid)
    Process.sleep(1_500)
    assert ghosts(ctx.zone, @granok) == []
    assert ghosts(ctx.zone, @aurin) == []
  end

  defp kind(:granok), do: @granok
  defp kind(:aurin), do: @aurin

  # The dead `unit` while its body lies there, nil once it has been taken away.
  defp body(zone, unit) do
    case Instance.get_creature(zone, unit) do
      %{entity: %{health: 0} = entity} = c -> if not Map.get(c, :despawned, false), do: entity
      _ -> nil
    end
  end

  defp fighting?(zone, unit), do: Instance.get_creature(zone, unit).ai.state == :combat

  defp away?(zone, unit, from),
    do: distance(Instance.get_creature(zone, unit).entity.position, from) > 3.0

  defp flush_chat do
    receive do
      {:sent, :server_chat, _, _} -> flush_chat()
    after
      0 -> :ok
    end
  end

  defp risen(zone, {risen, _, _}), do: creatures_of(zone, risen, @plains, 300.0)
  defp ghosts(zone, {_, ghost, _}), do: creatures_of(zone, ghost, @plains, 300.0)

  # Kills `unit` in one hit and gives the time.
  defp kill(zone, guid, unit) do
    assert {:ok, :killed, _} = damage(zone, unit, guid, 100_000_000)
    now()
  end

  defp enter_at(ctx, faction, position) do
    enter(ctx.zone, connection(),
      id: ctx.id,
      position: position,
      health: 1_000_000,
      character: [level: 50, faction_id: faction]
    )
  end

  defp on_quest(id, quest),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 0,
        objectives: [0],
        reset: nil
      })

  defp counted(id, quest), do: MemoryStore.dump(id).quests[quest].objectives

  # The next line in the chat: `{channel, the speaker's unit, words}`.
  defp said! do
    assert_receive {:sent, :server_chat, data, verdict}, 2_000
    assert verdict == :ok
    r = PacketReader.new(data)
    {:ok, channel, r} = PacketReader.read_bits(r, 14)
    {:ok, _, r} = PacketReader.read_bits(r, 64 + 3 + 14 + 64)
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 3)
    {:ok, text, r} = PacketReader.read_wide_string(r)
    # (no formats, the cross-faction bit, the message id)
    {:ok, 0, r} = PacketReader.read_bits(r, 5 + 1 + 16)
    {:ok, unit, _} = PacketReader.read_bits(r, 32)
    {channel, unit, text}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp now, do: System.monotonic_time(:millisecond)
end
