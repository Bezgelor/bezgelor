defmodule BezgelorWorld.Quest.ShowAndTellTest do
  @moduledoc """
  "Show and Tell" (4766, Galeras; issue #925, GitHub #1585, #3966) as two recordings of the quest on the retail
  servers show it (`BezgelorWorld.Scripts.ShowAndTell`): the airman's way out of the cage and back, Radu's bar and lines, the threats with their phantoms and
  answers, the captive buzzbing that follows the player on its leash, the return by the airman and the lines
  after it. The steps the script owns (6583, 7525, 7551) are done by nothing else.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Scripts.ShowAndTell

  @quest 4766
  @radu 22_274
  @airman 17_621
  @captive 18_400
  @caged_airman 20_984
  @in_cage {4543.8, -859.1, -2253.1}
  @interrogation {4553.4, -857.8, -2254.7}
  # Mesmer Radu's personal unit (a designed spawn, world 51) and a place by the Captured Crimson Airman.
  @at_radu {4556.1, -856.6, -2269.6}
  @at_airman {4553.4, -857.8, -2257.0}
  # 12 m in front of the airman on the road, as the player came back in the recording; 7 m from him.
  @road {4560.0, -857.8, -2243.0}
  @near_airman {4556.0, -857.8, -2249.0}
  # A Honeysting buzzbing (21644, TargetGroup 4274) 54 m north of the airman.
  @buzzbing {4556.8, -851.4, -2201.4}
  @by_buzzbing {4558.0, -851.4, -2208.0}
  # The marker of the last step (WorldLocation2 12971), 3 m west of Radu.
  @marker {4552.92, -856.92, -2265.44}

  setup do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 862_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, ShowAndTell, nil},
          {:creature, [@airman], ShowAndTell.Airman, nil},
          {:spell, [26_718, 26_719, 26_720, 26_721], ShowAndTell.Threats, nil},
          {:spell, [26_751], ShowAndTell.Capture, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  test "the steps of the script are done by nothing else" do
    for {id, rule} <- [{6583, :interact}, {7525, :activate}, {7551, :marker}] do
      assert BezgelorWorld.Script.Registry.owned_objective?(id), "#{id} (#{rule})"
    end

    refute ObjectiveRules.stand_in_step(@radu)
  end

  # Recording 0:13.8 and 0:18.8: the bar comes as Radu is talked to, with his line; the second 5 s later.
  # The bar is a separate one above the action bar (C-F1 to C-F4): the FloatingSpellBar slot, 7.
  test "talking to Radu: the illusions' bar above the action bar and his two lines, 5 s apart", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [0, 0, 0, 0, 0], @at_radu)
    [radu] = creatures_of(zone, @radu, @at_radu, 20.0)

    Instance.entity_interact(zone, guid, radu.entity.guid)
    assert eventually(fn -> objectives(id) == [1, 0, 0, 0, 0] end, 3_000), inspect(objectives(id))
    assert line(3_000) == 158_487
    refute line(4_500)
    assert line(1_500) == 158_145
    assert bar_fields(await_packet(:server_show_action_bar, 10_000)) == {7, 138}
  end

  # Recordings: the cage shut and nobody outside it before the talk; a moment after it the other airman stands in the
  # open cage, and from 2.1 s to 4.5 s he walks out to the place of the interrogation.
  test "the airman sits in the cage until Radu is talked to, then walks out of it", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [0, 0, 0, 0, 0], @at_radu)
    [caged] = creatures_of(zone, @caged_airman, @in_cage, 5.0)
    Process.sleep(1_200)
    assert airmen(zone) == []
    refute Instance.unseen?(info(zone, guid), caged.entity.guid)

    [radu] = creatures_of(zone, @radu, @at_radu, 20.0)
    Instance.entity_interact(zone, guid, radu.entity.guid)

    assert eventually(fn -> airmen(zone) != [] end, 3_000)
    assert [airman] = airmen(zone)
    assert distance(airman.entity.position, @in_cage) < 0.5
    assert airman.spawn_def.only_for == guid
    assert Instance.unseen?(info(zone, guid), caged.entity.guid)

    assert_action(zone, {:timer, {:appear, ^guid}, 200})
    assert_action(zone, {:timer, {:walk_out, ^guid}, 2_100})
    assert eventually(fn -> by?(zone, @interrogation) end, 6_000)
  end

  # He was never within the airman's range, so nothing but the airman's arrival takes the bar from him.
  test "a player who runs off right after the talk keeps no bar", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0, 0, 0, 0], @at_radu)
    [radu] = creatures_of(zone, @radu, @at_radu, 20.0)
    Instance.entity_interact(zone, guid, radu.entity.guid)
    assert bar_fields(packet(:server_show_action_bar, 3_000)) == {7, 138}

    Instance.player_moved(zone, guid, {4620.0, -850.0, -2300.0}, nil)
    assert bar_fields(packet(:server_show_action_bar, 7_000)) == {7, 0}
  end

  # Another player on the quest has an airman of their own, who goes when they leave.
  test "each player has their own airman, who goes with them", %{id: id, zone: zone} do
    first = at(zone, id, [1, 0, 0, 0, 0], @at_airman)
    assert eventually(fn -> by?(zone, @interrogation) end, 3_000)

    other = id + 500_000
    MemoryStore.reset(other)
    on_exit(fn -> MemoryStore.reset(other) end)
    second = at(zone, other, [1, 1, 0, 0, 0], @at_airman)

    assert eventually(fn -> owners(zone) == Enum.sort([first, second]) end, 3_000)

    Instance.remove_entity(zone, second)
    assert eventually(fn -> owners(zone) == [first] end, 3_000)
    assert script_errors(zone) == []
  end

  test "clicking the airman does not learn his fear", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 0, 0, 0, 0], @at_airman)
    airman = airman(zone)
    Instance.entity_interact(zone, guid, airman.entity.guid)
    Instance.activate_unit(zone, guid, airman.entity.guid)
    Process.sleep(1_500)
    assert objectives(id) == [1, 0, 0, 0, 0]
  end

  # Recording 0:21.75 to 0:43: a wrong threat, then the buzzbing; the phantoms, the answers 3 s and 7 s on.
  test "a girrok is laughed at; the buzzbing makes him cry and does the step with Radu's line",
       %{id: id, zone: zone} do
    conn = connection()
    guid = at(zone, id, [1, 0, 0, 0, 0], @at_airman, conn)

    # (the client that sees the airman is sent his emotes; a game client is made his viewer by its view sync)
    airman = airman(zone)
    BezgelorWorld.CreatureViewers.add(airman.entity.guid, conn)

    assert bar_fields(packet(:server_show_action_bar, 3_000)) == {7, 138}

    Instance.cast_spell(zone, guid, %{spell4_id: 26_719, target_id: guid, client_cast_id: 2})

    # One after the other, half a second apart; the bar is gone meanwhile, and a second threat does nothing.
    assert_action(zone, {:timer, {:phantom, ^guid, 1}, 350, 26_719})
    assert_action(zone, {:timer, {:phantom, ^guid, 2}, 850, 26_719})
    glow = visual(airman.entity.guid)
    assert bar_fields(packet(:server_show_action_bar, 1_000)) == {7, 0}
    Instance.cast_spell(zone, guid, %{spell4_id: 26_721, target_id: guid, client_cast_id: 9})
    assert eventually(fn -> length(creatures_of(zone, 17_646, @at_airman, 15.0)) == 5 end, 3_000)
    assert creatures_of(zone, 17_647, @at_airman, 15.0) == []
    assert line(4_000) == 158_162
    assert line(5_000) == 158_186
    assert eventually(fn -> creatures_of(zone, 17_646, @at_airman, 15.0) == [] end, 2_000)
    assert objectives(id) == [1, 0, 0, 0, 0]
    # The glow about his head was put on with the threat and is taken off after 5 s.
    assert <<1::little-32, ^glow::little-32>> =
             packet(:server_spell_visual_effect_remove_list, 100)

    # The bar is back with Radu's verdict (7.5 s after the threat).
    assert bar_fields(packet(:server_show_action_bar, 3_000)) == {7, 138}

    Instance.cast_spell(zone, guid, %{spell4_id: 26_720, target_id: guid, client_cast_id: 3})
    assert eventually(fn -> length(creatures_of(zone, 17_648, @at_airman, 15.0)) == 5 end, 3_000)
    assert line(4_000) == 158_176
    # He cries (Emotes 31) as he says it, without a line in the chat: ServerEmote's silent bit.
    assert eventually(fn -> emotes() == [{29, true}, {31, true}] end, 500), inspect(emotes())
    Process.sleep(2_000)
    assert objectives(id) == [1, 0, 0, 0, 0], "the step came before Radu's line"
    assert line(4_000) == 158_185
    assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0] end, 2_000), inspect(objectives(id))
    # Nothing more: the emote plays once and ends with him standing. A cower (239) holds its pose.
    assert emotes() == [{29, true}, {31, true}]
  end

  # Recording 0:54 to 0:59: the caught buzzbing gives way to the captive, which follows on its leash.
  test "the capture: the captive takes the buzzbing's place and follows the player", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [1, 1, 0, 0, 0], @by_buzzbing)
    [buzzbing | _] = creatures_of(zone, 21_644, @buzzbing, 10.0)

    Instance.cast_spell(zone, guid, %{
      spell4_id: 26_751,
      target_id: buzzbing.entity.guid,
      client_cast_id: 4
    })

    assert eventually(fn -> creatures_of(zone, @captive, @buzzbing, 15.0) != [] end, 5_000)
    assert MapSet.member?(info(zone, guid)[:script_hidden] || MapSet.new(), buzzbing.entity.guid)
    # The capture is the use of the buzzbing (6606): a quest zone ability's script uses the unit.
    assert eventually(fn -> objectives(id) == [1, 1, 1, 0, 0] end, 3_000), inspect(objectives(id))

    Instance.player_moved(zone, guid, @road, nil)

    assert eventually(
             fn ->
               case creatures_of(zone, @captive, @road, 60.0) do
                 [c] -> distance(c.entity.position, @road) < 10.0
                 _ -> false
               end
             end,
             10_000
           )
  end

  # Recording 1:00.7 to 1:15.25: the return 7 m in front of the airman, his confession at 3 s, Radu at 8 s
  # (the captive gone) and 12 s, the last step at 14.5 s.
  test "the return by the airman, the lines after it, and the last step 14.5 s later", %{
    id: id,
    zone: zone
  } do
    conn = connection()
    guid = at(zone, id, [1, 1, 1, 0, 0], @road, conn)
    airman = airman(zone)
    BezgelorWorld.CreatureViewers.add(airman.entity.guid, conn)
    Instance.zone_entered(zone, guid, 1)
    assert eventually(fn -> creatures_of(zone, @captive, @road, 15.0) != [] end, 3_000)
    Process.sleep(1_000)
    assert objectives(id) == [1, 1, 1, 0, 0], "12 m from the airman is not the return"

    Instance.player_moved(zone, guid, @near_airman, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 0] end, 2_000), inspect(objectives(id))
    assert emotes() == []
    assert line(4_000) == 158_431
    assert eventually(fn -> emotes() == [{31, true}] end, 500), inspect(emotes())
    assert line(6_000) == 158_432
    assert eventually(fn -> creatures_of(zone, @captive, @near_airman, 30.0) == [] end, 1_000)
    assert line(5_000) == 177_403

    # He walks back into the cage with Radu's last line, and is gone from it as the last step is done.
    Process.sleep(1_500)
    assert objectives(id) == [1, 1, 1, 1, 0]
    assert [airman] = airmen(zone)
    # (on his way: 1.7 s of the 2.3 s behind him)
    assert distance(airman.entity.position, @in_cage) < 5.0
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 1] end, 2_000), inspect(objectives(id))
    assert eventually(fn -> airmen(zone) == [] end, 1_000)
    [caged] = creatures_of(zone, @caged_airman, @in_cage, 5.0)
    assert eventually(fn -> not Instance.unseen?(info(zone, guid), caged.entity.guid) end, 1_000)
    assert emotes() == [{31, true}]
  end

  # A zone change (a subzone on the way, a teleport) while the lines run: the last step still waits for them.
  test "a zone change after the return does not do the last step early", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1, 1, 0, 0], @road)
    Instance.zone_entered(zone, guid, 1)
    assert eventually(fn -> creatures_of(zone, @captive, @road, 15.0) != [] end, 3_000)

    Instance.player_moved(zone, guid, @near_airman, nil)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 0] end, 2_000), inspect(objectives(id))
    Instance.zone_entered(zone, guid, 2)
    Process.sleep(2_000)
    assert objectives(id) == [1, 1, 1, 1, 0]

    # Nor does it start the lines again: the last step comes 14.5 s after the return, not after the entry.
    Process.sleep(2_000)
    Instance.zone_entered(zone, guid, 3)

    assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 1] end, 12_000),
           inspect(objectives(id))
  end

  test "Radu's marker does not do the last step", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1, 1, 1, 0], @at_radu)
    Instance.player_moved(zone, guid, @marker, nil)
    Process.sleep(1_500)
    assert objectives(id) == [1, 1, 1, 1, 0]
  end

  test "abandoning the quest takes the captive and the airman away", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1, 1, 0, 0], @road)
    Instance.zone_entered(zone, guid, 1)
    assert eventually(fn -> creatures_of(zone, @captive, @road, 15.0) != [] end, 3_000)

    airman(zone)
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> creatures_of(zone, @captive, @road, 30.0) == [] end, 3_000)
    assert eventually(fn -> airmen(zone) == [] end, 1_000)
  end

  # Dead as the bar was due back: it comes as they wake on the spot.
  test "a player who dies after a wrong threat has the bar again on waking", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 0, 0, 0, 0], @at_airman)
    assert bar_fields(packet(:server_show_action_bar, 4_000)) == {7, 138}
    Instance.cast_spell(zone, guid, %{spell4_id: 26_719, target_id: guid, client_cast_id: 2})
    assert bar_fields(packet(:server_show_action_bar, 1_000)) == {7, 0}

    Instance.fall_landed(zone, guid, 60.0)
    Process.sleep(8_500)
    refute has_bar?(zone, guid)
    Instance.resurrect(zone, guid, BezgelorWorld.Death.flag(:wake_here))
    assert eventually(fn -> has_bar?(zone, guid) end, 3_000)
  end

  # Nothing of the threat is left, and the quest can be taken and the airman threatened again.
  test "abandoning the quest with a threat under way ends the threat", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 0, 0, 0, 0], @at_airman)
    airman(zone)
    Instance.cast_spell(zone, guid, %{spell4_id: 26_719, target_id: guid, client_cast_id: 2})
    assert eventually(fn -> creatures_of(zone, 17_646, @at_airman, 15.0) != [] end, 3_000)

    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> creatures_of(zone, 17_646, @at_airman, 15.0) == [] end, 2_000)
    assert airmen(zone) == []
    assert script_state(zone, "ShowAndTell").threatened == MapSet.new()
    Process.sleep(1_500)
    assert creatures_of(zone, 17_646, @at_airman, 15.0) == []
  end

  test "a threat is its own player's: another's bar stays, and the phantoms are not theirs", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [1, 0, 0, 0, 0], @at_airman)
    assert bar_fields(packet(:server_show_action_bar, 4_000)) == {7, 138}

    other = id + 500_000
    MemoryStore.reset(other)
    on_exit(fn -> MemoryStore.reset(other) end)
    second = at(zone, other, [1, 0, 0, 0, 0], @at_airman)
    assert bar_fields(packet(:server_show_action_bar, 4_000)) == {7, 138}
    assert owners(zone) == Enum.sort([guid, second])

    Instance.cast_spell(zone, guid, %{spell4_id: 26_719, target_id: guid, client_cast_id: 2})
    assert eventually(fn -> length(creatures_of(zone, 17_646, @at_airman, 15.0)) == 5 end, 5_000)
    phantoms = creatures_of(zone, 17_646, @at_airman, 15.0)
    assert Enum.uniq(for(p <- phantoms, do: p.spawn_def.only_for)) == [guid]
    assert bar_fields(packet(:server_show_action_bar, 1_000)) == {7, 0}
    refute_received {:sent, :server_show_action_bar, _, _}
    assert has_bar?(zone, second)
    refute has_bar?(zone, guid)
  end

  defp has_bar?(zone, guid),
    do: Enum.any?(info(zone, guid).auras, fn {_, aura} -> aura[:spell4_id] == 26_722 end)

  defp at(zone, id, progress, position, conn \\ nil) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid = enter(zone, conn || connection(), id: id, position: position, character: [level: 15])
    Instance.player_moved(zone, guid, position, nil)
    guid
  end

  defp airmen(zone), do: creatures_of(zone, @airman, @interrogation, 30.0)
  defp owners(zone), do: zone |> airmen() |> Enum.map(& &1.spawn_def.only_for) |> Enum.sort()

  defp by?(zone, place),
    do: match?([_ | _], creatures_of(zone, @airman, place, 0.5))

  # The player's airman, who is there a moment after they come into the world.
  defp airman(zone) do
    assert eventually(fn -> airmen(zone) != [] end, 3_000)
    [airman] = airmen(zone)
    airman
  end

  # The lines of the quest's script (LocalizedText ids), as the NPC Say chat carries them.
  @lines [
    158_487,
    158_145,
    158_161,
    158_162,
    158_176,
    158_177,
    158_186,
    158_185,
    158_431,
    158_432,
    177_403
  ]

  # The next of those lines a unit says (ServerChat NPC Say: its text, read back to its id), or nil.
  defp line(timeout) do
    receive do
      {:sent, :server_chat, data, _} ->
        text = chat_text(data)

        case Enum.find(@lines, &(BezgelorData.get_text(&1) == {:ok, text})) do
          nil -> line(timeout)
          id -> id
        end
    after
      timeout -> nil
    end
  end

  # ServerChat's text (`BezgelorProtocol.Packets.World.ServerChat.write/2`): channel 14 bits, chat id 64, three
  # flags, the sender's realm 14 and id 64, name and realm (wide strings), presence 3, then the text.
  defp chat_text(data) do
    alias BezgelorProtocol.PacketReader
    r = PacketReader.new(data)

    r =
      Enum.reduce([14, 64, 3, 14, 64], r, fn bits, r ->
        {:ok, _, r} = PacketReader.read_bits(r, bits)
        r
      end)

    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end

  # The emotes sent so far: {Emotes id, silent} (ServerEmote: id 14 bits, seed, source, target, targeted, silent).
  defp emotes do
    alias BezgelorProtocol.PacketReader

    for {:sent, :server_emote, data, _} <- Process.info(self(), :messages) |> elem(1) do
      r = PacketReader.new(data)
      {:ok, id, r} = PacketReader.read_bits(r, 14)
      {:ok, _, r} = PacketReader.read_bits(r, 96)
      {:ok, _targeted, r} = PacketReader.read_bits(r, 1)
      {:ok, silent, _} = PacketReader.read_bits(r, 1)
      {id, silent == 1}
    end
  end

  defp info(zone, guid) do
    {w, i} = zone
    :sys.get_state(Instance.via_tuple(w, i)).player_info[guid]
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  # The handle of VisualEffect 10754 put on the unit (ServerSpellVisualListAdd).
  defp visual(unit) do
    assert_receive {:sent, :server_spell_visual_list_add, data, :ok}, 2_000

    case BezgelorProtocol.PacketReader.new(data) |> bits([32, 32, 32, 17]) do
      [1, handle, ^unit, 10_754] -> handle
      _the_effects_a_unit_is_created_with -> visual(unit)
    end
  end

  defp bits(reader, sizes) do
    {values, _reader} =
      Enum.map_reduce(sizes, reader, fn size, r ->
        {:ok, value, r} = BezgelorProtocol.PacketReader.read_bits(r, size)
        {value, r}
      end)

    values
  end

  # The next packet of the opcode; those of other opcodes stay (`await_packet/2` drops them, the emotes too).
  defp packet(opcode, timeout) do
    assert_receive {:sent, ^opcode, data, :ok}, timeout
    data
  end

  # ServerShowActionBar's {ShortcutSet slot, ActionBarShortcutSet}.
  defp bar_fields(bin) do
    r = BezgelorProtocol.PacketReader.new(bin)
    {:ok, slot, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
    {:ok, set, _} = BezgelorProtocol.PacketReader.read_bits(r, 14)
    {slot, set}
  end
end
