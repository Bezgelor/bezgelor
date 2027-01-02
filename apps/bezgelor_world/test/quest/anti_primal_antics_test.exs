defmodule BezgelorWorld.Quest.AntiPrimalAnticsTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:kill, guid, _ctx), do: [{:hurt, guid, 200_000_000, nil}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.AntiPrimalAnticsTest do
  @moduledoc """
  "Anti-Primal Antics" (quest 10014, Blighthaven; GitHub #3872) in the real world 1061, with the units it places and the
  scripts the server binds (`BezgelorWorld.Scripts.AntiPrimalAntics`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [stop_zone: 1]

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerEntityVisualUpdate, ServerStoryPanelCustomShow}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.AntiPrimalAntics
  alias BezgelorWorld.Scripts.CustodialSuit
  alias BezgelorWorld.Spell.Prerequisite

  @moduletag timeout: 900_000
  @load_timeout 600_000

  @quest 10_014
  @controls 70_435
  @suit_unit 70_436
  @charger 70_437
  @sleazoid 70_439
  @creepoid 70_440
  @field 70_441

  @suit 80_000
  @waste 80_003
  @controls_spell 80_002
  @courtesy 79_761
  # (the summon of a hoverboard)
  @hoverboard 38_544

  @by_the_suit {3980.0, -955.5, -5626.0}
  @middle {3956.583, -923.698, -5641.73}

  describe "the rules" do
    test "a touch is a way that passes within three metres, and a jump of the position is no way" do
      at = {100.0, 50.0, 100.0}
      assert AntiPrimalAntics.passed?({94.0, 50.0, 100.0}, {106.0, 50.0, 100.0}, at)
      assert AntiPrimalAntics.passed?({94.0, 52.9, 100.0}, {106.0, 52.9, 100.0}, at)
      refute AntiPrimalAntics.passed?({94.0, 53.1, 100.0}, {106.0, 53.1, 100.0}, at)
      refute AntiPrimalAntics.passed?({94.0, 50.0, 100.0}, {96.0, 50.0, 100.0}, at)
      assert AntiPrimalAntics.passed?(at, at, at)
      refute AntiPrimalAntics.passed?({50.0, 50.0, 100.0}, {150.0, 50.0, 100.0}, at)
    end

    test "every wasteoid is in the field, apart from the others and from the intake" do
      spots = Map.values(AntiPrimalAntics.spots())
      {intake, reach} = AntiPrimalAntics.intake()
      assert length(spots) == 27

      for {_, y, _} = at <- spots do
        assert Context.distance(at, @middle) < 98.691
        # (the roof of the field's model)
        assert y < -842.8
        assert Context.distance(at, intake) > reach + 3.0
      end

      for a <- spots, b <- spots, a != b, do: assert(Context.distance(a, b) > 6.0)
    end

    test "the Jet Boost's volume is the area of the field's marker" do
      inside = %{world_id: 1061, position: @by_the_suit}
      outside = %{world_id: 1061, position: {3956.5, -950.0, -5541.0}}
      assert Prerequisite.met?(37_498, inside)
      refute Prerequisite.met?(37_497, inside)
      refute Prerequisite.met?(37_498, outside)
      assert Prerequisite.met?(37_497, outside)
      refute Prerequisite.met?(37_498, %{inside | world_id: 51})
    end

    test "a suit with no time of its own never runs down; one with a time does" do
      suit = AntiPrimalAntics.custodial()
      refute CustodialSuit.run_down?(suit, 0, 10_000_000)
      refute CustodialSuit.run_down?(%{suit | suit_ms: 60_000}, 1_000, 60_999)
      assert CustodialSuit.run_down?(%{suit | suit_ms: 60_000}, 1_000, 61_000)
    end
  end

  test "who had used the controls before finds the suit, the field and the wasteoids, and finishes the quest" do
    zone = zone()
    holder = holder([1, 0, 0])
    guid = come_in(zone, connection(), holder)
    other = come_in(zone, connection(spawn_link(&swallow/0)), holder([1, 0, 0]))
    stranger = come_in(zone, connection(spawn_link(&swallow/0)), holder(nil))

    assert eventually(fn -> length(wasteoids(zone)) == 27 end, 10_000)
    [suit] = units(zone, @suit_unit)
    [field] = units(zone, @field)
    assert sees?(zone, guid, suit) and sees?(zone, guid, field)
    refute sees?(zone, stranger, suit) or sees?(zone, stranger, field)

    for unit <- wasteoids(zone) do
      assert sees?(zone, guid, unit) and sees?(zone, other, unit)
      refute sees?(zone, stranger, unit)
    end

    # A stranger goes through one unharmed, and leaves it there.
    [first | _] = wasteoids(zone)
    full = health(zone, stranger)
    move(zone, stranger, first.entity.position)
    collect_packets_for(700)
    assert health(zone, stranger) == full
    assert alive?(zone, first)

    # (nor does the zone send them one, whatever their client last knew)
    entering = entering(zone, stranger, first)
    refute first.entity.guid in entering
    assert first.entity.guid in entering(zone, guid, first)

    # Without the suit it burns.
    full = health(zone, guid)
    move(zone, guid, first.entity.position)
    assert eventually(fn -> health(zone, guid) < full * 0.5 end, 3_000)
    assert eventually(fn -> not alive?(zone, first) end, 3_000)

    # The suit is put on, and that is the second step.
    put_on(zone, guid, suit)
    assert eventually(fn -> objectives(holder) == [1, 1, 0] end, 5_000)
    # (it stays there for whoever loses it)
    assert sees?(zone, guid, suit)

    # Five at the most; with five one leaves the rest.
    carry(zone, guid, 5)
    spare = hd(wasteoids(zone))
    move(zone, guid, spare.entity.position)
    collect_packets_for(700)
    assert stacks(zone, guid) == 5
    assert alive?(zone, spare)

    # What one player took is gone for the other too, and comes back.
    deliver(zone, guid)
    assert eventually(fn -> objectives(holder) == [1, 1, 5] end, 5_000)
    assert wears?(zone, guid, @suit)
    assert length(wasteoids(zone)) < 27

    assert eventually(
             fn -> length(wasteoids(zone)) == 27 end,
             AntiPrimalAntics.return_ms() + 5_000
           )

    for goal <- [10, 15, 20, 25] do
      carry(zone, guid, 5)
      deliver(zone, guid)
      assert eventually(fn -> List.last(objectives(holder)) == goal end, 5_000)
    end

    # Done: the suit comes off, the wasteoids go from view, and the way back to the giver is offered.
    assert state(holder) == 2
    await_cast_start(@courtesy)
    assert eventually(fn -> not wears?(zone, guid, @suit) end, 3_000)
    assert eventually(fn -> not Enum.any?(wasteoids(zone), &sees?(zone, guid, &1)) end, 3_000)
    assert Enum.all?(wasteoids(zone), &sees?(zone, other, &1))

    # With nobody at work there are none.
    {:ok, _} = Instance.leave(zone, other)
    assert eventually(fn -> wasteoids(zone) == [] end, 5_000)
    assert script_errors(zone) == []
  end

  test "after a ride the suit is as it was: its look, its bar, the waste and the wasteoids" do
    zone =
      zone([
        {:map, [1061], AntiPrimalAntics, nil},
        {:spell, [79_999], AntiPrimalAntics.JetBoost, nil}
      ])

    holder = holder([1, 1, 0])
    guid = come_in(zone, connection(), holder)
    [charger] = near(zone, @charger)
    put_on(zone, guid, charger)
    worn = look_sent(collect_packets_for(700))
    assert worn
    carry(zone, guid, 1)
    carried = stacks(zone, guid)
    collect_packets_for(1_600)

    Instance.cast_spell(zone, guid, %{spell4_id: @hoverboard, target_id: guid, client_cast_id: 2})
    assert eventually(fn -> mounted?(zone, guid) end, 5_000)
    refute look_sent(collect_packets_for(500)) == worn
    Instance.dismount(zone, guid)
    assert eventually(fn -> not mounted?(zone, guid) end, 3_000)
    assert look_sent(collect_packets_for(700)) == worn
    assert wears?(zone, guid, @suit)
    assert stacks(zone, guid) == carried

    assert out_of_range() in boost(zone, guid, {3868.2, -977.0, -5553.3})
    carry(zone, guid, 5)
    deliver(zone, guid)
    assert eventually(fn -> objectives(holder) == [1, 1, 5] end, 5_000)
    assert script_errors(zone) == []
  end

  test "a new day begins with the controls; the suit does not leave with its wearer, and the charger gives another" do
    zone =
      zone([
        {:map, [1061], AntiPrimalAntics, nil},
        {:spell, [79_999], AntiPrimalAntics.JetBoost, nil},
        {:map, :all, __MODULE__.Driver, nil}
      ])

    pid = pid(zone)
    holder = holder([0, 0, 0])
    guid = come_in(zone, connection(), holder)
    [suit] = units(zone, @suit_unit)
    [field] = units(zone, @field)
    [controls] = near(zone, @controls)
    [charger] = near(zone, @charger)
    collect_packets_for(1_500)
    refute sees?(zone, guid, suit) or sees?(zone, guid, field)

    # The charger puts the suit on too, before the controls already; the step is done once it is open.
    put_on(zone, guid, charger)
    collect_packets_for(700)
    assert objectives(holder) == [0, 0, 0]
    # (and the intake takes nothing yet)
    carry(zone, guid, 1)
    {intake, _reach} = AntiPrimalAntics.intake()
    move(zone, guid, intake)
    collect_packets_for(700)
    assert stacks(zone, guid) >= 1
    assert objectives(holder) == [0, 0, 0]
    use_unit(zone, guid, controls)
    answer(zone, guid, @controls_spell)
    assert eventually(fn -> objectives(holder) == [1, 1, 0] end, 5_000)
    assert eventually(fn -> sees?(zone, guid, suit) and sees?(zone, guid, field) end, 3_000)
    assert sees?(zone, guid, charger)
    carry(zone, guid, 5)
    deliver(zone, guid)
    assert eventually(fn -> objectives(holder) == [1, 1, 5] end, 5_000)

    # The Jet Boost, inside the field and outside it, where it says why it lifts nobody.
    refute out_of_range() in boost(zone, guid, @by_the_suit)
    assert out_of_range() in boost(zone, guid, {3868.2, -977.0, -5553.3})
    move(zone, guid, @by_the_suit)

    # The waste goes with the suit, and the suit with Blighthaven.
    carry(zone, guid, 1)
    Instance.zone_entered(zone, guid, 3033)
    collect_packets_for(700)
    assert wears?(zone, guid, @suit)
    Instance.zone_entered(zone, guid, 1)
    assert eventually(fn -> not wears?(zone, guid, @suit) end, 3_000)
    assert eventually(fn -> stacks(zone, guid) == 0 end, 3_000)

    # It is put on again. A logout takes it.
    Instance.zone_entered(zone, guid, 3033)
    move(zone, guid, @by_the_suit)
    put_on(zone, guid, suit)
    carry(zone, guid, 1)
    {:ok, _} = Instance.leave(zone, guid)
    guid = come_in(zone, connection(), holder)
    collect_packets_for(1_000)
    refute wears?(zone, guid, @suit)
    assert stacks(zone, guid) == 0
    assert sees?(zone, guid, suit)
    assert objectives(holder) == [1, 1, 5]

    # Dropped beside the units while somebody else is at work: the suit, the waste and the units go, and accepted again the
    # wasteoids are back in view, the suit and the field not before the controls.
    other_holder = holder([1, 0, 0])
    other = come_in(zone, connection(spawn_link(&swallow/0)), other_holder)
    put_on(zone, guid, suit)
    carry(zone, guid, 1)
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> not wears?(zone, guid, @suit) and stacks(zone, guid) == 0 end, 5_000)
    assert [_ | _] = wasteoids(zone)

    for unit <- [suit, field | wasteoids(zone)],
        do: refute(sees?(zone, guid, unit), "sees #{unit.entity.creature_id}")

    {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    assert eventually(fn -> Enum.all?(wasteoids(zone), &sees?(zone, guid, &1)) end, 3_000)
    refute sees?(zone, guid, suit) or sees?(zone, guid, field)
    {:ok, _} = Instance.quest_command(zone, guid, {:step, @quest, 2})
    assert eventually(fn -> sees?(zone, guid, suit) end, 3_000)

    # (the step wants the suit)
    assert objectives(other_holder) == [1, 0, 0]

    # And so does a death.
    put_on(zone, guid, suit)
    carry(zone, guid, 1)
    signal(zone, :kill, guid)
    assert eventually(fn -> not wears?(zone, guid, @suit) and stacks(zone, guid) == 0 end, 5_000)

    # Also far from the wood.
    put_on(zone, other, charger)
    move(zone, other, {3980.0, -900.0, -5100.0})
    collect_packets_for(500)
    assert wears?(zone, other, @suit)
    signal(zone, :kill, other)
    assert eventually(fn -> not wears?(zone, other, @suit) end, 5_000)

    # Handed in with the suit on.
    done = holder([1, 1, 0])
    guid = come_in(zone, connection(), done)
    put_on(zone, guid, charger)
    {:ok, _} = Instance.quest_command(zone, guid, {:finish, @quest})
    assert eventually(fn -> state(done) == 3 end, 3_000)
    assert eventually(fn -> not wears?(zone, guid, @suit) end, 3_000)

    assert pid(zone) == pid
    assert script_errors(zone) == []
  end

  test "the charger gives a suit only to who has the quest accepted" do
    zone = zone()
    stranger = come_in(zone, connection(), holder(nil))
    done = come_in(zone, connection(spawn_link(&swallow/0)), holder([1, 1, 25], 2))
    [charger] = near(zone, @charger)

    for player <- [stranger, done] do
      use_unit(zone, player, charger)
      # (the cast takes a second)
      collect_packets_for(3_000)
      refute wears?(zone, player, @suit)
    end

    # The same player at the same place, with the quest.
    {:ok, _} = Instance.quest_command(zone, stranger, {:add, @quest})
    put_on(zone, stranger, charger)
    assert script_errors(zone) == []
  end

  # -- helpers --------------------------------------------------------------------------

  defp zone(scripts \\ nil) do
    stop_zone(1061)
    start_zone(world_id: 1061, instance_id: 1, load_timeout: @load_timeout, scripts: scripts)
  end

  defp signal(zone, name, data), do: Instance.scripts(zone, {:signal_maps, name, data})

  defp swallow do
    receive do
      _ -> swallow()
    end
  end

  # A character with the quest at these steps (nil: without it).
  defp holder(objectives, state \\ 1) do
    id = 69_500_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if objectives,
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: state,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    id
  end

  # In at the Controls; the client says that it is in the Seraphic Wood (WorldZone 3033, of Blighthaven).
  defp come_in(zone, connection, id) do
    guid =
      enter(zone, connection,
        id: id,
        position: @by_the_suit,
        health: 1_000_000,
        character: [level: 50]
      )

    Instance.zone_entered(zone, guid, 3033)
    guid
  end

  defp pid(zone), do: BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone)

  # What `fun` reads of the zone's state, in the zone's own process: a copy of this world takes seconds.
  defp look(zone, fun) do
    test = self()
    ref = make_ref()

    :sys.replace_state(
      pid(zone),
      fn state ->
        send(test, {ref, fun.(state)})
        state
      end,
      60_000
    )

    receive do
      {^ref, seen} -> seen
    end
  end

  defp units(zone, id), do: zone |> creatures(id, @middle, 300.0) |> Enum.filter(&living?/1)
  defp near(zone, id), do: creatures(zone, id, @by_the_suit, 20.0)
  defp wasteoids(zone), do: units(zone, @creepoid) ++ units(zone, @sleazoid)

  defp creatures(zone, id, at, range) do
    look(zone, fn state ->
      for {_guid, %{entity: %{creature_id: ^id} = entity}} <- state.zone_creatures.creatures,
          Context.distance(entity.position, at) <= range,
          do: %{entity: entity}
    end)
  end

  defp living?(c), do: c.entity.health > 0

  defp alive?(zone, unit),
    do: Enum.any?(wasteoids(zone), &(&1.entity.guid == unit.entity.guid))

  defp sees?(zone, guid, unit),
    do: not look(zone, &Instance.unseen?(&1.player_info[guid], unit.entity.guid))

  defp wears?(zone, guid, spell),
    do: look(zone, &Context.has_aura?(context(&1), guid, spell))

  defp stacks(zone, guid), do: look(zone, &Context.stacks(context(&1), guid, @waste))

  defp context(state), do: %Context{z: state, now: System.monotonic_time(:millisecond)}

  # The units the zone sends the player at the place of `unit` whose client says it knows and hides none.
  defp entering(zone, guid, unit) do
    none = MapSet.new()
    {entering, _} = Instance.view_diff(zone, unit.entity.position, 200.0, 220.0, none, none, guid)
    for {id, _} <- entering, do: id
  end

  defp health(zone, guid), do: look(zone, & &1.entities[guid].health)

  defp move(zone, guid, at), do: Instance.player_moved(zone, guid, at, nil)

  defp use_unit(zone, guid, unit) do
    {x, y, z} = unit.entity.position
    move(zone, guid, {x + 1.0, y, z})
    # (the global cooldown of the last use)
    collect_packets_for(1_600)

    Instance.activate_unit(
      zone,
      guid,
      unit.entity.guid,
      :cast,
      System.unique_integer([:positive])
    )
  end

  defp put_on(zone, guid, unit) do
    use_unit(zone, guid, unit)
    assert eventually(fn -> wears?(zone, guid, @suit) end, 8_000), "the suit is not on"
  end

  # The last look of a unit among the packets a player's client was sent, or nil.
  defp look_sent(packets) do
    opcode = ServerEntityVisualUpdate.opcode()
    for({^opcode, data} <- packets, do: data) |> List.last()
  end

  defp mounted?(zone, guid), do: look(zone, &(&1.player_info[guid][:mount] != nil))

  # What the player's client is sent as they cast the Jet Boost at `at`.
  defp boost(zone, guid, at) do
    move(zone, guid, at)
    collect_packets_for(2_000)
    Instance.cast_spell(zone, guid, %{spell4_id: 79_999, target_id: guid, client_cast_id: 1})
    collect_packets_for(1_500)
  end

  defp out_of_range do
    {:ok, writer} =
      ServerStoryPanelCustomShow.write(
        ServerStoryPanelCustomShow.new(:urgent, 682_195),
        PacketWriter.new()
      )

    {ServerStoryPanelCustomShow.opcode(), PacketWriter.to_binary(writer)}
  end

  # Flies from one wasteoid to the next until `n` stacks are carried.
  defp carry(zone, guid, n, tries \\ 20) do
    unless stacks(zone, guid) >= n do
      assert tries > 0, "carries #{stacks(zone, guid)} of #{n}; suit #{wears?(zone, guid, @suit)}"

      case wasteoids(zone) do
        [] -> Process.sleep(2_000)
        list -> move(zone, guid, Enum.random(list).entity.position)
      end

      collect_packets_for(600)
      carry(zone, guid, n, tries - 1)
    end
  end

  defp deliver(zone, guid) do
    {at, _reach} = AntiPrimalAntics.intake()
    move(zone, guid, at)
    assert eventually(fn -> stacks(zone, guid) == 0 end, 3_000)
  end

  defp answer(zone, guid, spell) do
    cast_id = await_cast_start(spell)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  defp await_cast_start(spell) do
    receive do
      {:sent, :server_spell_start, data, :ok} ->
        {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
        if spell4_id == spell, do: cast_id, else: await_cast_start(spell)

      {:sent, _op, _data, :ok} ->
        await_cast_start(spell)
    after
      8_000 -> flunk("no ServerSpellStart of Spell4 #{spell}")
    end
  end

  defp quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest]) || %{}
  defp objectives(id), do: quest(id)[:objectives]
  defp state(id), do: quest(id)[:state]
end
