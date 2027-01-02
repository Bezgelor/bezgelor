defmodule BezgelorWorld.Quest.ScientistLuskTest do
  @moduledoc """
  Scientist Lusk of "Indigenous Intelligence" (3668, Northern Wilds; GitHub #1341) as three recordings of the retail quest
  show him (`BezgelorWorld.Scripts.ScientistLusk`): he sits in the soup of the Skeech Pot, says one line to the player who
  finds him, goes under and is gone for them.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorCore.EntityClock
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityCommand
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Test.SpellPacketDecode

  @quest 3668
  @lusk 12_484
  # The Skeech Pot of the captured world, which is the pot of the client's map.
  @pot 18_686
  # The pot in the client's collision mesh: the bottom of its bowl in the middle, and its rim. The wall begins 0.8 m off the middle.
  @bowl -710.546
  @rim -709.481
  @line 422_426
  @beside {4803.5, -711.0, -5653.5}
  @patience 30_000

  setup do
    id = 94_000 + 10 * System.unique_integer([:positive])
    for n <- [id, id + 1], do: MemoryStore.reset(n)
    on_exit(fn -> for n <- [id, id + 1], do: MemoryStore.reset(n) end)

    zone =
      start_zone(
        world_id: 426,
        instance_id: 940_000 + System.unique_integer([:positive]),
        # (as on a live server)
        scripts: nil,
        load_timeout: 120_000
      )

    {:ok, id: id, zone: zone}
  end

  test "he sits in the pot, clear of its wall, and is held at his height", c do
    assert [pot] = creatures_of(c.zone, @pot, @beside, 10.0)
    assert [lusk] = creatures_of(c.zone, @lusk, @beside, 100.0)
    {px, _, pz} = pot.entity.position
    {x, y, z} = lusk.entity.position
    off = :math.sqrt((x - px) ** 2 + (z - pz) ** 2)
    assert off < 0.4, "he is #{Float.round(off, 2)} m from the middle of the pot"
    assert y > @bowl and y < @rim - 0.7, "at #{y} he is not in the soup up to his shoulders"

    # (The pot can reach the client after him: let down onto what is there then, he would sit under it.)
    assert lusk.spawn_def[:keep_height] == true
  end

  test "found, he says his line, goes under 5 s later and is gone 2 s after that, for that player alone",
       c do
    other = join(c, c.id + 1, [0, 0, 0], quiet())
    guid = join(c, c.id, [0, 0, 0])
    lusk = lusk(c.zone)
    {x, y, z} = lusk.entity.position
    unit = lusk.entity.guid

    # (He says his line between these two, which a busy machine puts apart. When he goes under is the server's own time.)
    asked = now()
    Instance.entity_interact(c.zone, guid, unit)
    assert said(@line), "he says nothing"
    found = now()
    refute hidden?(c.zone, guid, unit)

    {at, commands} = told(c, guid, unit)
    assert at - asked >= 4_000 and at - found <= 6_000,
           "he goes under #{at - asked} ms after he was asked, #{at - found} ms after his line"

    assert %{positions: [{^x, ^y, ^z}, {^x, low, ^z}]} =
             Enum.find(commands, &(&1.type == :set_position_path))

    assert_in_delta y - low, 1.3, 0.001

    assert eventually(fn -> hidden?(c.zone, guid, unit) end, @patience)
    gone = now()

    assert gone - asked >= 6_000 and gone - found <= 8_000,
           "he is gone #{gone - asked} ms after he was asked, #{gone - found} ms after his line"

    # The other player on the quest still has him, where he was.
    refute hidden?(c.zone, other, unit)
    refute_received {:other_told, ^unit}
    assert lusk(c.zone).entity.position == {x, y, z}
    assert script_errors(c.zone) == []
  end

  test "who has found him does not see him on coming back, until they drop the quest", c do
    unit = lusk(c.zone).entity.guid
    guid = join(c, c.id, [1, 2, 0])
    assert eventually(fn -> hidden?(c.zone, guid, unit) end, @patience)
    handed_in = join(c, c.id + 1, [1, 5, 1], quiet(), 3)

    assert eventually(fn -> hidden?(c.zone, handed_in, unit) end, @patience),
           "seen after the hand-in"

    Instance.quest_abandon(c.zone, guid, @quest)
    assert eventually(fn -> not hidden?(c.zone, guid, unit) end, @patience)
  end

  test "who has not found him sees him, with the quest or without it", c do
    unit = lusk(c.zone).entity.guid
    with_quest = join(c, c.id, [0, 0, 0])
    without = enter(c.zone, quiet(), id: c.id + 1, position: @beside, character: [level: 6])
    _ = Instance.info(c.zone)
    refute hidden?(c.zone, with_quest, unit)
    refute hidden?(c.zone, without, unit)
  end

  test "the quest dropped as he goes under: he sits in his pot again and stays", c do
    guid = join(c, c.id, [0, 0, 0])
    lusk = lusk(c.zone)
    unit = lusk.entity.guid
    Instance.entity_interact(c.zone, guid, unit)
    told(c, guid, unit)
    Instance.quest_abandon(c.zone, guid, @quest)
    {_, commands} = told(c, guid, unit)
    assert Enum.find(commands, &(&1.type == :set_position)).position == lusk.entity.position
    Process.sleep(3_000)
    refute hidden?(c.zone, guid, unit)
  end

  defp join(c, id, objectives, conn \\ nil, state \\ 1) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: objectives,
      checklist: %{},
      reset: nil
    })

    enter(c.zone, conn || connection(), id: id, position: @beside, character: [level: 6])
  end

  # The connection of a second player: the test hears only which units their client is told to move, `{:other_told, unit}`.
  defp quiet do
    test = self()
    relay = spawn_link(fn -> relay(test) end)
    connection(relay)
  end

  defp relay(test) do
    receive do
      {:sent, :server_entity_command, data, _} ->
        send(test, {:other_told, SpellPacketDecode.entity_command(data).guid})

      _ ->
        :ok
    end

    relay(test)
  end

  defp lusk(zone) do
    [lusk] = creatures_of(zone, @lusk, @beside, 100.0)
    lusk
  end

  defp hidden?({world, instance}, guid, unit) do
    info = :sys.get_state(Instance.via_tuple(world, instance), @patience).player_info[guid]
    Instance.unseen?(info, unit)
  end

  defp said(id, timeout \\ 5_000) do
    {:ok, text} = BezgelorData.get_text(id)

    receive do
      {:sent, :server_chat, data, _} -> chat_text(data) == text or said(id, timeout)
    after
      timeout -> false
    end
  end

  # What the player's client is next told about the unit's movement, and when the server sent it (ServerEntityCommand).
  defp told(c, guid, unit) do
    receive do
      {:sent, :server_entity_command, data, verdict} ->
        if SpellPacketDecode.entity_command(data).guid == unit do
          assert verdict == :ok
          sent_last(c, guid, unit)
        else
          told(c, guid, unit)
        end
    after
      10_000 -> flunk("he stays as he is")
    end
  end

  defp sent_last(c, guid, unit) do
    for(
      {_, {:packet, ^guid, %ServerEntityCommand{guid: ^unit} = p}} <- actions(c.zone),
      do: {p.time, p.commands}
    )
    |> List.last()
  end

  # ServerChat's text: channel 14 bits, chat id 64, three flags, the sender's realm 14 and id 64, name and realm (wide
  # strings), presence 3, then the text.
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

  defp now, do: EntityClock.now()
end
