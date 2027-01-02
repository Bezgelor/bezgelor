defmodule BezgelorWorld.Shiphand.OptionalStepsTest do
  @moduledoc """
  Steps of two shiphands, done the way a player does them and not by advancing the count: Deep Space Exploration's
  Terramaws (2108) with the spell on the tracker and The Gauntlet's Golden Skulls (1957) by touch; and Deep Space
  Exploration's crew (1847), every one of whom can be used.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorData.{Instances, Paths, PublicEvents}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.Scripts.{DeepSpaceExploration, TheGauntlet}
  alias BezgelorWorld.Zone.Instance

  @coolant 48_039
  @terramaw 50_024
  @skull 49_375

  defp everywhere(zone, creature_id),
    do: creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)

  defp use_on(zone, player, spell, %{entity: %{guid: unit, position: at}}) do
    move(zone, player, at)

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: spell,
      target_id: unit,
      client_cast_id: 7,
      ground_position: at,
      confirm_cast: true
    })
  end

  # The shortcut of `spell` for `objective`, among the shortcuts the player is sent.
  defp await_shortcut(spell, objective) do
    r = PacketReader.new(await_packet(:server_quest_spell_shortcut, 5_000))
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source_id, _} = PacketReader.read_uint32(r)

    if {spell4_id, reason, source_id} == {spell, 3, objective},
      do: :ok,
      else: await_shortcut(spell, objective)
  end

  defp counted?(zone, event, objective, n, timeout \\ 10_000),
    do: eventually(fn -> match?(%{count: ^n}, objective(zone, event, objective)) end, timeout)

  test "Deep Space Exploration: the Coolant Missile is on the tracker, and a cast on a Terramaw counts it" do
    zone = shiphand_zone(DeepSpaceExploration, DeepSpaceExploration.Event, 447)
    player = enter_sturdy(zone, connection(), position: wl(38_906), id: 7_703)
    await_status(zone, 447, 2108, :active, 5_000)
    assert :ok = await_shortcut(@coolant, 2108)
    advance(zone, 447, 1843)
    await_status(zone, 447, 1844, :active)
    advance(zone, 447, 1844)
    assert eventually(fn -> count_of(zone, @terramaw) == 2 end, 10_000)

    use_on(zone, player, @coolant, hd(everywhere(zone, @terramaw)))

    assert counted?(zone, 447, 2108, 1),
           "no Terramaw frozen: #{inspect(objective(zone, 447, 2108))}"
  end

  test "The Gauntlet: a Golden Skull is collected by touching it, once, and it is gone" do
    # (the skulls stand from the start, so they come with the instance of the mission's own world)
    zone =
      start_zone(
        world_id: 2183,
        instance_id: 896_000 + System.unique_integer([:positive]),
        instance: %{kind: :expedition, owner: nil, difficulty: 0, defeated: []},
        scripts: [
          {:map, :all, TheGauntlet, nil},
          {:public_event, [446], TheGauntlet.Event, nil}
        ]
      )

    player = enter_sturdy(zone, connection(), position: wl(38_838), id: 7_704)
    await_status(zone, 446, 1957, :active, 5_000)
    assert eventually(fn -> count_of(zone, @skull) == 10 end, 10_000)
    [%{entity: %{guid: skull, position: {x, y, z} = at}} | _] = everywhere(zone, @skull)

    # 4 m above it is no touch.
    move(zone, player, {x, y + 4.0, z})
    _ = Instance.info(zone)
    assert %{count: 0} = objective(zone, 446, 1957)

    move(zone, player, at)
    assert counted?(zone, 446, 1957, 1), "the skull was not collected"

    refute skull in for(
             c <- everywhere(zone, @skull),
             not Map.get(c, :despawned, false),
             do: c.entity.guid
           )

    # Over the same spot once more: nothing is left to take.
    move(zone, player, {x, y + 4.0, z})
    move(zone, player, at)
    _ = Instance.info(zone)
    assert %{count: 1} = objective(zone, 446, 1957)
  end

  test "Deep Space Exploration: each Terramaw counts once, and the step is won with those that stand there" do
    defn = Definitions.get(447)
    ability = Map.get(defn.abilities, 2108)
    assert ability, "the Terramaws (2108) are counted by no spell"

    template = PublicEvents.template(447)
    needed = defn.counts[2108] || Enum.find(template.objectives, &(&1.id == 2108)).count
    placed = Enum.count(spawns(), &(&1.creature_id in ability.creatures))
    assert placed >= needed, "2108 needs #{needed} Terramaws, #{placed} stand there"

    {e, _} = PublicEvent.new(template, defn, 0)
    member = %{guid: 1, character_id: 1, name: "T", class: 1, path: 0, level: 45}
    {e, _} = PublicEvent.join(e, member, 0)
    {e, _} = PublicEvent.activate(e, 2108, 0)

    cast = fn e, unit ->
      units = [{unit, @terramaw}]
      elem(PublicEvent.ability_cast(e, 1, ability.spell4_id, [@terramaw], 10, units), 0)
    end

    twice = e |> cast.(100) |> cast.(100)
    assert twice.objectives[2108].count == 1, "one Terramaw counted twice"

    done = Enum.reduce(1..needed, e, &cast.(&2, 100 + &1))
    assert done.objectives[2108].status == :succeeded
  end

  # The crew of the Galactic Observer. Engineer Clamp (48997) has nothing to use, so he is not one of them; eight are
  # needed, and one more stands there in case one cannot be reached.
  test "Deep Space Exploration: every one of the crew can be used, and there is one to spare" do
    crew = Enum.find(PublicEvents.template(447).objectives, &(&1.id == 1847))
    ids = Paths.target_group_creatures(crew.object_id)
    needed = Definitions.get(447).counts[1847] || crew.count
    there = Enum.filter(spawns(), &(&1.phase == 6 and &1.creature_id in ids))

    useless = for s <- there, ObjectiveRules.offers_nothing?(s.creature_id, []), do: s.creature_id
    assert useless == [], "of the crew these have nothing to use: #{inspect(useless)}"

    assert length(there) > needed,
           "#{length(there)} of the crew stand there, 1847 needs #{needed}"
  end

  defp spawns, do: 2188 |> Instances.for_world() |> Instances.spawns(:normal)
end
