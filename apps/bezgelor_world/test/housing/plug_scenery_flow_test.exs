defmodule BezgelorWorld.Housing.PlugSceneryFlowTest do
  @moduledoc """
  The plugs of `PlugSceneryTest` through the real residence zone instance (#1020): what their units do for the player who
  uses them, or stands on them, and that it goes with the plug.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Housing.{Commands, Plugs}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Manager

  alias BezgelorWorld.Scripts.Housing.{
    Blessings,
    BotWorkshop,
    FloorPiano,
    GranokTrailer,
    LowGravPad,
    Outhouse,
    PumeraDen,
    ScienceLab
  }

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @plot 2
  @large_plot 1

  # StandState State0 and State1.
  @still 3
  @working 4

  setup do
    {account, owner} = account_with_character(%{level: 14, world_id: @open})
    old = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    on_exit(fn ->
      if old,
        do: Application.put_env(:bezgelor_world, :housing_build_ms, old),
        else: Application.delete_env(:bezgelor_world, :housing_build_ms)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, owner: owner, state: state}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  # The owner at home with a finished plug on its plot, at its unit of Creature2 `creature_id`.
  defp home_with(state, owner, plug, count, plot \\ @plot) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

    {_packets, state} = state |> enter_world() |> then(&Commands.run(["home"], &1))
    state = enter_world(state)
    key = state.session_data.zone_key
    {_, state} = Commands.run(["plug", "#{plot}", "#{plug}", "2"], state)
    wait_until(fn -> length(nodes(key, plot)) == count end, 5_000)
    {world, id} = key

    %{
      state: state,
      key: key,
      plot: plot,
      pid: GenServer.whereis(Instance.via_tuple(world, id)),
      player: state.session_data.entity_guid,
      nodes: nodes(key, plot)
    }
  end

  defp nodes({world, id}, plot),
    do:
      Instance.via_tuple(world, id) |> GenServer.call({:housing, {:plug_nodes, plot}}) |> elem(1)

  defp node(home, creature_id), do: Enum.find(home.nodes, &(&1.creature_id == creature_id))

  defp units(home, creature_id) do
    [%{position: at} | _] = home.nodes

    home.key
    |> Instance.creatures_in_range(at, 60.0)
    |> Enum.filter(&(&1.entity.creature_id == creature_id and &1.ai.state != :dead))
  end

  # The spells that are on the player, each once (an aura is one of its effects).
  defp auras(home),
    do:
      for(
        {_, aura} <- :sys.get_state(home.pid).player_info[home.player][:auras] || %{},
        uniq: true,
        do: aura.spell4_id
      )

  defp has?(home, spell), do: spell in auras(home)
  defp go(home, position), do: Instance.player_moved(home.key, home.player, position, nil)

  defp use_unit(home, %{guid: guid, position: at}) do
    go(home, at)
    Instance.activate_unit(home.key, home.player, guid)
  end

  defp use_unit(home, %{entity: entity}), do: use_unit(home, entity)

  # Use a unit until `done?` is so: a press during the last one's global cooldown does nothing, and is made again.
  defp use_until(home, unit, done?, tries \\ 4) do
    use_unit(home, unit)
    wait_until(done?, 1_500)
  rescue
    e in ExUnit.AssertionError ->
      if tries > 1, do: use_until(home, unit, done?, tries - 1), else: reraise(e, __STACKTRACE__)
  end

  defp unplug(home), do: Commands.run(["unplug", "#{home.plot}"], home.state)
  defp log(home), do: Enum.map(Instance.scripts(home.key, :log), & &1.action)

  defp trigger(home, name, hook, args) do
    %{id: id} = Enum.find(Instance.scripts(home.key, :list), &(&1.name == name))
    Instance.scripts(home.key, {:trigger, id, hook, args})
  end

  # The socket of the plot, by which the client knows whose residence a unit is in, in the message a unit comes with.
  defp of_the_plot?(home, owner, guid) do
    socket = Plugs.plot_socket_id(Db.get_by_owner(owner.id).property_info_id, home.plot)

    socket > 0 and
      ServerEntityCreate.from_creature(Instance.get_creature(home.key, guid)).socket_id == socket
  end

  defp stand_state(home, guid) do
    overrides = Instance.get_creature(home.key, guid).spawn_def[:stat_overrides] || []
    Enum.find_value(overrides, @still, &(&1.stat_id == 12 && &1.value))
  end

  # Open a unit's window and answer it (1 a success, 0 a failure).
  defp answer(home, unit, response) do
    guid = Map.get(unit, :guid) || unit.entity.guid
    cast_id = open(home, unit, guid, 4)
    Instance.client_side_interaction(home.key, home.player, cast_id, 3)
    Instance.client_side_interaction(home.key, home.player, cast_id, response)
  end

  # (a press during the global cooldown of the last one starts nothing: it is pressed again)
  defp open(_home, _unit, guid, 0), do: flunk("no ServerSpellStart at #{guid}")

  defp open(home, unit, guid, tries) do
    flush_spell_starts()
    use_unit(home, unit)

    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        %{server_unique_id: id, primary_target_id: ^guid} = SpellPacketDecode.start(bin)
        id
    after
      1_000 -> open(home, unit, guid, tries - 1)
    end
  end

  defp flush_spell_starts do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, _}} -> flush_spell_starts()
    after
      0 -> :ok
    end
  end

  test "the Eldan Statue gives one blessing at a time, and another once it is cancelled", %{
    owner: owner,
    state: state
  } do
    home = home_with(state, owner, 90, 4)
    statue = node(home, 25_233)
    ours = fn -> Enum.filter(auras(home), &(&1 in Blessings.group())) end

    use_unit(home, statue)
    wait_until(fn -> match?([_], ours.()) end, 5_000)
    [first] = ours.()
    assert first in Blessings.blessings()[25_233]

    # The client offers the statue to the residence's owner and neighbours, and knows the residence by the plot's socket.
    packet = ServerEntityCreate.from_creature(Instance.get_creature(home.key, statue.guid))
    assert of_the_plot?(home, owner, statue.guid) and packet.active_prop_id == 0

    use_unit(home, statue)
    Process.sleep(1_500)
    assert ours.() == [first]
  end

  test "the Warhorn gives a blessing of its own", %{owner: owner, state: state} do
    home = home_with(state, owner, 210, 3)
    use_unit(home, node(home, 56_144))
    wait_until(fn -> Enum.any?(auras(home), &(&1 in Blessings.blessings()[56_144])) end, 5_000)
  end

  test "the Science Lab's liquid brings one accident", %{owner: owner, state: state} do
    home = home_with(state, owner, 192, 2)
    ours = fn -> Enum.filter(auras(home), &(&1 in ScienceLab.accidents())) end
    use_unit(home, node(home, ScienceLab.liquid()))
    wait_until(fn -> match?([_], ours.()) end, 6_000)
  end

  test "a knock at the Granok Trailer is answered, never twice with the same words", %{
    owner: owner,
    state: state
  } do
    home = home_with(state, owner, 164, 1)
    %{guid: knocker} = unit = node(home, GranokTrailer.knocker())
    said = fn -> for {:say, ^knocker, {:text_id, text}} <- log(home), do: text end

    use_unit(home, unit)
    wait_until(fn -> match?([_], said.()) end, 6_000)

    for _ <- 1..6, do: trigger(home, "GranokTrailer", :on_timer, [{:answer, knocker}, nil])
    lines = said.()
    assert length(lines) == 7
    assert Enum.all?(lines, &(&1 in GranokTrailer.lines()))
    assert Enum.chunk_every(lines, 2, 1, :discard) |> Enum.all?(fn [a, b] -> a != b end)
  end

  describe "the Outhouse" do
    setup %{owner: owner, state: state} do
      home = home_with(state, owner, 184, 2)
      {outhouse, handle, seat} = Outhouse.units()
      door = node(home, outhouse)

      {:ok,
       home: home,
       door: door,
       handle: node(home, handle),
       state_of: fn -> stand_state(home, door.guid) end,
       seat: fn -> units(home, seat) end}
    end

    test "its door opens and shuts, the seat is there while it is open, and the bar goes when its player walks away",
         %{owner: owner, home: home, handle: handle, state_of: state_of, seat: seat} do
      assert seat.() == []

      use_unit(home, handle)
      wait_until(fn -> state_of.() == @working and has?(home, Outhouse.bar()) end, 4_000)
      assert [%{entity: %{guid: guid}}] = seat.()
      assert Instance.get_creature(home.key, guid).spawn_def.active_prop_id > 0
      assert of_the_plot?(home, owner, guid)

      use_until(home, handle, fn -> state_of.() == @still end)
      assert seat.() == []
      assert has?(home, Outhouse.bar())

      {x, y, z} = handle.position
      go(home, {x - 14.0, y, z})
      wait_until(fn -> not has?(home, Outhouse.bar()) end, 4_000)
    end

    test "its door does not shut on a player inside", %{
      home: home,
      door: door,
      handle: handle,
      state_of: state_of,
      seat: seat
    } do
      use_unit(home, handle)
      wait_until(fn -> state_of.() == @working end, 4_000)

      # Neither by itself, nor by a use of it.
      go(home, door.position)
      trigger(home, "Outhouse", :on_timer, [{:shut, door.guid}, nil])
      assert state_of.() == @working
      view = %{creature_id: handle.creature_id, plot: home.plot, position: handle.position}
      trigger(home, "Outhouse", :on_activate, [%{guid: home.player}, view, :activate])
      assert state_of.() == @working
      assert [_] = seat.()

      go(home, handle.position)
      trigger(home, "Outhouse", :on_timer, [{:shut, door.guid}, nil])
      assert state_of.() == @still and seat.() == []
    end

    test "its seat goes with the plug", %{home: home, handle: handle, seat: seat} do
      use_unit(home, handle)
      wait_until(fn -> match?([_], seat.()) end, 4_000)
      unplug(home)
      wait_until(fn -> units(home, handle.creature_id) == [] and seat.() == [] end, 6_000)
    end
  end

  test "the Low-Grav Pad: light from a pad on, over the plot and in the air beside it, until down again",
       %{owner: owner, state: state} do
    home = home_with(state, owner, 102, 4)
    %{position: {x, y, z}, guid: pad} = node(home, 41_178)
    light = LowGravPad.low_grav()

    go(home, {x, y + 0.3, z})
    wait_until(fn -> has?(home, light) and stand_state(home, pad) == @working end, 4_000)

    # Up in the air over the plot, then beside it: still light, and the pad rests.
    go(home, {x, y + 40.0, z})
    wait_until(fn -> stand_state(home, pad) == @still end, 4_000)
    assert has?(home, light)
    go(home, {x + 40.0, y + 20.0, z})
    trigger(home, "LowGravPad", :on_timer, [:low_grav, nil])
    assert has?(home, light)

    go(home, {x + 40.0, y, z})
    wait_until(fn -> not has?(home, light) end, 4_000)

    # Light again, and the plug goes.
    go(home, {x, y + 0.3, z})
    wait_until(fn -> has?(home, light) end, 4_000)
    unplug(home)
    wait_until(fn -> not has?(home, light) end, 5_000)
  end

  describe "the Floor Piano" do
    setup %{owner: owner, state: state} do
      home = home_with(state, owner, 352, 29)
      # (the first look at a piano sets it up)
      trigger(home, "FloorPiano", :on_timer, [:look, nil])
      # A key's middle, from the cell's centre: the speaker's place says where that is.
      {sx, sy, sz} = node(home, FloorPiano.units().speaker).position
      %{offset: {ox, oy, oz}} = Enum.find(Plugs.prop_units(352, 2), &(&1.kind == :piano_speaker))

      at = fn semitone ->
        {_, _, white?, {x, z}} = Enum.at(Plugs.piano_keys(), semitone)
        {sx - ox + if(white?, do: 2.0, else: x), sy - oy + 1.6, sz - oz + z}
      end

      {:ok, home: home, at: at, off: {sx, sy + 20.0, sz}}
    end

    # The notes this test's player was sent since the last look, oldest first.
    defp heard(acc \\ []) do
      receive do
        {:"$gen_cast", {:send_packet, :server_spell_visual_list_add, bin}} ->
          heard([note_of(bin) | acc])
      after
        0 -> Enum.reverse(acc)
      end
    end

    # ServerSpellVisualListAdd: a count, then each effect's id, unit and VisualEffect. The notes are looked for as they
    # are written, 32 bits at any bit.
    defp note_of(bin) do
      Enum.find(20_411..20_447, fn note ->
        packet =
          for shift <- 0..7, bits = bit_size(bin) - shift - 32, bits >= 0, reduce: false do
            found -> found or has_note?(bin, shift, note)
          end

        packet
      end)
    end

    defp has_note?(bin, shift, note) do
      <<_::size(^shift), rest::bitstring>> = bin
      size = div(bit_size(rest), 8) * 8
      <<bytes::bitstring-size(^size), _::bitstring>> = rest
      :binary.match(bytes, <<note::little-32>>) != :nomatch
    end

    defp steps(home, at, semitones) do
      for semitone <- semitones do
        go(home, at.(semitone))
        trigger(home, "FloorPiano", :on_timer, [:look, nil])
      end
    end

    test "a step on a key plays its note once, in the octave of the lever last used", %{
      home: home,
      at: at,
      off: off
    } do
      steps(home, at, [0, 0, 4, 7])
      assert heard() == for(semitone <- [0, 4, 7], do: FloorPiano.note(1, semitone))

      # The key stood on is down, the ones left are up.
      key = fn semitone ->
        prop = Plugs.piano_keys() |> Enum.at(semitone) |> elem(1)

        %{guid: guid} =
          Enum.find(
            home.nodes,
            &(Instance.get_creature(home.key, &1.guid).spawn_def[:active_prop_id] == prop)
          )

        guid
      end

      assert stand_state(home, key.(7)) == @working
      assert stand_state(home, key.(4)) == @still
      go(home, off)
      trigger(home, "FloorPiano", :on_timer, [:look, nil])
      assert stand_state(home, key.(7)) == @still

      # The lever by the low C is the lowest octave; its light goes on.
      %{lever: lever, light: light} = FloorPiano.units()

      by_low_c = fn id ->
        home.nodes |> Enum.filter(&(&1.creature_id == id)) |> Enum.max_by(&elem(&1.position, 2))
      end

      assert stand_state(home, by_low_c.(light).guid) == @still

      use_until(home, by_low_c.(lever), fn ->
        stand_state(home, by_low_c.(light).guid) == @working
      end)

      _ = heard()
      steps(home, at, [0])
      assert heard() == [FloorPiano.note(0, 0)]
    end

    test "Record keeps what is played until it is used again, Play plays it back, Clear forgets it",
         %{home: home, at: at, off: off} do
      %{record: record, play: play, clear: clear} = FloorPiano.units()
      panel = fn id -> node(home, id) end
      shown = fn id -> stand_state(home, panel.(id).guid) end
      rest = fn -> go(home, off) && trigger(home, "FloorPiano", :on_timer, [:look, nil]) end

      # Nothing recorded yet: Play stays as it is.
      use_unit(home, panel.(play))
      Process.sleep(700)
      assert shown.(play) == @still

      use_until(home, panel.(record), fn -> shown.(record) == @working end)
      steps(home, at, [0, 2, 4])
      rest.()
      use_until(home, panel.(record), fn -> shown.(record) == @still end)
      steps(home, at, [12])
      rest.()
      _ = heard()

      use_until(home, panel.(play), fn -> shown.(play) == @working end)
      wait_until(fn -> shown.(play) == @still end, 6_000)
      assert heard() == for(semitone <- [0, 2, 4], do: FloorPiano.note(1, semitone))

      use_until(home, panel.(clear), fn -> shown.(clear) == @working end)
      use_unit(home, panel.(play))
      Process.sleep(700)
      assert shown.(play) == @still
      assert heard() == []
    end
  end

  test "the Pumera Matriarch Den: each meal brings a cub and is kept, the fifth the achievement; the ward and the lure",
       %{owner: owner, state: state} do
    home = home_with(state, owner, 538, 1)
    %{matriarch: matriarch, cub: cub, meat: meat, ward: ward, lure: lure} = PumeraDen.units()
    count = fn id -> length(units(home, id)) end
    look = fn -> trigger(home, "PumeraDen", :on_timer, [:look, nil]) end
    %{id: rid} = BezgelorWorld.Housing.residence_of(owner.id)

    wait_until(
      fn -> Enum.map([matriarch, cub, meat, ward, lure], count) == [1, 0, 1, 1, 0] end,
      5_000
    )

    # The client offers the meat to the residence's owner alone, and shows nobody else the ward.
    for id <- [meat, ward], do: assert(of_the_plot?(home, owner, hd(units(home, id)).entity.guid))

    # Without meat she is not fed.
    use_unit(home, hd(units(home, matriarch)))
    Process.sleep(5_500)
    assert count.(cub) == 0

    # The meat is taken; she is fed.
    use_unit(home, hd(units(home, meat)))
    wait_until(fn -> has?(home, PumeraDen.spells().carried) and count.(meat) == 0 end, 5_000)
    look.()
    assert count.(meat) == 0
    use_unit(home, hd(units(home, matriarch)))
    wait_until(fn -> count.(cub) == 1 end, 8_000)
    refute has?(home, PumeraDen.spells().carried)
    assert %{"2:pumera" => [1, 0]} = Db.load(rid).garden

    # Four more meals.
    achievements = fn -> BezgelorWorld.Progress.PlayerCache.get(owner.id).achievements end
    [%{entity: mother}] = units(home, matriarch)
    player = %{guid: home.player}

    for meals <- 2..5 do
      trigger(home, "PumeraDen", :on_activate, [
        player,
        %{creature_id: meat, position: mother.position},
        :activate
      ])

      assert PumeraDen.achievement() not in achievements.()

      trigger(home, "PumeraDen", :on_activate, [
        player,
        %{creature_id: matriarch, position: mother.position},
        :activate
      ])

      look.()
      assert count.(cub) == meals
    end

    wait_until(fn -> PumeraDen.achievement() in achievements.() end, 3_000)

    # The ward sends them away, the lure brings them back as they were.
    answer(home, hd(units(home, ward)), 1)

    wait_until(
      fn -> Enum.map([matriarch, cub, meat, ward, lure], count) == [0, 0, 0, 0, 1] end,
      5_000
    )

    assert %{"2:pumera" => [5, 1]} = Db.load(rid).garden
    answer(home, hd(units(home, lure)), 0)
    look.()
    assert count.(matriarch) == 0
    answer(home, hd(units(home, lure)), 1)
    wait_until(fn -> Enum.map([matriarch, cub, ward, lure], count) == [1, 5, 1, 0] end, 5_000)

    # All of it goes with the plug.
    {_, state} = unplug(home)

    wait_until(
      fn -> Enum.map([matriarch, cub, meat, ward, lure], count) == [0, 0, 0, 0, 0] end,
      6_000
    )

    # Her meals are kept without the plug, and her cubs are there when it is placed again.
    assert %{"2:pumera" => [5, 0]} = Db.load(rid).garden
    Commands.run(["plug", "#{home.plot}", "538", "2"], state)
    wait_until(fn -> {count.(matriarch), count.(cub)} == {1, 5} end, 8_000)
  end

  test "the Bot Workshop: a reprogrammed construct follows its player, a botched one attacks, one at a time",
       %{owner: owner, state: state} do
    home = home_with(state, owner, 266, 2, @large_plot)

    %{station: station, friendly: friendly, hostile: hostile} = BotWorkshop.units()

    count = fn id -> length(units(home, id)) end

    answer(home, node(home, station), 1)
    wait_until(fn -> count.(friendly) == 1 end, 4_000)
    answer(home, node(home, station), 0)
    Process.sleep(300)
    assert {count.(friendly), count.(hostile)} == {1, 0}

    %{guid: guid} = node(home, station)
    trigger(home, "BotWorkshop", :on_timer, [{:over, guid}, nil])
    wait_until(fn -> count.(friendly) == 0 end, 3_000)

    answer(home, node(home, station), 0)
    wait_until(fn -> count.(hostile) == 1 end, 4_000)
    [%{entity: %{guid: foe}}] = units(home, hostile)

    # It is brought out as often as its player likes: its death gives neither loot nor experience.
    wait_until(
      fn ->
        flags = Instance.get_creature(home.key, foe)[:script_flags] || %{}
        flags[:no_loot] == true and flags[:no_experience] == true
      end,
      2_000
    )

    wait_until(
      fn -> Instance.get_creature(home.key, foe).ai.target_guid == home.player end,
      4_000
    )

    unplug(home)
    wait_until(fn -> count.(hostile) == 0 end, 6_000)
  end

  test "two Bot Workshops: a player has one construct, for the whole of its time", %{
    owner: owner,
    state: state
  } do
    home = home_with(state, owner, 266, 2, @large_plot)
    %{station: station, friendly: friendly} = BotWorkshop.units()
    {_, _} = Commands.run(["plug", "6", "266", "2"], home.state)
    other = fn -> Enum.find(nodes(home.key, 6), &(&1.creature_id == station)) end
    wait_until(fn -> other.() != nil end, 4_000)
    count = fn -> length(units(home, friendly)) end

    answer(home, node(home, station), 1)
    wait_until(fn -> count.() == 1 end, 4_000)
    answer(home, other.(), 1)
    Process.sleep(300)

    assert count.() == 1,
           "the second workshop gave another construct, which goes when the first one's time is up"
  end

  test "the Spiderbot Disguise, which shows no buff icon, brings a button that takes it off, and does not last in a fight", %{
    owner: owner,
    state: state
  } do
    home = home_with(state, owner, 266, 2, @large_plot)
    disguise = BotWorkshop.spells().disguise

    # (two of its effects bring the bar, and it goes with the last of them)
    bars = fn ->
      auras = :sys.get_state(home.pid).player_info[home.player].auras
      for {_, %{action_bar: bar}} <- auras, uniq: true, do: bar
    end

    use_unit(home, node(home, BotWorkshop.units().workbench))
    wait_until(fn -> has?(home, disguise) end, 6_000)
    assert [%{shortcut_set: slot, set_id: 416}] = bars.()

    press = %{set: slot, index: 0, target: home.player, position: nil, client_cast_id: 900}
    assert Instance.bar_button(home.key, home.player, press) == :cast
    wait_until(fn -> not has?(home, disguise) end, 4_000)
    assert bars.() == []

    # Its own row (Spell4Aura 41433, caster persistence 30354: not in combat) takes it off in a fight: the workbench's cast
    # goes through, and nothing of it stays while the botched construct attacks.
    %{station: station, hostile: hostile, workbench: workbench} = BotWorkshop.units()
    health = fn -> :sys.get_state(home.pid).entities[home.player].health end
    casting? = fn ->
      pending = :sys.get_state(home.pid).player_info[home.player].caster.pending
      Enum.any?(pending, fn {_id, cast} -> cast.spell4.id == disguise end)
    end

    answer(home, node(home, station), 0)
    wait_until(fn -> length(units(home, hostile)) == 1 end, 4_000)
    whole = health.()
    wait_until(fn -> health.() < whole end, 8_000)
    use_unit(home, node(home, workbench))
    wait_until(casting?, 3_000)
    wait_until(fn -> not casting?.() end, 4_000)
    wait_until(fn -> not has?(home, disguise) and bars.() == [] end, 1_500)
  end
end
