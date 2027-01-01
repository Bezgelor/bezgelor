defmodule BezgelorWorld.Scripts.PellWaterTotemsTest do
  @moduledoc """
  "Pell Water Totem Event" (public event 442, Ellevar; GitHub #371) had no definition, and no scanbot could scan the
  Primal Water Springs the water for its eight totems comes from.

  A Scientist scans a spring, whoever comes to the ball of water gets Primal Water Infusion, and its bar's throw at a
  totem counts that totem once (`BezgelorWorld.Scripts.PellWaterTotems`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [await_status: 5, event: 2, move: 3, objective: 3]

  alias BezgelorData.Store
  alias BezgelorWorld.Path.{LoreScans, MemoryStore, Scientist}
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.PellWaterTotems

  @olyssia 22
  @event 442
  @totems 1729
  @scientist 2
  @soldier 0

  @spring 47_623
  # creature_spawns.json, world 22: the spring nearest to the totems.
  @spring_at {-2940.695, -822.4626, -3574.102}
  # The middle of the eight.
  @totems_at {-3055.3, -814.7, -3419.6}
  # The FloatingSpellBar, which an ActionBarSet aura shows.
  @bar_slot 7

  defp zone do
    start_zone(
      world_id: @olyssia,
      instance_id: 860_000 + System.unique_integer([:positive]),
      public_events: [Definitions.get(@event)],
      scripts: [
        {:creature, [@spring], PellWaterTotems.Spring, nil},
        {:creature, [PellWaterTotems.ball()], PellWaterTotems.Ball, nil},
        {:spell, [PellWaterTotems.throw_spell()], PellWaterTotems.Throw, nil},
        {:public_event, [@event], PellWaterTotems.Event, nil}
      ]
    )
  end

  defp player(zone, position, path) do
    id = 9_442_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        health: 10_000,
        character: [level: 12, active_path: path, world_zone_id: 393]
      )

    # (The Stormseekers of the village beside the totems attack.)
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp beside({x, y, z}, metres), do: {x + metres, y, z}

  defp totems(zone), do: creatures_of(zone, PellWaterTotems.totem(), @totems_at, 60.0)

  defp infused?({world, instance}, guid) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))

    Enum.any?(get_in(state.player_info, [guid, :auras]) || %{}, fn {_, aura} ->
      aura.spell4_id == PellWaterTotems.infusion()
    end)
  end

  # The infusion, as the ball gives it.
  defp infuse(zone, guid) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: PellWaterTotems.infusion(),
      target_id: guid,
      user_initiated: false
    })

    assert eventually(fn -> infused?(zone, guid) end, 5_000)
  end

  # A press of the infusion's one button with `target` selected.
  defp throw_at(zone, guid, target) do
    Instance.bar_button(zone, guid, %{
      set: @bar_slot,
      index: 0,
      target: target,
      position: nil,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # (pressed again while the global cooldown of the throw before it runs)
  defp throw_until(zone, guid, target, done?),
    do:
      assert(
        eventually(
          fn ->
            throw_at(zone, guid, target)
            done?.()
          end,
          10_000
        )
      )

  defp count(zone), do: objective(zone, @event, @totems).count

  test "the scan of a spring brings water, and who comes to it can throw it" do
    zone = zone()
    scientist = player(zone, beside(@spring_at, 2.0), @scientist)
    friend = player(zone, beside(@spring_at, 12.0), @soldier)
    await_status(zone, @event, @totems, :active, 20_000)

    [spring] =
      eventually(
        fn -> with [] <- creatures_of(zone, @spring, @spring_at, 2.0), do: nil end,
        10_000
      )

    Instance.path_mission(zone, scientist, {:request_scanbot, 1})
    Instance.set_target(zone, scientist, spring.entity.guid)
    presser = hold_scan(zone, scientist)
    ball = fn -> creatures_of(zone, PellWaterTotems.ball(), @spring_at, 2.0) != [] end
    assert eventually(ball, 30_000), "the scan brought no water"
    release_scan(presser)

    assert eventually(fn -> infused?(zone, scientist) end, 5_000)
    refute infused?(zone, friend)
    move(zone, friend, beside(@spring_at, 2.0))
    assert eventually(fn -> infused?(zone, friend) end, 5_000)

    # The friend, no Scientist, carries the water to a totem.
    [totem | _] = totems(zone)
    move(zone, friend, beside(totem.entity.position, 5.0))
    throw_until(zone, friend, totem.entity.guid, fn -> count(zone) == 1 end)
    refute infused?(zone, friend)
    assert infused?(zone, scientist)

    # A throw at somebody else uses the water up too.
    move(zone, scientist, beside(@spring_at, 20.0))
    move(zone, friend, beside(@spring_at, 25.0))
    throw_until(zone, scientist, friend, fn -> not infused?(zone, scientist) end)
    assert count(zone) == 1
    assert script_errors(zone) == []
  end

  test "each totem counts once, a second throw at it keeps the water, and the eighth wins" do
    zone = zone()
    thrower = player(zone, @totems_at, @soldier)
    await_status(zone, @event, @totems, :active, 20_000)
    assert [first | others] = totems(zone)
    assert length(others) == 7

    infuse(zone, thrower)
    move(zone, thrower, beside(first.entity.position, 5.0))
    throw_until(zone, thrower, first.entity.guid, fn -> count(zone) == 1 end)
    # The step's marker goes from a totem that has its water.
    assert_action(zone, {:packet, _, %{object_id: @totems, operation: 3}})

    infuse(zone, thrower)
    collect_packets(200)
    # (longer than the global cooldown, so at least one of the throws goes off)
    for _ <- 1..8 do
      throw_at(zone, thrower, first.entity.guid)
      Process.sleep(300)
    end

    await_spell_start(PellWaterTotems.throw_spell())
    assert count(zone) == 1
    assert infused?(zone, thrower)

    for {totem, n} <- Enum.with_index(others, 2) do
      unless infused?(zone, thrower), do: infuse(zone, thrower)
      move(zone, thrower, beside(totem.entity.position, 5.0))
      throw_until(zone, thrower, totem.entity.guid, fn -> count(zone) == n end)
    end

    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 5_000)
    assert script_errors(zone) == []
  end

  test "the client's rows: the spring's scan, the bar with the throw, the place of the event" do
    assert %{creature_info: 654, repeatable: true} = LoreScans.target(@olyssia, @spring)
    # "Creates Primal Water Ball"
    assert Scientist.info_buff(654) == 46_099
    assert Store.action_bar_shortcut(430, 0) == {6, PellWaterTotems.throw_spell()}

    definition = Definitions.get(@event)
    {x, _, z} = definition.anchor

    near =
      for {sx, _, sz} <- captured(@spring),
          :math.sqrt((sx - x) ** 2 + (sz - z) ** 2) < definition.radius,
          do: {sx, sz}

    assert length(near) == 3
    assert length(captured(PellWaterTotems.totem())) == 8
  end

  defp captured(creature_id) do
    {:ok, world} = Store.get_creature_spawns(@olyssia)

    for %{creature_id: ^creature_id, position: at} <- world.creature_spawns, do: point(at)
  end

  defp point([x, y, z]), do: {x, y, z}
  defp point({_, _, _} = at), do: at
end
