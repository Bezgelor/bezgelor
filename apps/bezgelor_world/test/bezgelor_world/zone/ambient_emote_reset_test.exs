defmodule BezgelorWorld.Zone.AmbientEmoteResetTest do
  @moduledoc """
  An ambient emote ends: the creature goes back to its idle stand state.

  Every Emotes row an ambient emote uses but one changes the stand state (`ChangesStandState`, StandState 7), and the
  client holds that pose, looping its animation and sound, until the unit's stand state changes again (WildStar64
  0x1404739b0 calls 0x14045bf30, which stores the state and the emote id on the unit). A creature that played one and
  was never put back stood in it for good, which sounded like an alarm. Lowland Hatchlings (Creature2 33435) in the
  Auroria world (22), near the Bio-Mech Facility, are the case a player reported.

  The state it goes back to is the one it was created in, Stand for every spawn with ambient emotes, as the client
  itself does for an emote of 0 (0x1404739b0 calls 0x14045bf30 with 0, 0). Not State0: a few models draw that
  differently. The Caretaker's hologram (EldanCaretaker.m3) is off in it, so the Caretaker of The Strange Glade went out
  3 s after each of his emotes and came back with the next one (#2482).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityStandState}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @world 22
  @hatchling 33_435
  @caretaker 38_401
  @stand ServerEntityStandState.stand()
  @state1 ServerEntityStandState.state1()
  @watcher EntityId.player(74)
  @character %{id: 74, name: "Watcher", race: 1, sex: 0, class: 1, level: 50, faction_id: 166}

  setup do
    {:ok, _pid} = InstanceSupervisor.start_instance(@world, 1, %{id: @world, name: "Auroria"})
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
    {:ok, zone: {@world, 1}}
  end

  test "a Hatchling that played an ambient emote is put back to its idle stand state", %{
    zone: zone
  } do
    bird =
      zone
      |> wait_for_creatures()
      |> Creatures.list()
      |> Enum.find(&(&1.entity.creature_id == @hatchling))

    guid = bird.entity.guid
    {x, y, z} = bird.entity.position
    conn = enter(zone, {x + 6.0, y, z}, self())
    BezgelorWorld.CreatureViewers.add(guid, conn)

    # The first emote comes within one gap (19.5 s) of the creature's first idle tick.
    assert_receive {:sent, :server_emote, <<_::binary>>}, 45_000

    assert next_stand_state(guid) == {@stand, 0}
  end

  test "the Caretaker stays lit at each of his three places in Wilderrun", %{zone: zone} do
    caretakers =
      zone
      |> wait_for_creatures()
      |> Creatures.list()
      |> Enum.filter(&(&1.entity.creature_id == @caretaker))

    # The captured one and the two at the receiver locations of 7759 and 7760.
    assert length(caretakers) == 3

    for %{entity: %{guid: guid, position: {x, y, z}}} = caretaker <- caretakers do
      conn = enter(zone, {x + 4.0, y, z}, self())
      BezgelorWorld.CreatureViewers.add(guid, conn)
      emote_due(zone, guid)

      assert_receive {:sent, :server_emote, <<_::binary>>}, 5_000
      assert next_stand_state(guid) == {created_in(caretaker), 0}
      assert created_in(caretaker) == @stand
    end
  end

  test "a creature that a script keeps in another stand state goes back to that one", %{
    zone: zone
  } do
    bird =
      zone
      |> wait_for_creatures()
      |> Creatures.list()
      |> Enum.find(&(&1.entity.creature_id == @hatchling))

    guid = bird.entity.guid
    {x, y, z} = bird.entity.position

    # As `{:keep_stand_state, who, state}` keeps it: with the spawn.
    change(zone, guid, fn c ->
      put_in(c, [:spawn_def, :stat_overrides], [%{stat_id: 12, value: @state1}])
    end)

    conn = enter(zone, {x + 6.0, y, z}, self())
    BezgelorWorld.CreatureViewers.add(guid, conn)
    emote_due(zone, guid)

    assert_receive {:sent, :server_emote, <<_::binary>>}, 5_000
    assert next_stand_state(guid) == {@state1, 0}
  end

  # The StandState in the packet a player who comes now is sent.
  defp created_in(creature) do
    Enum.find_value(ServerEntityCreate.from_creature(creature).stats, @stand, fn
      {12, _type, state} -> trunc(state)
      _ -> nil
    end)
  end

  # `{StandState, emote}` of the next ServerEntityStandState of the unit.
  defp next_stand_state(guid) do
    assert_receive {:sent, :server_entity_stand_state, <<^guid::little-32, rest::binary>>}, 10_000
    <<bits::little-24>> = rest
    {Bitwise.band(bits, 0xF), Bitwise.band(Bitwise.bsr(bits, 4), 0x3FFF)}
  end

  # Its next ambient emote is due at its next tick.
  defp emote_due(zone, guid),
    do: change(zone, guid, &Map.put(&1, :next_emote_at, System.monotonic_time(:millisecond)))

  defp change({world, instance}, guid, fun) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.zone_creatures.creatures[guid], fun)
    end)

    :ok
  end

  defp enter(zone, position, test) do
    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: @watcher,
      type: :player,
      name: "Watcher",
      level: 50,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 10_000,
      max_health: 10_000
    }

    :ok = Instance.enter(zone, player, @character, conn)
    conn
  end

  defp creatures({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance), 60_000).zone_creatures

  defp wait_for_creatures(zone, tries \\ 600) do
    creatures = creatures(zone)

    cond do
      Enum.any?(Creatures.list(creatures), &(&1.entity.creature_id == @hatchling)) ->
        creatures

      tries == 0 ->
        flunk("the zone never spawned a Lowland Hatchling")

      true ->
        Process.sleep(100)
        wait_for_creatures(zone, tries - 1)
    end
  end
end
