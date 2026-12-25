defmodule BezgelorWorld.Quest.DominionReservesTest.Hand do
  @moduledoc false
  use BezgelorWorld.Script

  # Runs the script actions it is handed.
  @impl true
  def on_signal(:do, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.DominionReservesTest do
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @quest 6_440
  @projection 33_665
  @medic 29_057
  @medic_copy 29_400
  @report_at {-2060.2, -909.5, -1013.9}

  @supply 28_231
  @probe 29_059
  @defender 29_058
  @beside_supply {-2061.0, -903.16, -928.0}
  # An ordinary mount: the creature of the SummonMount row of Spell4 2823.
  @other_mount 8_725

  defp zone do
    scripts =
      for {type, bound} <- [spell: @projection, creature: @supply, quest: @quest],
          {module, args} <- Registry.lookup(type, bound),
          do: {type, [bound], module, args}

    start_zone(
      world_id: 22,
      instance_id: 820_000 + System.unique_integer([:positive]),
      scripts: scripts ++ [{:map, [22], __MODULE__.Hand, nil}],
      load_timeout: 240_000
    )
  end

  # A player of the quest, in the bot.
  defp pilot(zone, objectives) do
    id = 74_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @beside_supply,
        character: [level: 17, class: 4, faction_id: 166]
      )

    [%{entity: %{guid: supply}}] = creatures_of(zone, @supply, @beside_supply, 15.0)
    Instance.activate_unit(zone, guid, supply, :cast)
    assert eventually(fn -> riding(zone, guid) == @probe end, 6_000)
    {id, guid}
  end

  defp state(zone),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))

  defp riding(zone, guid), do: get_in(state(zone).player_info, [guid, :mount, :creature_id])
  defp steps(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp create_projection(zone, guid, target) do
    Instance.bar_button(zone, guid, %{
      set: 0,
      index: 0,
      target: target,
      position: nil,
      client_cast_id: 7
    })
  end

  defp stand(zone, guid, at) do
    Instance.update_entity_position(zone, guid, at)
    assert eventually(fn -> state(zone).entities[guid].position == at end, 2_000)
  end

  test "Create Projection from the bot at the Field Medic counts, and her copy stands beside her" do
    zone = zone()
    {id, guid} = pilot(zone, [0, 1, 0, 0])
    stand(zone, guid, @report_at)
    [%{entity: %{guid: medic, position: at}}] = creatures_of(zone, @medic, @report_at, 10.0)
    collect_packets(100)

    assert :cast = create_projection(zone, guid, medic)

    # The beam at her and the bot's own hologram are the spell's Go.
    assert Decode.go(await_packet(:server_spell_go)).server_unique_id
    assert eventually(fn -> steps(id) == [1, 1, 1, 0] end, 2_000)

    assert eventually(fn -> creatures_of(zone, @medic_copy, at, 10.0) != [] end, 4_000)
    [%{entity: %{guid: copy}}] = creatures_of(zone, @medic_copy, at, 10.0)

    # The copy wears its own hologram (action set 503).
    assert [{^copy, 12_398}, {^copy, 12_401}] =
             for(
               {:server_spell_visual_list_add, packet} <- collect_packets(300),
               {^copy, effect} <- visual_effects(packet),
               do: {copy, effect}
             )

    assert_action(zone, {:say, ^medic, {:line, 251_120}}, 2_000)
    assert_action(zone, {:say, {:spawned, _}, {:line, 251_119}}, 2_000)
    assert await_packet(:server_story_panel_custom_show, 8_000)
    assert riding(zone, guid) == @probe
    assert script_errors(zone) == []
  end

  test "the last projection ends the connection: back beside the supply" do
    zone = zone()
    {id, guid} = pilot(zone, [1, 1, 1, 2])

    [%{entity: %{guid: defender, position: {x, y, z}}} | _] =
      creatures_of(zone, @defender, @beside_supply, 150.0)

    stand(zone, guid, {x + 3.0, y, z})

    create_projection(zone, guid, defender)
    assert eventually(fn -> steps(id) == [1, 1, 1, 3] end, 2_000)
    assert riding(zone, guid) == @probe
    assert eventually(fn -> riding(zone, guid) == nil end, 5_000)
    assert state(zone).entities[guid].position == @beside_supply
    assert script_errors(zone) == []
  end

  test "the connection's end leaves a mount taken after Sever Connection alone, and says nothing" do
    zone = zone()
    {_id, guid} = pilot(zone, [1, 1, 1, 2])
    trigger(zone, "Hand", :on_signal, [:do, [{:dismount, guid}, {:mount, guid, @other_mount}]])
    assert riding(zone, guid) == @other_mount
    collect_packets(200)

    trigger(zone, "DominionReserves", :on_timer, [{:end, guid}, nil])
    assert riding(zone, guid) == @other_mount
    refute_packet(:server_story_panel_custom_show, 300)
  end

  test "the last projection cannot end a new connection to the same model" do
    zone = zone()
    {_id, guid} = pilot(zone, [1, 1, 1, 2])
    first = state(zone).player_info[guid].mount.guid
    trigger(zone, "Hand", :on_signal, [:do, [{:dismount, guid}, {:mount, guid, @probe}]])
    second = state(zone).player_info[guid].mount.guid
    refute first == second

    trigger(zone, "DominionReserves", :on_timer, [{:end, guid}, first])
    assert %{guid: ^second} = state(zone).player_info[guid].mount
    refute_packet(:server_story_panel_custom_show, 300)
    assert script_errors(zone) == []
  end

  test "a projection made before its turn makes no copy and does not swallow the one made in its turn" do
    zone = zone()
    {id, guid} = pilot(zone, [1, 0, 0, 0])
    stand(zone, guid, @report_at)
    [%{entity: %{guid: medic, position: at}}] = creatures_of(zone, @medic, @report_at, 10.0)

    create_projection(zone, guid, medic)
    # (the spell's 8 s cooldown)
    Process.sleep(8_500)
    assert creatures_of(zone, @medic_copy, at, 10.0) == []
    assert steps(id) == [1, 0, 0, 0]

    trigger(zone, "Hand", :on_signal, [:do, [{:advance_objective, guid, 9915, 1}]])
    assert eventually(fn -> steps(id) == [1, 1, 0, 0] end, 2_000)
    create_projection(zone, guid, medic)
    assert eventually(fn -> steps(id) == [1, 1, 1, 0] end, 3_000)
  end

  defp visual_effects(data) do
    {:ok, count, r} = PacketReader.read_bits(PacketReader.new(data), 32)

    Stream.unfold({count, r}, fn
      {0, _} ->
        nil

      {n, r} ->
        {:ok, _id, r} = PacketReader.read_bits(r, 32)
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, visual, r} = PacketReader.read_bits(r, 17)
        {:ok, _, r} = PacketReader.read_bits(r, 162)
        {{unit, visual}, {n - 1, r}}
    end)
  end
end
