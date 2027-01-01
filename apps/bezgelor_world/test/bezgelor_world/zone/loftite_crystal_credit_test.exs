defmodule BezgelorWorld.Zone.LoftiteCrystalCreditTest do
  @moduledoc """
  "By Leaps and Bounds" (3777, Algoroc, world 51): one Loftite Crystal (Creature2 13120) gives one
  Pure Loftite Fragment (Item2 6998), however many movement packets cross it (GitHub #928: the
  crystals do not vanish when touched, and one crystal can give more than one fragment).

  The crystal's step is 5076 ("Collect a Loftite Crystal by jumping through it") and the fragments
  are 4859 (CollectItem, count 8). The zone credits a crossing in
  `BezgelorWorld.Zone.Instance.inert_units_credit/4` and despawns the spawn after it. A crossing
  credited again (while the spawn is still being removed) is a fragment too many.

  A crystal gives its fragment without the quest too (GitHub #4093): the challenge Loftite Collector (40)
  collects that item, and the Town Mineralogist takes "any extra" ones. The three purple crystals high over
  the cliffs (Creature2 21265) are taken the same way, each a step of "This Crystal Better Be Worth It"
  (achievement 857, GitHub #4095).

  A real character and inventory, so the fragment the crystal drops is counted where the player
  would hold it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase, only: [connection: 0, enter: 3, eventually: 2]

  alias BezgelorWorld.Progress.ScriptedAwards
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 180_000

  @world 51
  @quest 3777
  @crystal 13_120
  @fragment 6998
  @purple 21_265
  @worth_it 857
  # Report 543's place among the cliffs' crystals.
  @reported {3587.0, -992.0, -4590.0}

  setup do
    world = {@world, 830_000 + System.unique_integer([:positive])}

    {:ok, _} =
      InstanceSupervisor.start_instance(@world, elem(world, 1), %{id: @world, name: "Algoroc"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, elem(world, 1)) end)
    # The spawns load in handle_continue: this waits for them.
    _ = :sys.get_state(Instance.via_tuple(@world, elem(world, 1)), 120_000)

    {_account, character} =
      account_with_character(%{name: "Crystal#{System.unique_integer([:positive])}"})

    # Objective 5075 (enter the area) done; 5076 and 4859 open.
    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: [1, 0, 0],
      reset: nil
    })

    on_exit(fn -> MemoryStore.reset(character.id) end)

    {:ok, zone: world, character: character}
  end

  defp crystals(zone) do
    zone
    |> Instance.creatures_in_range(@reported, 1_000.0)
    |> Enum.filter(&(&1.entity.creature_id == @crystal))
  end

  defp progress(character_id) do
    case MemoryStore.dump(character_id) |> get_in([:quests, @quest, :objectives]) do
      [_ | _] = objectives -> objectives
      _ -> []
    end
  end

  defp fragments(character_id) do
    for %{item_id: @fragment, quantity: quantity} <- BezgelorDb.Inventory.get_items(character_id),
        reduce: 0,
        do: (total -> total + quantity)
  end

  defp crystal_creature(zone, guid), do: Instance.get_creature(zone, guid)

  defp spawn_position(zone, guid) do
    case crystal_creature(zone, guid) |> Map.fetch!(:spawn_position) do
      {x, y, z} -> {x, y, z}
      [x, y, z] -> {x, y, z}
    end
  end

  defp gone?(zone, guid) do
    case crystal_creature(zone, guid) do
      nil -> true
      creature -> Map.get(creature, :despawned, false)
    end
  end

  # A player who jumps through the crystal: one movement packet from one side of it to the other.
  defp through(zone, guid, position) do
    {x, y, z} = position
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, {0.0, 0.0, 0.0})
    Instance.player_moved(zone, guid, {x + 6.0, y, z}, {0.0, 0.0, 0.0})
    _ = Instance.info(zone)
  end

  defp away(zone, guid, position) do
    {x, y, z} = position
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, {0.0, 0.0, 0.0})
    _ = Instance.info(zone)
  end

  # A cast of the crystal's own still finishing holds its removal (`despawn_after_casts/4`
  # waits up to @despawn_cast_wait_ms for it): the crossing is credited while the spawn is
  # still in the world, which is the window a second packet can cross it in.
  defp hold_removal(zone, crystal_guid) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      caster = %{
        Caster.new()
        | finishing: %{1 => %{due: false, held: false, children: 0, parent: nil}}
      }

      %{state | creature_casters: Map.put(state.creature_casters, crystal_guid, caster)}
    end)
  end

  defp join(zone, character, position) do
    {x, y, z} = position

    enter(zone, connection(),
      id: character.id,
      position: {x - 20.0, y, z},
      character: [level: 6, faction_id: 167]
    )
  end

  test "the spawn data places the Loftite Crystals in world 51" do
    {:ok, store} = BezgelorData.Store.get_creature_spawns(@world)

    placed = Enum.count(store.creature_spawns, &(&1.creature_id == @crystal))

    assert placed > 0,
           "the world #{@world} spawn data places no Loftite Crystal (#{@crystal}): the crystal " <>
             "this change relies on is placed nowhere"
  end

  test "the world-51 zone spawns the crystals as inert units it can credit", %{zone: zone} do
    crystals = crystals(zone)
    assert length(crystals) > 30, "#{length(crystals)} Loftite Crystals in the zone"

    state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))

    assert Enum.any?(state.inert_units, fn {_position, {_unit, creature_id, _trigger}} ->
             creature_id == @crystal
           end),
           "no Loftite Crystal reached the zone's inert units"
  end

  test "jumping through one crystal gives one fragment, crossed once or many times", %{
    zone: zone,
    character: character
  } do
    [%{entity: %{guid: crystal_guid}} | _] = crystals(zone)
    position = spawn_position(zone, crystal_guid)
    guid = join(zone, character, position)

    through(zone, guid, position)

    assert eventually(fn -> progress(character.id) == [1, 1, 1] end, 5_000),
           "the crossing credited nothing: #{inspect(progress(character.id))}"

    assert eventually(fn -> fragments(character.id) == 1 end, 5_000),
           "the crystal dropped no fragment"

    # The same crystal again, at once: the spawn that gave the fragment is gone for the player.
    away(zone, guid, position)
    through(zone, guid, position)
    away(zone, guid, position)
    through(zone, guid, position)

    assert fragments(character.id) == 1,
           "one Loftite Crystal gave #{fragments(character.id)} Pure Loftite Fragments"

    assert progress(character.id) == [1, 1, 1]
    assert eventually(fn -> gone?(zone, crystal_guid) end, 2_000)
  end

  test "a crystal gives its fragment with no quest that asks for it", %{
    zone: zone,
    character: character
  } do
    MemoryStore.reset(character.id)
    [%{entity: %{guid: crystal_guid}} | _] = crystals(zone)
    position = spawn_position(zone, crystal_guid)
    hold_removal(zone, crystal_guid)
    guid = join(zone, character, position)

    through(zone, guid, position)

    assert eventually(fn -> fragments(character.id) == 1 end, 5_000),
           "the crystal gave no fragment"

    # And one only, while it is still being removed.
    refute gone?(zone, crystal_guid), "the crystal went before the window could be crossed again"
    away(zone, guid, position)
    through(zone, guid, position)
    assert fragments(character.id) == 1
  end

  test "a purple crystal is taken by jumping through it and counts for its achievement", %{
    zone: zone,
    character: character
  } do
    assert {:ok, %{achievementTypeId: 12, value: 3}} =
             BezgelorData.Store.get_achievement(@worth_it)

    assert ScriptedAwards.for_touch(@purple) == [@worth_it]

    purple =
      zone
      |> Instance.creatures_in_range(@reported, 1_000.0)
      |> Enum.filter(&(&1.entity.creature_id == @purple))

    assert length(purple) == 3

    Registry.register(BezgelorWorld.Progress.Registry, character.id, nil)
    [%{entity: %{guid: crystal_guid}} | _] = purple
    position = spawn_position(zone, crystal_guid)
    guid = join(zone, character, position)
    refute_received {:progress, {:scripted_step, @worth_it}}

    through(zone, guid, position)

    assert_receive {:progress, {:scripted_step, @worth_it}}, 5_000
    assert eventually(fn -> gone?(zone, crystal_guid) end, 2_000)
    assert fragments(character.id) == 0

    # Gone: it does not count again.
    away(zone, guid, position)
    through(zone, guid, position)
    refute_receive {:progress, {:scripted_step, @worth_it}}, 300
  end

  test "a crystal still being removed is not credited again", %{zone: zone, character: character} do
    [%{entity: %{guid: crystal_guid}} | _] = crystals(zone)
    position = spawn_position(zone, crystal_guid)

    hold_removal(zone, crystal_guid)

    guid = join(zone, character, position)

    through(zone, guid, position)
    refute gone?(zone, crystal_guid), "the crystal went before the window could be crossed again"

    away(zone, guid, position)
    through(zone, guid, position)
    away(zone, guid, position)
    through(zone, guid, position)

    assert fragments(character.id) == 1,
           "one Loftite Crystal gave #{fragments(character.id)} Pure Loftite Fragments " <>
             "while it was being removed"

    assert progress(character.id) == [1, 1, 1]
  end
end
