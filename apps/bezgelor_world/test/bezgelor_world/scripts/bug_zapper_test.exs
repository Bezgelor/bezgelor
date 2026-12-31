defmodule BezgelorWorld.Scripts.BugZapperTest do
  @moduledoc """
  What "Bug Zapper" (6891, Ellevar) tells the player who does it (GitHub #2474). The stations count only in the order of the
  manual (`BezgelorWorld.Quest.BugZapperTest`, #1447), and the server said nothing at any of them: seven players reported a
  quest that does not count. Three recordings show what the live game said (docs/design/designed-values.md, "Units used in a
  set order"):

    * the operation manual opens a window with the order, for 5 s;
    * a station in its turn: Spell4 54569 on the player, and "EDP Station 4 has been successfully calibrated.", 5 s;
    * a station out of turn, the first press included: Spell4 36374 at the player, who is thrown back and hurt, and a
      warning, 8 s;
    * the last station: neither, the objective is done.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 180_000

  @ellevar 22
  @dominion 166
  @quest 6891

  @manual {33_451, {-2519.86, -760.616, -2966.28}}
  @stations %{
    1 => {32_572, {-2472.853, -762.7078, -2989.253}},
    2 => {32_744, {-2463.323, -763.4398, -2922.819}},
    3 => {32_745, {-2537.319, -767.9106, -2899.486}},
    4 => {32_746, {-2570.23, -764.8594, -2931.587}},
    5 => {32_747, {-2567.775, -766.2307, -2979.932}}
  }

  @order_text 296_019
  @calibrated_text 302_850
  @warning_text 293_984

  @rush 54_569
  @shock 36_374
  @throw_row 75_589
  @damage_row 75_590

  # StoryTextSourceType CreatureUnit: a unit id and its Creature2 id.
  @creature_unit 4

  # A cast bar of 2 s and the 2.2 s to the window, on a slow machine.
  @wait 12_000

  defp start(objectives) do
    id = 74_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    units = [elem(@manual, 0) | for({_, {creature, _}} <- @stations, do: creature)]

    scripts =
      for unit <- units,
          {module, args} <- Registry.lookup(:creature, unit),
          do: {:creature, [unit], module, args}

    zone = start_zone(world_id: @ellevar, instance_id: id, scripts: scripts)

    conn = connection()

    player =
      enter(zone, conn,
        id: id,
        position: beside(elem(@manual, 1)),
        health: 4_000,
        luck: false,
        character: [level: 9, faction_id: @dominion]
      )

    # (The client has the stations: it is sent the casts of the units it was shown only.)
    for {_, {creature, at}} <- @stations,
        %{entity: %{guid: station}} <- creatures_of(zone, creature, at, 1.0),
        do: CreatureViewers.add(station, conn)

    %{zone: zone, player: player, id: id}
  end

  defp beside({x, y, z}), do: {x + 1.5, y, z}

  # The player walks to the unit and uses it (its cast bar takes 2 s). Returns the unit's guid.
  defp use_unit(%{zone: zone, player: player}, {creature, at}) do
    [%{entity: %{guid: unit}}] = creatures_of(zone, creature, at, 1.0)
    near = beside(at)
    Instance.player_moved(zone, player, near, {Telegraph.angle_to(near, at), 0.0, 0.0})
    Instance.activate_unit(zone, player, unit, :cast, System.unique_integer([:positive]))
    unit
  end

  defp press(run, number), do: use_unit(run, @stations[number])

  defp max_health(%{zone: zone, player: player}) do
    {:ok, %{max_health: max}} = Instance.get_entity(zone, player)
    max
  end

  defp facing(%{zone: zone}, number) do
    {creature, at} = @stations[number]
    [%{entity: %{rotation: rotation}}] = creatures_of(zone, creature, at, 1.0)
    rotation
  end

  defp progress(%{id: id}), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  # A window with words of its own: text, no random line, the actors, no sound, the Center window (type 3), time, style.
  defp window(text, ms, actors \\ <<0>>),
    do:
      <<text::little-32, 0::little-32>> <>
        actors <> <<0::little-32, 3::little-32, ms::little-32, 0::little-32>>

  # The window that says which station is calibrated: `$(rvl_me.name)` is the station.
  defp assert_calibrated(unit, number) do
    {creature, _} = @stations[number]
    data = await_packet(:server_story_panel_custom_show, @wait)
    {text, actor, ms} = named_window(data)
    assert {text, ms} == {@calibrated_text, 5_000}, "station #{number}"
    assert actor == %{type: @creature_unit, unit: unit, creature: creature, token: "rvl_me"}
  end

  defp named_window(data) do
    alias BezgelorProtocol.PacketReader, as: R
    r = R.new(data)
    {:ok, text, r} = R.read_uint32(r)
    {:ok, 0, r} = R.read_uint32(r)
    {:ok, 1, r} = R.read_bits(r, 8)
    {:ok, type, r} = R.read_bits(r, 3)
    {:ok, unit, r} = R.read_uint32(r)
    {:ok, creature, r} = R.read_bits(r, 18)
    {:ok, 0, r} = R.read_uint32(r)
    {:ok, token, r} = R.read_string(r)
    {:ok, 0, r} = R.read_uint32(r)
    {:ok, 3, r} = R.read_uint32(r)
    {:ok, ms, _} = R.read_uint32(r)
    {text, %{type: type, unit: unit, creature: creature, token: token}, ms}
  end

  # The Go of a cast of `spell` that names the player: its rows on them.
  defp rows_on(player, spell) do
    <<cast::little-32, _::binary>> = await_spell_start(spell, @wait)
    rows_of(player, cast)
  end

  defp rows_of(player, cast) do
    go = SpellPacketDecode.go(await_packet(:server_spell_go, @wait))

    if go.server_unique_id == cast,
      do: go.targets |> Enum.filter(&(&1.unit_id == player)) |> Enum.flat_map(& &1.effects),
      else: rows_of(player, cast)
  end

  defp windows_and_casts(packets) do
    for {op, data} <- packets,
        op == :server_story_panel_custom_show or
          (op == :server_spell_start and
             SpellPacketDecode.start(data).spell4_id in [@rush, @shock]),
        do: op
  end

  test "the operation manual shows the order" do
    run = start([0, 0])
    use_unit(run, @manual)

    assert await_packet(:server_story_panel_custom_show, @wait) == window(@order_text, 5_000)
    assert eventually(fn -> progress(run) == [1, 0] end, 4_000)
    assert script_errors(run.zone) == []
  end

  test "in the order of the manual each station but the last says that it is calibrated, and the last does the step" do
    run = start([1, 0])

    for number <- [4, 2, 5, 1] do
      unit = press(run, number)
      assert rows_on(run.player, @rush) != [], "station #{number}: no speed for the player"
      assert_calibrated(unit, number)
      assert progress(run) == [1, 0]
    end

    press(run, 3)
    assert eventually(fn -> progress(run) == [1, 1] end, @wait)
    assert windows_and_casts(collect_packets_for(3_500)) == []
    assert script_errors(run.zone) == []
  end

  test "a station out of turn throws the player back, hurts them and warns them, and the order starts again" do
    run = start([1, 0])

    # The first press of all, and one after a right one.
    for presses <- [[2], [4, 3]] do
      {right, [wrong]} = Enum.split(presses, -1)
      for number <- right, do: run |> press(number) |> assert_calibrated(number)

      facing = facing(run, wrong)
      press(run, wrong)
      rows = rows_on(run.player, @shock)
      assert Enum.map(rows, & &1.spell4_effect_id) == [@throw_row, @damage_row]
      assert %{damage: %{raw: raw}} = List.last(rows)

      # A quarter of the player's health (parameter type 7, 0.25) with a hit's spread, before what they resist.
      quarter = max_health(run) / 4
      assert_in_delta raw, quarter, quarter * 0.06
      assert await_packet(:server_story_panel_custom_show, @wait) == window(@warning_text, 8_000)
      assert progress(run) == [1, 0]
      assert facing(run, wrong) == facing, "station #{wrong} turned to the player"
    end

    # Station 2 is the second of the order: out of turn after a wrong one.
    press(run, 2)
    assert rows_on(run.player, @shock) != []
    assert script_errors(run.zone) == []
  end

  test "before the manual is found, and once the step is done, a station says nothing" do
    for objectives <- [[0, 0], [1, 1]] do
      run = start(objectives)
      for number <- [4, 1], do: press(run, number) && Process.sleep(2_500)
      assert windows_and_casts(collect_packets_for(3_000)) == [], inspect(objectives)
    end
  end
end
