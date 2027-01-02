defmodule BezgelorWorld.Zone.CreatureViewStateTest do
  @moduledoc """
  `Creatures.view_state/1` keeps only what a connection's view reads (#2551). A key it left out would fail
  without a crash: the creature would show without its pose, its tag, its door state, its movement. Each
  case sets one key that a creature only gets in play, checks that the key changes what the view sends
  (otherwise the case proves nothing), and requires the view state to send the same.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, EntityId, Spline}
  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.Zone.Creatures

  @viewer EntityId.player(4_242)

  defp base do
    %{
      entity: %Entity{
        guid: 9_001,
        type: :creature,
        name: "Test",
        creature_id: 1,
        position: {10.0, 0.0, 10.0},
        rotation: {0.0, 0.0, 0.0},
        level: 10,
        health: 500,
        max_health: 500
      },
      template: %{id: 1, display_info: 0, max_health: 500, level: 10},
      ai: AI.new({10.0, 0.0, 10.0}, wander_enabled: false),
      spawn_def: %{entity_type: 0}
    }
  end

  defp spline do
    nodes = for x <- [-10.0, 0.0, 30.0, 60.0, 70.0], do: %{position: {x, 0.0, 0.0}, delay: 0.0}
    {:ok, spline} = Spline.new(2903, nodes, 0, 2, 3.0)
    spline
  end

  defp spline_patrol(creature) do
    ai = AI.new({0.0, 0.0, 0.0}, patrol_spline: spline(), patrol_spline_elapsed: 5_000)
    {:start_spline_patrol, ai, _position} = AI.tick(ai, %{})
    %{creature | ai: ai}
  end

  # As a script's `{:move_path, ...}` leaves it (`Zone.CreatureCombat.script_path/4`).
  defp on_its_way do
    now = System.monotonic_time(:millisecond)
    points = [{10.0, 0.0, 10.0}, {310.0, 0.0, 10.0}, {310.0, 0.0, 310.0}]
    ends = %{from: hd(points), to: List.last(points), aim: List.last(points)}
    Map.merge(ends, %{points: points, mode: 0, started_at: now - 1_000, arrives_at: now + 59_000})
  end

  defp put_spawn(creature, key, value), do: put_in(creature, [:spawn_def, key], value)

  # {name, the creature without the key, the creature with it}
  defp cases do
    plain = base()
    standing = put_spawn(plain, :stat_overrides, [%{stat_id: 12, value: 3}])
    captive = put_in(plain, [:entity, Access.key(:creature_id)], 52_906)
    vehicle = plain |> put_spawn(:entity_type, 9) |> put_spawn(:unit_vehicle_id, 288)

    [
      {"tag", plain, Map.put(plain, :tag, {EntityId.player(7), 0})},
      # (A display the client has: the packets send any other as none.)
      {"node_display", plain, Map.put(plain, :node_display, 25_001)},
      {"scurried", standing, Map.put(standing, :scurried, true)},
      {"pose", plain, Map.put(plain, :pose, {8, 0})},
      {"held_stand", plain, Map.put(plain, :held_stand, {3, 5_122})},
      {"mimic", plain, Map.put(plain, :mimic, %{race: 1, sex: 1, item_visuals: [], bones: [0.5]})},
      {"still", plain, Map.put(plain, :still, true)},
      # (a captive of the Globellum once freed, `BezgelorProtocol.StandingSpells`)
      {"thawed", captive, Map.put(captive, :thawed, true)},
      {"door_open", plain, Map.put(plain, :door_open, true)},
      {"platform", plain, Map.put(plain, :platform, %{spline: spline(), started: System.monotonic_time(:millisecond)})},
      {"passengers", vehicle,
       Map.put(vehicle, :passengers, [%{seat_type: 0, seat_position: 0, unit_id: EntityId.player(7)}])},
      {"creature_row", plain, Map.put(plain, :creature_row, %{flags: 0x1000, creature2ArcheTypeId: 0})},
      # (A spawn's pet owner is written for a pet's entity type only, 24.)
      {"spawn_def pet owner", put_spawn(plain, :entity_type, 24),
       plain |> put_spawn(:entity_type, 24) |> put_spawn(:pet, %{owner: EntityId.player(7), level: 3})},
      {"spawn_def birth", plain, put_spawn(plain, :birth, true)},
      # One that walks on a prop (`Zone.CreatureWander`).
      {"spawn_def raised", plain,
       put_spawn(plain, :raised, [{10.0, 0.0, 10.0}, {14.0, 0.0, 10.0}])},
      {"spawn_def swims", plain, put_spawn(plain, :swims, true)},
      # A fish swims at its home, however little water the map has there.
      {"spawn_position", put_spawn(plain, :swims, -500.0),
       plain |> put_spawn(:swims, -500.0) |> Map.put(:spawn_position, plain.entity.position)},
      # What an aura has it wear (a DisguiseOutfit): the squirg helm's outfit, a rifle in the hand (34374), and a unit made so.
      {"an aura's outfit", plain, Map.put(plain, :auras, %{1 => %{outfit_info: 9_486, weapon_display: 0, applied_at: 0}})},
      {"an aura's weapon", plain, Map.put(plain, :auras, %{1 => %{outfit_info: 0, weapon_display: 149, applied_at: 0}})},
      {"spawn_def wears", plain, put_spawn(plain, :wears, 9_486)},
      # (`:keep_scale`: a ball of snow the player's casts have made larger)
      {"spawn_def scale", plain, put_spawn(plain, :scale, 1.5625)},
      {"spawn_def interrupt_armor_max", plain, put_spawn(plain, :interrupt_armor_max, 3)},
      {"a patrol spline", plain, spline_patrol(plain)},
      {"move", plain, Map.put(plain, :move, on_its_way())},
      # (A corpse is sent without its rest pose: the case shows that the AI's state goes along.)
      {"a corpse", Map.put(plain, :pose, {8, 0}),
       %{Map.put(plain, :pose, {8, 0}) | ai: %{plain.ai | state: :dead}}}
    ] ++
      if Code.ensure_loaded?(BezgelorWorld.Zone.OreWurms),
        do: [{"burrowed_display", plain, Map.put(plain, :burrowed_display, 25_001)}],
        else: []
  end

  # The packets carry the entity clock (`BezgelorCore.EntityClock`, milliseconds): all within one.
  defp same_millisecond(fun, tries \\ 50) do
    before = BezgelorCore.EntityClock.now()
    result = fun.()

    if BezgelorCore.EntityClock.now() == before or tries == 0,
      do: result,
      else: same_millisecond(fun, tries - 1)
  end

  test "each key a creature gets in play changes its packets, and its view state sends the same" do
    failures =
      for {name, without, with} <- cases(),
          problem =
            (
              {before, full, slim} =
                same_millisecond(fn ->
                  {CreatureView.packets_for(without), CreatureView.packets_for(with),
                   CreatureView.packets_for(Creatures.view_state(with))}
                end)

              cond do
                full == before -> "the key does not change the packets, so the case proves nothing"
                slim != full -> "the view state sends other packets than the creature"
                true -> nil
              end
            ),
          problem != nil,
          do: "#{name}: #{problem}"

    assert failures == []
  end

  test "a route goes to a player without its points, however many it has" do
    nodes = for i <- 1..800, do: %{position: {i * 5.0, 0.0, rem(i, 7) * 1.0}, delay: 0.0}
    {:ok, route} = Spline.new(2903, nodes, 1, 2, 3.0)
    creature = spline_patrol(base())
    view = Creatures.view_state(%{creature | ai: %{creature.ai | patrol_spline: route}})

    assert view.ai.patrol_spline.spline_id == 2903
    assert :erts_debug.flat_size(view.ai.patrol_spline) < 100
  end

  test "a unit kept for one player stays kept from the others through its view state" do
    owned = put_spawn(base(), :only_for, EntityId.player(7))

    refute CreatureView.shown_to?(owned, @viewer)
    refute CreatureView.shown_to?(Creatures.view_state(owned), @viewer)
    assert CreatureView.shown_to?(Creatures.view_state(owned), EntityId.player(7))
    assert CreatureView.shown_to?(Creatures.view_state(base()), @viewer)
  end
end
