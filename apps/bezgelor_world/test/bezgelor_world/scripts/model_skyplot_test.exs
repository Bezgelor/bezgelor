defmodule BezgelorWorld.Scripts.ModelSkyplotTest do
  @moduledoc """
  The clones of Protostar's Model Skyplot ("A Claim to Stake", 10525 / 10526). Player reports (#1285): the talks
  counted, and nobody said or showed anything.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.Scripts.ModelSkyplot
  alias BezgelorWorld.Spell.Unit

  @clones [73_422, 73_662, 73_663, 73_664]
  @decor_demo 73_690

  setup do
    # `scripts: nil`: the registry's own bindings, as on a live server.
    zone =
      start_zone(
        world_id: 3460,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: nil
      )

    {:ok, zone: zone}
  end

  defp clones(zone, id), do: creatures_of(zone, id, {1290.0, -494.0, 200.0}, 300.0)

  defp enter_at(zone, clone) do
    guid = enter(zone, connection(), position: clone.entity.position)
    _ = Instance.info(zone)
    collect_packets(300)
    guid
  end

  # {text id, unit id} of every line sent.
  defp said(packets) do
    for {:server_story_text_unit, data} <- packets do
      {:ok, text, reader} = PacketReader.read_bits(PacketReader.new(data), 32)
      # (a RandomTextLine id and 8 bits)
      {:ok, _, reader} = PacketReader.read_bits(reader, 40)
      {:ok, unit, _} = PacketReader.read_bits(reader, 32)
      {text, unit}
    end
  end

  defp spell_start(payload) do
    r = BezgelorProtocol.PacketReader.new(payload)
    {:ok, cast_id, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, spell4_id, _} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    {cast_id, spell4_id}
  end

  # {unit id, display} of every ServerEntityVisualUpdate.
  defp expert_shows(packets) do
    for {:server_entity_visual_update, data} <- packets do
      {:ok, update, _} = ServerEntityVisualUpdate.read(PacketReader.new(data))
      {update.unit_id, update.display_info}
    end
  end

  # What the client is sent of a unit's place, model and spells once its last effect, the dissolve, is on it.
  defp ending(packets, guid) do
    last_on =
      packets
      |> Enum.with_index()
      |> Enum.filter(fn {{opcode, data}, _} ->
        opcode == :server_spell_visual_list_add and unit_of(data) == guid
      end)
      |> List.last()
      |> elem(1)

    for {opcode, <<^guid::little-32, _::binary>>} <- Enum.drop(packets, last_on + 1),
        opcode in [
          :server_entity_destroy,
          :server_entity_create,
          :server_entity_visual_update,
          :server_entity_command
        ],
        do: opcode
  end

  defp unit_of(visual_list) do
    <<_count::little-32, _handle::little-32, unit::little-32, _::binary>> = visual_list
    unit
  end

  defp display_of(creature_id) do
    {:ok, %{display_group_id: group}} = BezgelorData.Store.get(:creatures, creature_id)
    BezgelorData.Store.display_info_for_group(group)
  end

  defp talk(zone, guid, clone, how) do
    case how do
      :interact -> Instance.entity_interact(zone, guid, clone.entity.guid)
      :activate -> Instance.activate_unit(zone, guid, clone.entity.guid)
    end

    collect_packets(700)
  end

  test "every line is in the client's text" do
    for {_clone, ids} <- ModelSkyplot.lines(),
        id <- ids,
        do: assert({:ok, <<_, _::binary>>} = BezgelorData.get_text(id))
  end

  for id <- @clones, how <- [:interact, :activate] do
    test "#{id} says one of its lines (#{how})", %{zone: zone} do
      [clone | _] = clones(zone, unquote(id))
      guid = enter_at(zone, clone)
      unit = clone.entity.guid

      assert [{text, ^unit}] = said(talk(zone, guid, clone, unquote(how)))
      assert text in ModelSkyplot.lines()[unquote(id)]
      # Talked to again at once, it stays quiet.
      assert said(talk(zone, guid, clone, unquote(how))) == []
    end
  end

  for {id, spell} <- [{73_663, 85_631}, {73_664, 85_632}] do
    test "#{id} casts #{spell} on the player", %{zone: zone} do
      [clone] = clones(zone, unquote(id))
      guid = enter_at(zone, clone)

      starts =
        for {:server_spell_start, data} <- talk(zone, guid, clone, :interact),
            do: elem(spell_start(data), 1)

      assert unquote(spell) in starts
      assert script_errors(zone) == []
    end
  end

  test "each Decorations Expert has the decor of their own place shown, edited and taken away", %{
    zone: zone
  } do
    experts = clones(zone, 73_662)
    assert length(experts) == 6
    demos = clones(zone, @decor_demo)
    own = Map.new(demos, &{&1.entity.guid, ModelSkyplot.decor_at(&1.entity.position)})
    assert own |> Map.values() |> Enum.uniq() |> length() == 6

    conn = connection()
    guid = enter(zone, conn, position: hd(experts).entity.position)
    # (the client's own connection does this as it is sent a unit)
    for d <- demos, do: BezgelorWorld.CreatureViewers.add(d.entity.guid, conn)
    places = Map.new(demos, &{&1.entity.guid, {&1.entity.position, &1.entity.rotation}})

    for expert <- experts do
      Instance.player_moved(zone, guid, expert.entity.position, nil)
      Instance.entity_interact(zone, guid, expert.entity.guid)
    end

    # A talk while the piece is shown says a line and starts nothing.
    first = collect_packets_for(ModelSkyplot.quiet_ms() + 200)
    assert length(said(first)) == 6
    for {demo, spell} <- own, do: assert(spell in auras(zone, demo))
    Instance.entity_interact(zone, guid, List.last(experts).entity.guid)

    {last_ms, :put_back} = List.last(ModelSkyplot.decor_steps())
    rest = collect_packets_for(last_ms - ModelSkyplot.quiet_ms() + 500)
    assert [_] = said(rest)
    packets = first ++ rest
    shown = expert_shows(packets)
    # (the effects go to the players near)
    near = for {:server_spell_visual_list_add, data} <- packets, uniq: true, do: unit_of(data)
    assert near != []

    for {demo, spell} <- own do
      # The decor of the spell the unit wears, and no other model while it is in view.
      assert [display_of(ModelSkyplot.decor()[spell])] ==
               for({^demo, display} <- shown, do: display)

      # It is taken from view as it stands (the client shows a new place, size or model before the piece goes), and then
      # the empty demo is back, in its place.
      if demo in near,
        do: assert([:server_entity_destroy, :server_entity_create | _] = ending(packets, demo))

      assert Instance.get_creature(zone, demo).node_display == display_of(@decor_demo)

      refute spell in auras(zone, demo)
      {position, {yaw, _, _}} = places[demo]
      %{entity: %{position: now, rotation: {turned, _, _}}} = Instance.get_creature(zone, demo)
      assert now == position
      assert_in_delta :math.cos(turned - yaw), 1.0, 0.0001
    end

    # Once it is gone, a talk shows it again.
    expert = List.last(experts)
    Instance.entity_interact(zone, guid, expert.entity.guid)
    assert [{demo, display}] = expert_shows(collect_packets_for(700))
    assert display == display_of(ModelSkyplot.decor()[own[demo]])

    assert script_errors(zone) == []
  end

  test "the housing editor's effects are put on the decor and all are taken off", %{zone: zone} do
    [expert | _] = clones(zone, 73_662)
    conn = connection()
    guid = enter(zone, conn, position: expert.entity.position)
    demos = clones(zone, @decor_demo)
    for d <- demos, do: BezgelorWorld.CreatureViewers.add(d.entity.guid, conn)
    _ = Instance.info(zone)
    collect_packets(300)
    _ = Instance.entity_interact(zone, guid, expert.entity.guid)
    {last_ms, :put_back} = List.last(ModelSkyplot.decor_steps())
    packets = collect_packets_for(last_ms + 500)

    # The client drops the effects on a unit whose model changes: the piece's model comes before any of them, by enough
    # for it to be there.
    decor = for {_, creature} <- ModelSkyplot.decor(), do: display_of(creature)
    model_at = Enum.find_index(packets, &match?([{_, _}], expert_shows([&1])))
    assert [{_, model}] = expert_shows([Enum.at(packets, model_at)])
    assert model in decor
    assert model_at < Enum.find_index(packets, &(elem(&1, 0) == :server_spell_visual_list_add))
    ms = Map.new(ModelSkyplot.decor_steps(), fn {ms, step} -> {step, ms} end)
    assert ms.editor - ms.appears >= 500

    on = for {:server_spell_visual_list_add, data} <- packets, effect <- visuals(data), do: effect

    off =
      for {:server_spell_visual_effect_remove_list, <<_::32, ids::binary>>} <- packets,
          <<id::little-32 <- ids>>,
          do: id

    assert [ModelSkyplot.smoke() | ModelSkyplot.editor()] -- Enum.map(on, &elem(&1, 1)) == []

    # The editor lets go of the piece before it dissolves (the last effect put on).
    last_on =
      packets
      |> Enum.reverse()
      |> Enum.find_index(&(elem(&1, 0) == :server_spell_visual_list_add))

    before = Enum.drop(packets, -last_on)

    let_go =
      for {:server_spell_visual_effect_remove_list, <<_::32, ids::binary>>} <- before,
          <<id::little-32 <- ids>>,
          do: id

    assert for({handle, effect} <- on, effect in ModelSkyplot.editor(), do: handle) -- let_go ==
             []

    assert Enum.map(on, &elem(&1, 0)) -- off == []
    assert script_errors(zone) == []
  end

  defp auras(zone, guid), do: Unit.from_creature(Instance.get_creature(zone, guid)).auras

  # {handle, visual effect} of a ServerSpellVisualListAdd.
  defp visuals(data) do
    {:ok, count, r} = PacketReader.read_bits(PacketReader.new(data), 32)

    {list, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, handle, r} = PacketReader.read_bits(r, 32)
        {:ok, _unit, r} = PacketReader.read_bits(r, 32)
        {:ok, effect, r} = PacketReader.read_bits(r, 17)

        r =
          Enum.reduce([17, 17, 32, 32, 32, 32], r, fn n, r ->
            elem(PacketReader.read_bits(r, n), 2)
          end)

        {{handle, effect}, r}
      end)

    list
  end

  # {unit id, socket, plug} of every plug sent.
  defp plugs(packets) do
    Enum.flat_map(packets, fn
      {:server_entity_create, data} ->
        with {:ok, guid, r} <- PacketReader.read_uint32(PacketReader.new(data)),
             {:ok, 15, r} <- PacketReader.read_bits(r, 6),
             {:ok, socket, r} <- PacketReader.read_bits(r, 14),
             {:ok, plug, _} <- PacketReader.read_bits(r, 15) do
          [{guid, socket, plug}]
        else
          _ -> []
        end

      _ ->
        []
    end)
  end

  defp destroyed(packets),
    do: for({:server_entity_destroy, <<guid::little-32, _::bitstring>>} <- packets, do: guid)

  defp frames(zone), do: clones(zone, 73_435) ++ clones(zone, 73_437)

  test "a player who comes in is sent a building on every plot, no two alike", %{zone: zone} do
    enter(zone, connection(), position: {1290.0, -494.0, 200.0})
    _ = Instance.info(zone)
    sent = plugs(collect_packets(500))

    wanted = for {_, plots} <- ModelSkyplot.plots(), {socket, _} <- plots, do: socket
    assert Enum.sort(for {_, socket, _} <- sent, do: socket) == Enum.sort(wanted)
    assert length(Enum.uniq_by(sent, &elem(&1, 2))) == 7

    for {size, plots} <- ModelSkyplot.plots(), {socket, _} <- plots do
      {_, _, plug} = List.keyfind(sent, socket, 1)
      assert plug in ModelSkyplot.buildings()[size]
    end

    # The two frames of the capture are not there before a talk.
    assert frames(zone) == []
  end

  test "each architect has a frame built on their own plot, and then another building", %{
    zone: zone
  } do
    architects = clones(zone, 73_422)
    assert length(architects) == 7
    guid = enter(zone, connection(), position: {1290.0, -494.0, 200.0})
    _ = Instance.info(zone)

    before =
      Map.new(plugs(collect_packets(500)), fn {unit, socket, plug} -> {socket, {unit, plug}} end)

    built =
      for architect <- architects do
        Instance.player_moved(zone, guid, architect.entity.position, nil)
        packets = talk(zone, guid, architect, :interact)
        assert plugs(packets) == []

        assert [socket] =
                 for({socket, {unit, _}} <- before, unit in destroyed(packets), do: socket)

        socket
      end

    assert Enum.sort(built) == Enum.sort(Map.keys(before))

    middles = for {_, plots} <- ModelSkyplot.plots(), {_, middle} <- plots, do: middle
    stand = for %{entity: %{position: {x, _, z}}} <- frames(zone), do: {x, z}
    assert Enum.sort(stand) == Enum.sort(middles)

    # A second talk while the frame stands builds nothing more. (The first plots are done by then.)
    Process.sleep(ModelSkyplot.quiet_ms())
    standing = length(frames(zone))
    again = talk(zone, guid, List.last(architects), :interact)
    assert [_] = said(again)
    assert length(frames(zone)) <= standing

    later = plugs(again ++ collect_packets(ModelSkyplot.build_ms()))
    assert Enum.sort(for {_, socket, _} <- later, do: socket) == Enum.sort(built)
    for {_, socket, plug} <- later, do: refute(plug == elem(before[socket], 1))
    assert frames(zone) == []

    # Who comes in now is sent the new buildings.
    enter(zone, connection(), position: {1290.0, -494.0, 200.0})
    _ = Instance.info(zone)
    assert Enum.sort(plugs(collect_packets(500))) == Enum.sort(later)
    assert script_errors(zone) == []
  end

  test "the frame falls apart as the next building comes, and is then taken away", %{zone: zone} do
    [architect | _] = clones(zone, 73_422)
    conn = connection()
    guid = enter(zone, conn, position: architect.entity.position)
    _ = Instance.info(zone)
    collect_packets(500)
    talk(zone, guid, architect, :interact)

    assert [%{entity: %{guid: frame, health: health}}] = frames(zone)
    assert health > 0
    # (the client's own connection does this as it is sent a unit)
    BezgelorWorld.CreatureViewers.add(frame, conn)

    packets = collect_packets_for(ModelSkyplot.build_ms() + 500)
    assert [_] = plugs(packets)

    assert [_] =
             for(
               {:server_entity_death_state, <<^frame::little-32, _::bitstring>>} <- packets,
               do: frame
             )

    refute frame in destroyed(packets)

    # A talk while it falls builds nothing, and one after it does.
    assert [_] = said(talk(zone, guid, architect, :interact))
    Process.sleep(ModelSkyplot.collapse_ms())
    assert Instance.get_creature(zone, frame) in [nil, :error]
    talk(zone, guid, architect, :interact)
    assert [%{entity: %{guid: next}}] = frames(zone)
    assert next != frame
    assert script_errors(zone) == []
  end
end
