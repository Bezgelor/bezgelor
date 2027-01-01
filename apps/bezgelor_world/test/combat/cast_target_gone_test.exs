defmodule BezgelorWorld.Combat.CastTargetGoneTest do
  @moduledoc """
  A creature's cast at a player or a player's pet finishes where it was aimed when that unit is gone
  (docs/design/designed-values.md, Combat: creatures), while the creature still fights someone else. A cast at any
  other unit ends with that unit.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @moduletag :capture_log

  @pos {1000.0, 10.0, 1000.0}
  @bruiserbot 27_082
  # Phase Blast: a channel of 20 s, a pulse every 0.5 s from 2.5 s on, in a circle of 4 m where its target stood.
  @phase_blast 36_864
  # Shattering Shockwave: a line of 85 m ahead of its caster, in nine phases, the first after 1.5 s and the last after
  # 2.7 s.
  @shockwave 47_271
  @health 100_000_000

  setup do
    {zone, world_id} = start_zone()
    aimed_at = enter(zone, 1, 2, @pos)
    other = enter(zone, 2, 1, ahead(@pos, 0.0, -1.0))
    foe = foe(zone, world_id)
    fight(zone, foe, aimed_at, 100_000)
    watch(foe)
    %{zone: zone, world_id: world_id, aimed_at: aimed_at, other: other, foe: foe}
  end

  test "a player leaves the zone: the pulses still to come strike who stands there", ctx do
    %{zone: zone, aimed_at: aimed_at, other: other, foe: foe} = ctx
    fight(zone, foe, other, 10)
    creature_cast(zone, foe, @phase_blast, aimed_at)
    assert aimed_at in pulse()

    leave(zone, aimed_at)
    before = player(zone, other).health
    for _ <- 1..3, do: assert(pulse() == [other])
    eventually(fn -> player(zone, other).health < before end, 3_000, "the pulses do no damage")
  end

  test "a player leaves the zone while the bar runs: the cast goes off, and its script hears that it did",
       ctx do
    %{zone: zone, aimed_at: aimed_at, other: other, foe: foe} = ctx
    fight(zone, foe, other, 10)
    creature_cast(zone, foe, @shockwave, aimed_at)
    leave(zone, aimed_at)

    assert_receive {:creature_spell, @shockwave, [^other]}, 5_000
    assert_receive {:creature_cast_completed, @shockwave, [^other]}, 5_000
  end

  test "a cast that turns after its target ends with it", ctx do
    %{zone: zone, aimed_at: aimed_at, other: other, foe: foe} = ctx
    fight(zone, foe, other, 10)
    creature_cast(zone, foe, @shockwave, aimed_at, @pos, %{track: true})
    eventually(fn -> pending(zone_state(zone), foe) != [] end)
    leave(zone, aimed_at)

    eventually(fn -> pending(zone_state(zone), foe) == [] end, 3_000, "the cast goes on")
    refute_received {:creature_spell, @shockwave, _}
  end

  for how <- [:killed, :dismissed] do
    test "the Engineer's bot whose Blitz holds it is #{how}: the pulses still to come strike who stands there",
         ctx do
      %{zone: zone, aimed_at: engineer, other: other, foe: foe} = ctx
      fight(zone, foe, other, 10)
      bot = summon(zone, engineer)
      Instance.set_target(zone, engineer, foe)
      # (past the summon's 1 s cooldown the button is Blitz)
      Process.sleep(1_200)
      cast(zone, engineer, @bruiserbot, foe, 2)

      eventually(
        fn -> creature(zone, foe).ai.target_guid == bot end,
        5_000,
        "the bot does not hold the creature"
      )

      at = creature(zone, bot).entity.position
      move(zone, other, at)
      creature_cast(zone, foe, @phase_blast, bot, at)
      assert other in pulse()

      take_away(unquote(how), zone, engineer, bot, foe)
      assert creature(zone, bot) == nil
      flush()
      for _ <- 1..3, do: assert(other in pulse())
    end
  end

  test "a creature it casts at is taken away: the cast ends, and nobody else is struck", ctx do
    %{zone: {world, instance} = zone, world_id: world_id, other: other, foe: foe} = ctx
    fight(zone, foe, other, 10)
    unit = spawn_creature(world_id, ahead(@pos, 0.0, -2.0), level: 50, health: 1_000_000)
    creature_cast(zone, foe, @phase_blast, unit)
    assert other in pulse()

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      %{state | zone_creatures: Creatures.remove(state.zone_creatures, unit)}
    end)

    flush()
    eventually(fn -> pending(zone_state(zone), foe) == [] end, 3_000, "the cast goes on")
    refute_received {:creature_spell, @phase_blast, _}
  end

  test "the cast goes on only while the creature still fights someone who is there", ctx do
    %{zone: zone, aimed_at: aimed_at, other: other, foe: foe} = ctx
    creature_cast(zone, foe, @shockwave, aimed_at)

    [id] =
      eventually(fn ->
        match?([_], pending(zone_state(zone), foe)) && pending(zone_state(zone), foe)
      end)

    # The zone as it is with that player gone, before the creature's next turn.
    state = zone_state(zone)

    gone = %{
      state
      | player_info: Map.delete(state.player_info, aimed_at),
        entities: Map.delete(state.entities, aimed_at)
    }

    struck = fn state, threat, ai_state ->
      creatures =
        put_in(state.zone_creatures.creatures[foe].ai.threat_table, threat).zone_creatures

      creatures = put_in(creatures.creatures[foe].ai.state, ai_state)
      world = Instance.spell_world(%{state | zone_creatures: creatures})
      now = System.monotonic_time(:millisecond)
      {_, actions} = Caster.execute(state.creature_casters[foe], id, world.unit.(foe), now, world)
      for {:spell_success, @shockwave, hit} <- actions, do: hit
    end

    both = %{aimed_at => 100, other => 10}
    assert struck.(gone, both, :combat) == [[other]]
    # Its fight was with that player alone, or is over, or the other one is dead.
    assert struck.(gone, %{aimed_at => 100}, :combat) == []
    assert struck.(gone, both, :idle) == []
    assert struck.(gone, both, :evade) == []
    assert struck.(put_in(gone.entities[other].health, 0), both, :combat) == []
  end

  # With @health, so that nothing here kills them; an entry sets it from the class, level and gear.
  defp enter(zone, id, class, position) do
    guid =
      enter_player(zone, id, class: class, position: position, level: 50, report: false)

    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @health, max_health: @health})
    guid
  end

  # 15 m in front of the players and looking at them: it stands, swings at nobody, and has the difficulty that Phase
  # Blast's damage rows ask for.
  defp foe(zone, world_id) do
    at = ahead(@pos, 0.0, 15.0)
    guid = spawn_creature(world_id, at, level: 50, health: 1_000_000_000)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> put_in([:entity, Access.key(:rotation)], {Telegraph.angle_to(at, @pos), 0.0, 0.0})
        |> Map.merge(%{
          script_flags: %{difficulty: 0},
          auto_attack: false,
          casting_until: System.monotonic_time(:millisecond) + 60_000
        })
      end)

    guid
  end

  defp fight(zone, foe, player, threat),
    do: {:ok, :damaged, _} = Instance.damage_creature(zone, foe, player, threat)

  defp creature_cast(zone, foe, spell, target, at \\ @pos, extra \\ %{}) do
    request = %{spell4_id: spell, target_id: target, target_position: at, user_initiated: false}
    send(pid(zone), {:creature_delayed_cast, foe, Map.merge(request, extra)})
  end

  defp summon(zone, engineer) do
    cast(zone, engineer, @bruiserbot, engineer)

    eventually(fn ->
      case Map.keys(zone_state(zone).player_info[engineer][:pets] || %{}) do
        [bot] -> bot
        _ -> nil
      end
    end)
  end

  defp take_away(:killed, zone, _engineer, bot, foe),
    do: {:ok, :killed, _} = Instance.damage_creature(zone, bot, foe, 2 * @health)

  # (The pet bar's Dismiss.)
  defp take_away(:dismissed, zone, engineer, _bot, _foe),
    do: Instance.pet_order(zone, engineer, {:command, 2})

  # What the zone told before the leaving was answered is of the time before it.
  defp leave(zone, player) do
    Instance.leave(zone, player)
    flush()
  end

  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp pending(state, guid) do
    case state.creature_casters[guid] do
      %{pending: pending} -> Map.keys(pending)
      nil -> []
    end
  end

  # Whom the next pulse of Phase Blast takes.
  defp pulse do
    assert_receive {:creature_spell, @phase_blast, hit}, 5_000
    hit
  end

  defp flush do
    receive do
      {:creature_spell, _, _} -> flush()
    after
      0 -> :ok
    end
  end

  # `foe`'s executions and completed casts come to the test, as its scripts hear them.
  defp watch(foe) do
    name = {__MODULE__, foe, self()}

    events =
      for event <- [:creature_spell, :creature_cast_completed], do: [:bezgelor, :script, event]

    :ok = :telemetry.attach_many(name, events, &__MODULE__.told/4, {self(), foe})
    on_exit(fn -> :telemetry.detach(name) end)
  end

  def told([_, _, event], _, %{caster: foe} = told, {test, foe}),
    do: send(test, {event, told.spell4_id, told.hit})

  def told(_event, _measurements, _metadata, _config), do: :ok
end
