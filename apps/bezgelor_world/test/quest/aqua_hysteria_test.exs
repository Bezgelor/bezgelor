defmodule BezgelorWorld.Quest.AquaHysteriaTest do
  @moduledoc """
  "Aqua Hysteria" (9374, Star-Comm Basin): an Ikthian Vent throws its opener up, past an Aquaplasm Sample that hangs in
  the air over it and is taken in the flight. What was in the vent comes out with them. A recording of the live game
  shows ten openings (https://www.youtube.com/watch?v=27IZASXYfq4&t=5080): four brought three Enraged Purewater
  Monstrosities, two an Enraged Water Elemental, three a Lopp Treasure Hunter, and one nothing. Before, 29 elementals
  stood in the basin for good, the opening itself counted, and nothing came out.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorProtocol.{PacketReader, ServerMessages}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules, Relations}
  alias BezgelorWorld.Scripts.AquaHysteria
  alias BezgelorWorld.Zone.Instance

  @quest 9374
  @world 2979
  @vent 59_001
  @sample 59_003
  @geyser 59_007
  @elemental 59_013
  @monstrosity 59_016
  @lopps [59_531, 59_532]
  @middle {-110.0, -1086.0, 150.0}
  # A vent with nobody within 18 m of it.
  @quiet {-40.0, -1079.4, 259.0}

  @cushion 69_512
  @knockup 69_801
  @burst 34_393
  @call 6_898
  @awakened 560_874
  @angered 560_875
  @no_shinies 567_800
  @cold_pasta 81_916

  setup_all do
    BezgelorWorld.Quest.Info.warm()
    Relations.warm()
    :ok
  end

  describe "the step" do
    test "counts the sample and not the vent" do
      {:ok, %{objectives: [step]}} = BezgelorWorld.Quest.Info.get(@quest)
      counts? = &ObjectiveRules.matches?(step, {:activate, &1}, Relations.target_groups(&1))
      assert counts?.(@sample)
      refute counts?.(@vent), "opening a vent counts the step"
    end

    test "brings a Lopp, nothing, an elemental and Monstrosities as 3 : 1 : 2 : 4" do
      assert for(n <- 1..10, do: AquaHysteria.outcome(fn 10 -> n end)) ==
               [:lopp, :lopp, :lopp, :nothing, :elemental, :elemental] ++
                 List.duplicate(:monstrosities, 4)
    end
  end

  describe "in Star-Comm Basin" do
    setup do
      id = 79_300 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: @world,
          instance_id: 890_000 + System.unique_integer([:positive]),
          scripts: nil,
          load_timeout: 60_000
        )

      %{id: id, zone: zone}
    end

    test "the vents stand there, and nothing that comes out of them", %{zone: zone} do
      assert length(creatures_of(zone, @vent, @middle, 900.0)) == 47

      for unit <- [@elemental, @monstrosity, @sample, @geyser | @lopps],
          do: assert({unit, length(creatures_of(zone, unit, @middle, 900.0))} == {unit, 0})
    end

    test "the sample hangs 23 m over the vent, and who flies through it takes it", ctx do
      accept(ctx.id, 3)
      vent = vent!(ctx.zone)
      {x, y, z} = vent.entity.position
      guid = opener(ctx, vent)
      open(ctx.zone, guid, vent)

      assert eventually(fn -> match?([_], near(ctx.zone, @sample)) end, 4_000), "no sample"
      [sample] = near(ctx.zone, @sample)
      assert sample.entity.position == {x, y + 23.0, z}
      assert [_] = near(ctx.zone, @geyser)
      assert objectives(ctx.id) == [3], "the opening counted"

      # Up beside it, as the client flies its player: nothing below it, taken at its height.
      move(ctx.zone, guid, {x + 2.0, y + 10.0, z})
      move(ctx.zone, guid, {x + 2.0, y + 19.0, z})
      _ = Instance.info(ctx.zone)
      assert objectives(ctx.id) == [3], "the sample was taken from below"
      move(ctx.zone, guid, {x + 2.0, y + 24.0, z})
      assert eventually(fn -> objectives(ctx.id) == [4] end, 2_000), "the sample counted nothing"

      # Down through its place again: once is all it gives.
      move(ctx.zone, guid, {x + 2.0, y + 15.0, z})
      _ = Instance.info(ctx.zone)
      assert objectives(ctx.id) == [4]

      sent = collect_packets_for(500)

      assert Enum.any?(sent, &(visual(&1) == {sample.entity.guid, @burst})),
             "no burst of the sample"

      assert Enum.any?(sent, &(spell(&1) == @cushion)), "no Aquaplasm Cushion"
      assert eventually(fn -> near(ctx.zone, @sample) == [] end, 3_000), "the sample stays"
      assert script_errors(ctx.zone) == []
    end

    test "a sample nobody on the quest touches stays for its six seconds", ctx do
      vent = vent!(ctx.zone)
      {x, y, z} = vent.entity.position
      guid = opener(ctx, vent)
      open(ctx.zone, guid, vent)
      assert eventually(fn -> match?([_], near(ctx.zone, @sample)) end, 4_000)
      move(ctx.zone, guid, {x, y + 23.0, z})
      _ = Instance.info(ctx.zone)
      assert [_] = near(ctx.zone, @sample)

      # And nothing is in the vent for who is not on the quest.
      sent = collect_packets_for(1_500)
      refute Enum.any?(sent, &match?({:server_communicator_message, _}, &1))
      assert foes(ctx.zone) == [] and lopps(ctx.zone) == []
      assert eventually(fn -> near(ctx.zone, @sample) == [] end, 8_000), "the sample stays"
    end

    test "an opened vent stays, in use for the thirty seconds of its geyser", ctx do
      accept(ctx.id, 0)
      vent = vent!(ctx.zone)
      unit = vent.entity.guid
      guid = opener(ctx, vent)
      open(ctx.zone, guid, vent)

      assert_receive {:sent, :server_unit_in_use, <<^unit::little-32, 1>>, _}, 4_000
      assert_receive {:sent, :server_communicator_message, call, _}, 1_000
      assert {:ok, @call, _} = PacketReader.read_bits(PacketReader.new(call), 15)

      # (Whatever came out must not kill the opener meanwhile.)
      Process.sleep(1_500)
      assert eventually(fn -> left_alone(ctx.zone, vent) end, 1_000)

      # Pressed again it throws nobody and brings no second sample.
      assert eventually(fn -> near(ctx.zone, @sample) == [] end, 8_000)
      open(ctx.zone, guid, vent)
      Process.sleep(2_500)
      assert near(ctx.zone, @sample) == []

      refute_received {:connection_message, {:hide_creature, ^unit}}
      assert vent!(ctx.zone).entity.guid == unit

      :ok = trigger(ctx.zone, "AquaHysteria", :on_timer, [{:closes, unit}, nil])
      assert_receive {:sent, :server_unit_in_use, <<^unit::little-32, 0>>, _}, 1_000
      open(ctx.zone, guid, vent)

      assert eventually(fn -> match?([_], near(ctx.zone, @sample)) end, 4_000),
             "it does not open again"

      assert script_errors(ctx.zone) == []
    end

    test "one elemental or three Monstrosities come out, say so and attack their opener", ctx do
      accept(ctx.id, 0)
      vent = vent!(ctx.zone)
      guid = opener(ctx, vent)

      for {outcome, creature, count, text} <- [
            {:elemental, @elemental, 1, @awakened},
            {:monstrosities, @monstrosity, 3, @angered}
          ] do
        bring(ctx.zone, outcome, guid, vent)

        assert_receive {:sent, :server_story_panel_custom_show, <<shown::little-32, _::bits>>, _},
                       1_000

        assert shown == text

        out = foes(ctx.zone)
        assert Enum.map(out, & &1.entity.creature_id) == List.duplicate(creature, count)
        assert Enum.all?(out, &(&1.entity.level == 50))

        # Their opener is in the air for three seconds: who follows them there climbs after them.
        Process.sleep(2_700)

        refute Enum.any?(foes(ctx.zone), &(&1.ai.state == :combat)),
               "#{outcome}: a fight in the air"

        assert eventually(fn -> Enum.all?(foes(ctx.zone), &(&1.ai.state == :combat)) end, 2_000),
               "#{outcome}: no fight"

        # They stay as long as somebody fights them, and go after it.
        timer = [{:foes, vent.entity.guid}, nil]
        :ok = trigger(ctx.zone, "AquaHysteria", :on_timer, timer)
        assert length(foes(ctx.zone)) == count

        assert eventually(fn -> left_alone(ctx.zone, vent) end, 1_000),
               "#{outcome}: nobody fights them, and they stay"
      end

      assert script_errors(ctx.zone) == []
    end

    test "a Lopp is thrown out, finds no shinies, leaves its loot and runs off", ctx do
      accept(ctx.id, 0)
      vent = vent!(ctx.zone)
      guid = opener(ctx, vent)
      began = now()
      bring(ctx.zone, :lopp, guid, vent)

      assert eventually(fn -> match?([_], lopps(ctx.zone)) end, 2_000), "no Lopp"
      [%{entity: %{guid: lopp}}] = lopps(ctx.zone)
      CreatureViewers.add(lopp, Process.get(:client))
      assert_action(ctx.zone, {:cast, _, @knockup, _})

      # Up through the geyser and down beside the vent, by the spell's own row: 2 to 5 m, 25 m high, 5 s.
      flown = flight(lopp)
      {x, y, z} = vent.entity.position
      {lx, ly, lz} = List.last(flown)
      assert length(flown) == 51, "a place every 100 ms for 5 s"
      assert_in_delta flown |> Enum.map(&elem(&1, 1)) |> Enum.max(), y + 25.0, 3.0
      assert :math.sqrt((lx - x) ** 2 + (lz - z) ** 2) >= 1.9
      assert :math.sqrt((lx - x) ** 2 + (lz - z) ** 2) <= 5.1
      assert abs(ly - y) < 3.0, "it lands at #{ly}, the vent is at #{y}"

      assert_receive {:sent, :server_story_text_unit,
                      <<line::little-32, _::32, 0, ^lopp::little-32, _::bits>>, _},
                     9_000

      assert line == @no_shinies
      assert (now() - began) in 6_900..7_900

      # Its loot is the opener's: a Cold Pasta and 80 to 100 copper.
      loot = drops(ctx.zone)

      assert [%{kind: :cash, count: copper}, %{kind: :item, item_id: @cold_pasta, count: 1}] =
               loot |> Enum.map(& &1.drop) |> Enum.sort_by(& &1.kind)

      assert copper in 80..100
      assert Enum.all?(loot, &(&1.members == [guid]))

      [%{entity: %{position: stood}}] = lopps(ctx.zone)

      assert eventually(
               fn -> match?([%{entity: %{position: at}}] when at != stood, lopps(ctx.zone)) end,
               4_000
             ),
             "it does not run"

      assert (now() - began) in 9_000..10_500
      assert eventually(fn -> lopps(ctx.zone) == [] end, 6_000), "it does not leave"
      assert script_errors(ctx.zone) == []
    end
  end

  defp accept(id, done),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 0,
        objectives: [done],
        reset: nil
      })

  # A player beside `vent`, whose client has it.
  defp opener(ctx, vent) do
    CreatureViewers.add(vent.entity.guid, client = connection())
    on_exit(fn -> CreatureViewers.remove(vent.entity.guid, client) end)
    Process.put(:client, client)

    enter(ctx.zone, client,
      id: ctx.id,
      position: vent.entity.position,
      health: 1_000_000,
      character: [level: 50, faction_id: 167]
    )
  end

  defp open(zone, guid, vent),
    do:
      Instance.activate_unit(
        zone,
        guid,
        vent.entity.guid,
        :cast,
        System.unique_integer([:positive])
      )

  # What comes out given, in place of the draw.
  defp bring(zone, outcome, player, %{entity: e}) do
    unit = Map.take(e, [:guid, :creature_id, :position, :rotation])
    :ok = trigger(zone, "AquaHysteria", :bring, [outcome, player, unit])
  end

  defp vent!(zone),
    do:
      zone |> creatures_of(@vent, @quiet, 2.0) |> List.first() ||
        flunk("no vent at #{inspect(@quiet)}")

  defp drops({world, instance}),
    do: Instance.loot_list(GenServer.whereis(Instance.via_tuple(world, instance))).drops

  defp near(zone, creature) do
    {x, y, z} = @quiet
    for c <- creatures_of(zone, creature, {x, y + 10.0, z}, 45.0), c.ai.state != :dead, do: c
  end

  defp foes(zone), do: near(zone, @elemental) ++ near(zone, @monstrosity)
  defp lopps(zone), do: Enum.flat_map(@lopps, &near(zone, &1))

  # The time of who came out of `vent` is up with nobody fighting them: are they gone?
  defp left_alone(zone, vent) do
    idle = &%{&1 | ai: BezgelorCore.AI.new(&1.entity.position, wander_enabled: false)}
    for foe <- foes(zone), do: Instance.update_creature(zone, foe.entity.guid, idle)
    :ok = trigger(zone, "AquaHysteria", :on_timer, [{:foes, vent.entity.guid}, nil])
    foes(zone) == []
  end

  # The places a unit's client is given for its next flight.
  defp flight(unit) do
    assert_receive {:sent, :server_entity_command, <<^unit::little-32, _::bits>> = data, _}, 3_000

    case ServerMessages.decode(:server_entity_command, data) do
      %{commands: [{:position_keys, places} | _]} -> places
      _ -> flight(unit)
    end
  end

  # The first `{unit, VisualEffect}` of a ServerSpellVisualListAdd.
  defp visual({:server_spell_visual_list_add, data}) do
    {:ok, _count, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _handle, r} = PacketReader.read_bits(r, 32)
    {:ok, unit, r} = PacketReader.read_bits(r, 32)
    {:ok, effect, _} = PacketReader.read_bits(r, 17)
    {unit, effect}
  end

  defp visual(_packet), do: nil

  # The Spell4 id of a ServerSpellStart.
  defp spell({:server_spell_start, data}) do
    {:ok, _cast, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
    spell4_id
  end

  defp spell(_packet), do: nil

  defp objectives(id), do: MemoryStore.dump(id).quests[@quest].objectives
  defp now, do: System.monotonic_time(:millisecond)
end
