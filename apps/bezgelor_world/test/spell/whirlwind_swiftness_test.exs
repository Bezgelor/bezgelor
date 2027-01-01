defmodule BezgelorWorld.Spell.WhirlwindSwiftnessTest do
  @moduledoc """
  Whirlwind's Swiftness (issue 2911, F58).

  The tooltip of every tier (texts 251682, 452850 to 452860) promises the Swiftness of Spell4 79695
  while it channels. 79695, "Warrior - Whirlwind - Swiftness", has one row: 210042, movement speed
  (property 100) times 1.25 on its caster for 3 s. No client row casts it. The channel is 2.5 s
  long, so the row's own time would outlast it (`Spell.DesignedLinks.while_channeling/1`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, except: [cast: 3]

  alias BezgelorData.Store
  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Spell.{Auras, Caster, EffectCoverage, PlayerProperties}
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000
  @moduletag :capture_log

  @pos {1_000.0, 10.0, 1_000.0}
  @whirlwind 19_778
  # Tier 0 to displayed Tier 8.
  @tiers [33_802, 48_295, 48_296, 48_297, 48_298, 48_299, 48_300, 48_301, 48_302]
  @tier_0 33_802
  @swiftness 79_695
  @speed 100
  @kinetic_energy 6
  # Another of the Warrior's abilities, and another channel (Blade Dance).
  @kick 58_591
  @blade_dance 33_009
  # ClientDash direction.
  @forward 1
  @cc_interrupt 0x101
  @caster_dead 0x39
  @force_removed 0x08

  describe "the client's data" do
    test "79695 is +25% movement speed on its caster, and no row casts it" do
      assert [%{id: 210_042, targetFlags: 1, dataBits00: @speed, durationTime: 3_000} = row] =
               Store.get_spell4_effects(@swiftness)

      assert <<1.25::float-32>> == <<row.dataBits02::32>>

      refute Enum.any?(
               Store.list(:spell4_effects),
               &(Map.get(&1, :effectType) == 0x1A and Map.get(&1, :dataBits00) == @swiftness)
             )
    end

    test "every tier of Whirlwind reaches it, and another channel does not" do
      for tier <- @tiers, do: assert(@swiftness in EffectCoverage.closure([tier]), "tier #{tier}")
      refute @swiftness in EffectCoverage.closure([@blade_dance])
    end
  end

  describe "the channel" do
    test "every tier puts it on once, as it starts, and takes it off with the last pulse" do
      for tier <- @tiers do
        timed = run(tier)
        assert on(timed) == [0], "Spell4 #{tier}"
        assert off(timed) == [2_500], "Spell4 #{tier}"
      end
    end

    test "another channel gives none" do
      timed = run(@blade_dance)
      assert Enum.any?(timed, &match?({_, {:spell_success, @blade_dance, _}}, &1))
      assert {on(timed), off(timed)} == {[], []}
    end

    test "a creature's cast gives none" do
      timed = run(@tier_0, nil, %{warrior() | type: :creature})
      assert {on(timed), off(timed)} == {[], []}
    end
  end

  describe "a channel cut short takes it off at once" do
    for {name, stop} <- [
          {"stopped by the player", quote(do: &Caster.stop(&1, &2, &3, &4))},
          {"interrupted by crowd control",
           quote(do: &__MODULE__.interrupt(&1, &2, &3, &4, @cc_interrupt))},
          {"ended by death", quote(do: &__MODULE__.interrupt(&1, &2, &3, &4, @caster_dead))},
          {"countered by the caster's own dash", quote(do: &__MODULE__.counter/4)},
          {"force-removed", quote(do: &__MODULE__.force_remove/4)},
          {"ended by another ability", quote(do: &__MODULE__.press/4)}
        ] do
      test name do
        timed = run(@tier_0, {700, unquote(stop)})
        assert on(timed) == [0]
        assert off(timed) == [700]
      end

      test "#{name}, before the Swiftness has landed: it never lands" do
        timed = run(@tier_0, {:launched, unquote(stop)})
        assert on(timed) == []
      end
    end

    test "its target gone from the world" do
      timed = run(@tier_0, {700, &__MODULE__.lose_target/4})
      assert on(timed) == [0]
      # The next pulse finds the target gone.
      assert off(timed) == [1_000]
    end

    test "stopping another cast leaves it on" do
      timed = run(@tier_0, {700, &__MODULE__.stop_unknown/4})
      assert off(timed) == [2_500]
    end
  end

  describe "in a zone" do
    test "the Warrior moves 25% faster while channeling, walking included, and not after" do
      {zone, player} = zone_warrior()
      base = speed(zone, player)
      CombatCase.cast(zone, player, @whirlwind)
      eventually(fn -> swift?(zone, player) end, 1_000, "no Swiftness while channeling")
      assert_in_delta speed(zone, player), base * 1.25, 0.000_1

      {x, y, z} = @pos
      for step <- 1..5, do: move(zone, player, {x + step, y, z})
      assert channeling(zone, player), "walking ended the channel"
      assert_in_delta speed(zone, player), base * 1.25, 0.000_1

      eventually(fn -> channeling(zone, player) == nil end)
      refute swift?(zone, player)
      assert speed(zone, player) == base
    end

    for how <- [:stop, :dash, :kick] do
      test "a channel ended by #{how} ends it at once" do
        {zone, player} = zone_warrior()
        base = speed(zone, player)
        CombatCase.cast(zone, player, @whirlwind)
        eventually(fn -> swift?(zone, player) end, 1_000, "no Swiftness while channeling")

        case unquote(how) do
          :stop -> Instance.stop_cast(zone, player, channeling(zone, player))
          :dash -> Instance.mobility(zone, player, {:dash, @forward})
          :kick -> CombatCase.cast(zone, player, {:spell4, @kick}, 0, 2)
        end

        # The channel had about 2 s to go, the row's own time more.
        eventually(fn -> channeling(zone, player) == nil end, 1_000, "the channel went on")
        refute swift?(zone, player)
        assert speed(zone, player) == base
      end
    end
  end

  def interrupt(caster, _channel, unit, now, result),
    do: Caster.interrupt(caster, result, unit, now)

  def counter(caster, _channel, unit, now),
    do: Caster.counter_own(caster, @force_removed, unit, now)

  def force_remove(caster, _channel, unit, _now) do
    {caster, actions, _stopped} =
      Caster.interrupt_matching(caster, &(&1.id in @tiers), @force_removed, unit.guid)

    {caster, actions}
  end

  def press(caster, _channel, unit, now),
    do: Caster.cast(caster, %{spell4_id: @kick}, unit, now, world())

  def stop_unknown(caster, channel, unit, now),
    do: Caster.stop(caster, channel + 1_000_000, unit, now)

  # The unit the channel was aimed at is no longer known to the world.
  def lose_target(caster, channel, _unit, _now),
    do: {put_in(caster.pending[channel].target_id, 0x4000_0001), []}

  defp on(timed),
    do: for({t, {:apply_aura, _, %{spell4_id: @swiftness}}} <- timed, do: t)

  defp off(timed),
    do: for({t, {:remove_auras, _, {:spell4, @swiftness}, _, _}} <- timed, do: t)

  defp zone_warrior do
    {zone, _world} = start_zone()
    id = 5_800_000 + System.unique_integer([:positive])
    player = enter_player(zone, id, class: 1, level: 50, position: @pos, health: 100_000)
    Instance.change_vital(zone, player, @kinetic_energy, 1_000)
    {zone, player}
  end

  defp info(zone, player), do: zone_state(zone).player_info[player]

  # (a player who has had no aura yet has no `:auras`)
  defp swift?(zone, player),
    do: @swiftness in Auras.spell_ids(Map.get(info(zone, player), :auras, %{}))

  defp speed(zone, player),
    do: zone |> info(player) |> PlayerResources.effective_properties() |> Map.get(@speed, 1.0)

  # The cast id of the running Whirlwind, or nil.
  defp channeling(zone, player) do
    Enum.find_value(info(zone, player).caster.pending, fn {id, cast} ->
      if cast.spell4.base_spell_id == @whirlwind, do: id
    end)
  end

  defp warrior do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 100_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, 50),
      alive?: true,
      class: 1,
      vitals: %{@kinetic_energy => 1_000.0},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp world do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn low, _high -> low end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # The channel and everything it schedules, in time order: [{time, action}]. `stop` is `{at, fun}`:
  # what happens to the caster at `at` ms, or (`:launched`) right after the first pulse, before
  # anything the press or that pulse cast has executed.
  defp run(spell4_id, stop \\ nil, unit \\ warrior()) do
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id}, unit, 0)
    # (the press has cast the Swiftness too, which waits beside the channel)
    [channel] = for {id, %{spell4: %{id: ^spell4_id}}} <- caster.pending, do: id

    {caster, queue} =
      case stop do
        {:launched, fun} ->
          {caster, pulse} = Caster.execute(caster, channel, unit, 0, world())
          {caster, ended} = fun.(caster, channel, unit, 0)
          {caster, actions ++ pulse ++ ended}

        {at, fun} ->
          {caster, actions ++ [{:stop, at, fun, channel}]}

        nil ->
          {caster, actions}
      end

    drain(caster, unit, queue |> Enum.map(&{0, &1}) |> sort(), [], world())
  end

  defp drain(_caster, _unit, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, unit, [{t, action} | rest], done, world) do
    at = due({t, action})

    {caster, more} =
      case action do
        {:schedule, _delay, id} -> Caster.execute(caster, id, unit, at, world)
        {:delayed_cast, _delay, request} -> Caster.cast(caster, request, unit, at)
        {:impact, _delay, _target, landed, _blocked} -> {caster, landed}
        {:stop, _at, fun, channel} -> fun.(caster, channel, unit, at)
        _ -> {caster, []}
      end

    drain(caster, unit, sort(rest ++ Enum.map(more, &{at, &1})), [{at, action} | done], world)
  end

  defp sort(queue), do: Enum.sort_by(queue, &due/1)

  defp due({t, {:schedule, delay, _id}}), do: t + delay
  defp due({t, {:delayed_cast, delay, _request}}), do: t + delay
  defp due({t, {:impact, delay, _target, _landed, _blocked}}), do: t + delay
  defp due({_t, {:stop, at, _fun, _channel}}), do: at
  defp due({t, _action}), do: t
end
