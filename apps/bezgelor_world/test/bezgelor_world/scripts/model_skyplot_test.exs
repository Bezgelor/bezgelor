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

  test "each Decorations Expert swaps the decor beside them, and only one decor stays on", %{
    zone: zone
  } do
    experts = clones(zone, 73_662)
    assert length(experts) == 6
    conn = connection()
    guid = enter(zone, conn, position: hd(experts).entity.position)
    # (the client's own connection does this as it is sent a unit)
    for d <- clones(zone, @decor_demo), do: BezgelorWorld.CreatureViewers.add(d.entity.guid, conn)

    worn = fn ->
      for d <- clones(zone, @decor_demo), into: %{} do
        auras = Unit.from_creature(Instance.get_creature(zone, d.entity.guid)).auras
        {d.entity.guid, Enum.filter(Map.keys(ModelSkyplot.decor()), &(&1 in auras))}
      end
    end

    shown =
      for expert <- experts, into: %{} do
        Instance.player_moved(zone, guid, expert.entity.position, nil)
        assert [{demo, display}] = expert_shows(talk(zone, guid, expert, :interact))
        {demo, display}
      end

    first = worn.()
    # What the client is told to draw is the decor of the spell the unit wears.
    for {demo, [spell]} <- first,
        do: assert(shown[demo] == display_of(ModelSkyplot.decor()[spell]))

    # A player who comes later is shown it too (the display the unit's create carries).
    for {demo, display} <- shown,
        do:
          assert(
            BezgelorProtocol.CreatureView.node_display(Instance.get_creature(zone, demo)) ==
              display
          )

    assert map_size(first) == 6
    assert Enum.all?(first, fn {_, on} -> length(on) == 1 end), inspect(first)

    Process.sleep(ModelSkyplot.quiet_ms())
    Instance.player_moved(zone, guid, hd(experts).entity.position, nil)
    talk(zone, guid, hd(experts), :interact)
    second = worn.()
    assert Enum.all?(second, fn {_, on} -> length(on) == 1 end), inspect(second)
    assert Enum.count(second, fn {demo, on} -> on != first[demo] end) == 1
    assert script_errors(zone) == []
  end
end
