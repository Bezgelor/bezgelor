defmodule BezgelorWorld.Zone.ArkshipHeistTest do
  @moduledoc """
  "The Arkship Heist" (9501 Dominion, 9502 Exile): "Enter the teleporter in the Enigma Chamber / the Secret
  Ops Center to travel to the Gambler's Ruin / the Destiny", "Extract the Primal Pattern from the Infused
  Datacube", "Collect the Primal Pattern". The museums of the two arkships are world 3023, which was not built:
  the teleporter of the Secret Ops Center led nowhere, the one of the Enigma Chamber was not there, and the
  door in Illium to the Enigma Chamber moved nobody.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances, as: Data
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{Instances, ObjectiveTeleports, Teleporters}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PortalPads

  @world 3023
  @datacube 59_720
  # {quest, faction, teleporter, its world, its place, the arrival, the datacube's marker, the way out}
  @sides [
    {9502, 167, 62_121, 51, 46_010, 45_945, 46_296, "arkship-heist-dominion-museum:exit"},
    {9501, 166, 62_122, 22, 46_038, 45_946, 46_295, "arkship-heist-exile-museum:exit"}
  ]

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp accept(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  # A character of the zone's own connection (it is made after the zone starts), who wears `key`, a Genesis Key of
  # the first attunement, with its first two steps done: The Arkship Heist is the third (ItemImbuement 365, 366).
  defp attuned(faction, key) do
    race = if faction == 167, do: 1, else: 5

    {_account, %{id: id}} =
      BezgelorDb.DataCase.account_with_character(%{race: race, faction_id: faction, level: 50})

    BezgelorDb.Repo.insert!(%BezgelorDb.Schema.InventoryItem{
      character_id: id,
      item_id: key,
      container_type: :equipped,
      slot: 9,
      imbuement_progress: 2
    })

    BezgelorDb.WornCache.invalidate(id)
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  defp arrive(zone, id, faction, position) do
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 50, faction_id: faction],
        health: 100_000
      )

    collect_packets(200)
    guid
  end

  # The player walks the straight line `from` -> `to` in steps of about 2 m.
  defp walk(zone, guid, {x1, y1, z1} = from, {x2, y2, z2} = to) do
    steps = max(ceil(distance(from, to) / 2), 1)

    for i <- 1..steps, f = i / steps do
      Instance.player_moved(
        zone,
        guid,
        {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f},
        nil
      )

      _ = Instance.info(zone)
    end
  end

  # Use a unit with a client side interaction (a bar the client answers).
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :instant
    end
  end

  defp open_world(world),
    do: start_zone(world_id: world, instance_id: 860_000 + System.unique_integer([:positive]))

  defp museums do
    start_zone(
      world_id: @world,
      instance_id: 860_000 + System.unique_integer([:positive]),
      instance: %{kind: :micro, owner: nil, difficulty: 0, defeated: []}
    )
  end

  test "world 3023 is a micro instance, and each side's teleporter leads to the enemy arkship's museum" do
    doc = Data.for_world(@world)
    assert doc["slug"] == "the-arkship-heist"
    assert Data.validate(doc) == []
    assert Rules.kind(@world) == :micro
    assert Rules.instanced?(@world)

    for {quest, _faction, pad, _world, _at, arrival, cube, _out} <- @sides do
      assert {:ok, %{direction: :enter, world_id: @world, dialog: false}} = Instances.portal(pad)
      assert PortalPads.walk_in?(pad)
      refute PortalPads.clickable_portal?(pad)

      assert %{position: position, world_location_id: ^arrival} = Data.start(doc, pad)
      assert distance(position, marker(arrival)) < 0.01
      assert distance(position, marker(cube)) < 50

      # Lit with the quest accepted, and only then.
      rule = PortalPads.lit_rule(pad)
      assert rule != nil
      refute PortalPads.lit?(rule, QuestLog.new([]))
      assert PortalPads.lit?(rule, QuestLog.new([%{id: quest, state: 1, objectives: [0, 0, 0]}]))
    end
  end

  for {quest, faction, pad, world, at, _arrival, _cube, _out} <- @sides do
    test "#{quest}: walking onto the teleporter #{pad} does the first step and leads in" do
      {quest, pad} = {unquote(quest), unquote(pad)}
      zone = open_world(unquote(world))
      # (the quest is in the log only while the key is worn)
      id = attuned(unquote(faction), unquote(if faction == 167, do: 42_223, else: 42_222))
      accept(id, quest, [0, 0, 0])
      {x, y, z} = at = marker(unquote(at))
      guid = arrive(zone, id, unquote(faction), {x, y, z + 25.0})
      assert [%{entity: %{guid: unit}}] = creatures_of(zone, pad, at, 2.0)

      walk(zone, guid, {x, y, z + 25.0}, at)
      assert_receive {:connection_message, {:use_portal, ^unit}}, 5_000
      assert eventually(fn -> progress(id, quest) == [1, 0, 0] end, 3_000)
    end

    test "#{quest}: the teleporter #{pad} takes nobody without the quest", %{id: id} do
      zone = open_world(unquote(world))
      {x, y, z} = at = marker(unquote(at))
      guid = arrive(zone, id, unquote(faction), {x, y, z + 10.0})
      walk(zone, guid, {x, y, z + 10.0}, at)
      refute_receive {:connection_message, {:use_portal, _}}, 1_000
    end
  end

  for {quest, faction, _pad, _world, _at, arrival, cube, out} <- @sides do
    test "#{quest}: from the arrival to the datacube, the pattern, and back onto the same teleporter" do
      quest = unquote(quest)
      zone = museums()
      id = attuned(unquote(faction), unquote(if faction == 167, do: 42_223, else: 42_222))
      accept(id, quest, [1, 0, 0])
      arrival = marker(unquote(arrival))
      {cx, cy, cz} = cube = marker(unquote(cube))
      beside = {cx, cy, cz + 2.0}
      guid = arrive(zone, id, unquote(faction), arrival)

      # The teleporter under a player who has just arrived does not send them back.
      walk(zone, guid, arrival, beside)
      refute_received {:connection_message, {:run, _, _, _}}
      assert progress(id, quest) == [1, 0, 0]

      assert [%{entity: %{guid: datacube}} = unit] = creatures_of(zone, @datacube, cube, 1.0)
      assert ServerEntityCreate.from_creature(unit).active_prop_id > 0
      press(zone, guid, datacube)
      assert eventually(fn -> match?([1, 1, _], progress(id, quest)) end, 5_000)

      walk(zone, guid, beside, arrival)
      assert_receive {:connection_message, {:run, _from, _ref, fun}}, 5_000
      assert is_function(fun, 1)
      assert progress(id, quest) == [1, 1, 1]
      assert %{exit: "instance", world_id: @world} = Teleporters.get(unquote(out))
      assert script_errors(zone) == []
    end
  end

  test "the pattern counts only with the key worn: nothing for a player without it", %{id: id} do
    {quest, faction, _pad, _world, _at, _arrival, cube, _out} = hd(@sides)
    accept(id, quest, [1, 0, 0])
    zone = museums()
    {cx, cy, cz} = cube = marker(cube)
    guid = arrive(zone, id, faction, {cx, cy, cz + 2.0})
    assert [%{entity: %{guid: datacube}}] = creatures_of(zone, @datacube, cube, 1.0)
    press(zone, guid, datacube)
    refute eventually(fn -> progress(id, quest) != [1, 0, 0] end, 4_000)
  end

  # {name, unit, where it stands, the prop it stands in place of, where it leads}
  @doors [
    {"the door in Illium into the Reception", 62_188, {-3458.51, -879.92, -1054.02}, 5_703_882,
     45_956},
    {"the Reception's door back to Illium", 62_189, {-3156.05, -1037.31, -1760.54},
     10_801_848_488_483, 45_976},
    {"the Reception's elevator to the Enigma Chamber", 62_186, {-3153.83, -1034.37, -1781.57},
     11_025_186_787_875, 46_291},
    {"the Enigma Chamber's elevator back to the Reception", 62_187, {-3253.91, -1026.5, -1791.01},
     4_608_505_647_653, 46_040}
  ]

  for {name, creature, at, prop, to} <- @doors do
    test "#{name} moves a player with no quest", %{id: id} do
      zone = open_world(22)
      {x, y, z} = at = unquote(Macro.escape(at))
      to = marker(unquote(to))
      guid = arrive(zone, id, 166, {x, y, z + 1.5})

      assert [%{entity: %{guid: unit}} = door] = creatures_of(zone, unquote(creature), at, 1.0)
      assert ServerEntityCreate.from_creature(door).active_prop_id == unquote(prop)
      press(zone, guid, unit)

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 22
      assert distance(location.position, to) < 0.5
    end
  end

  test "each landing is a short walk from the next way on" do
    # Reception: the arrival, the elevator, and the elevator's return; the chamber: the elevator and the teleporter.
    assert distance(marker(45_956), {-3153.83, -1034.37, -1781.57}) < 25
    assert distance(marker(46_040), {-3156.05, -1037.31, -1760.54}) < 20
    assert distance(marker(46_291), marker(46_038)) < 65
  end

  # Reports 3668 and 4171: the door in Illium set the player down outside the Reception, in front of its shut door, and
  # the floor there ends 17 m behind them. Both rooms lie towards -z from their doors, and the client's exit markers of
  # the two zones (45974, 45975) stand on the other side.
  test "each landing under Illium is inside its room, on the far side of the door from the void" do
    for {entrance, door} <- [
          {62_188, {-3156.05, -1037.31, -1760.54}},
          {62_186, {-3253.91, -1026.5, -1791.01}}
        ] do
      {_, _, z} = at = ObjectiveTeleports.exit_unit(entrance, nil).to.position
      {_, _, door_z} = door
      assert z < door_z - 1, "#{entrance} lands at #{inspect(at)}, not inside the room"
      assert distance(at, door) < 10
    end
  end
end
