defmodule BezgelorWorld.Zone.PetTargetsTest do
  @moduledoc """
  What a class pet attacks (`BezgelorWorld.Zone.Pets`): only a unit its owner's own spells could
  hurt (`BezgelorWorld.Spell.Caster.damageable?/2`), the owner's rule C4 (designed: "bots attack
  only what the player could attack"). Reports 1711 (the Artillerybot fires at the Exile Supply
  Crates of Scattered Supplies when the player clicks one) and 1510 (Engineer bots attack the
  Transmat Terminal the player clicks); also 1328 and 1491 (the bot attacks friendly targets and
  objects that can be used). The units below are client rows of the captured spawns:
  CollectableUnit (entity type 8) Exile Supply Crate 12919, BindPoint (19) Transmat Terminal
  31058, MailBox (12) Exile Mailbox 10956, Simple (10) "Hostile Invisible Unit for Fields" 16623.
  The player's spells can hurt none of them (`Spell.Unit.attackable?/1`).
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.Entity
  alias BezgelorWorld.Zone.{Creatures, Pets}

  @owner 0x2000_0001
  # Artillerybot (Exile).
  @artillerybot_summon 42814
  @artillerybot 59846
  @swarm_summon 55674
  @phantom 52772

  # Stances (`Zone.Pets`): Assist 1, Stay 2, Passive 4, Defensive 8, Aggressive 16.
  @attacking_stances [1, 2, 8, 16]

  defp state do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    state = %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }

    spec = %{effect: %{dataBits00: @artillerybot, durationTime: 0}, spell4_id: @artillerybot_summon, cast_root: 1}
    Pets.summon(state, @owner, spec)
  end

  defp pets(state), do: state.player_info[@owner].pets

  # A unit 4 m in front of the owner, the owner's target. With no faction1 the unit takes its
  # Creature2 faction, as an object spawn does (`Zone.Creatures.collectables/1`).
  defp with_target(state, creature_id, entity_type, faction \\ nil) do
    spawn_def =
      %{creature_id: creature_id, position: [100.0, 0.0, 96.0], entity_type: entity_type, stat_overrides: [%{stat_id: 10, value: 20.0}]}
      |> then(&if(faction, do: Map.merge(&1, %{faction1: faction, faction2: faction}), else: &1))

    {{:ok, guid}, zone_creatures} = Creatures.spawn_dynamic(state.zone_creatures, spawn_def)

    zone_creatures =
      update_in(zone_creatures.creatures[guid].spawn_def, &Map.put(&1, :entity_type, entity_type))

    state = %{state | zone_creatures: zone_creatures}
    {put_in(state.player_info[@owner][:target], guid), guid}
  end

  # The bot's casts at `target` over 3 s of ticks.
  defp casts_at(state, target, now) do
    Enum.reduce(0..12, {state, []}, fn n, {state, acc} ->
      {state, casts} = Pets.tick(state, now + n * 250)
      {state, acc ++ for({_pet, %{target_id: ^target}} <- casts, do: target)}
    end)
    |> elem(1)
  end

  # The unit in a fight with the owner and hurt, so that an Assist bot has no other reason to leave it alone.
  defp fought(state, target, now) do
    state = update_in(state.zone_creatures, &Creatures.enter_combat(&1, target, @owner, now))
    hurt(state, target)
  end

  defp hurt(state, target) do
    update_in(state.zone_creatures.creatures[target].entity, &%{&1 | health: 1, max_health: 100})
  end

  defp attacked_by_order_or_stance?(state, target, now) do
    state = fought(state, target, now)
    ordered = Pets.order(state, @owner, {:command, 0}, now)

    Enum.any?(Map.values(pets(ordered)), &(Map.get(&1, :attack) == target)) or
      Enum.any?(@attacking_stances, fn stance ->
        casts_at(Pets.order(state, @owner, {:stance, 0, stance}, now), target, now) != []
      end)
  end

  for {name, creature_id, entity_type} <- [
        {"an Exile Supply Crate (12919, CollectableUnit), report 1711", 12_919, 8},
        {"a Transmat Terminal (31058, BindPoint), report 1510", 31_058, 19},
        {"an Exile Mailbox (10956, MailBox)", 10_956, 12}
      ] do
    test "no order or stance makes a bot attack #{name} its owner clicked" do
      {state, target} = with_target(state(), unquote(creature_id), unquote(entity_type))
      now = System.monotonic_time(:millisecond)
      refute attacked_by_order_or_stance?(state, target, now)
    end
  end

  test "an Aggressive bot with no target leaves an invisible field unit (16623, Simple) alone" do
    {state, unit} = with_target(state(), 16_623, 10)
    state = put_in(state.player_info[@owner][:target], nil)
    now = System.monotonic_time(:millisecond)

    assert casts_at(Pets.order(state, @owner, {:stance, 0, 16}, now), unit, now) == []
  end

  # Control: a creature the owner's spells can hurt is still attacked, on the order and by stance.
  test "a hostile creature its owner fights is still attacked, on the order and by every attacking stance" do
    {state, foe} = with_target(state(), 2, 0, 281)
    now = System.monotonic_time(:millisecond)

    ordered = Pets.order(state, @owner, {:command, 0}, now)
    assert [%{attack: ^foe}] = Map.values(pets(ordered))

    for stance <- @attacking_stances do
      state = state |> fought(foe, now) |> Pets.order(@owner, {:stance, 0, stance}, now)
      assert casts_at(state, foe, now) != [], "stance #{stance} left its owner's foe alone"
    end
  end

  # GitHub #3551: an Artillerybot set to Assist attacked whatever its owner selected.
  for {name, stance} <- [{"Assist", 1}, {"Stay", 2}] do
    test "a bot on #{name} leaves a creature its owner only selected alone, until the order or the fight" do
      {state, foe} = with_target(state(), 2, 0, 281)
      now = System.monotonic_time(:millisecond)
      state = Pets.order(state, @owner, {:stance, 0, unquote(stance)}, now)

      assert casts_at(state, foe, now) == [], "it attacked a target that was only selected"

      others = update_in(state.zone_creatures, &Creatures.enter_combat(&1, foe, @owner + 1, now))
      assert casts_at(others, foe, now) == [], "it attacked a creature that fights another player"

      assert casts_at(Pets.order(state, @owner, {:command, 0}, now), foe, now) != []
      assert casts_at(fought(state, foe, now), foe, now) != []
    end
  end

  test "a bot on Assist helps with a unit that never fights back once it is hurt" do
    {state, foe} = with_target(state(), 2, 0, 281)
    now = System.monotonic_time(:millisecond)
    state = update_in(state.zone_creatures.creatures[foe], &Map.put(&1, :script_flags, %{never_fights: true}))

    assert casts_at(state, foe, now) == []
    assert casts_at(hurt(state, foe), foe, now) != []
  end

  test "a pet that is no bot (Spectral Swarm's Phantom) attacks its owner's target at once" do
    {state, foe} = with_target(state(), 2, 0, 281)
    now = System.monotonic_time(:millisecond)
    state = Pets.dismiss_all(state, @owner)
    spec = %{effect: %{dataBits00: @phantom, durationTime: 10_000}, spell4_id: @swarm_summon, cast_root: 2}
    state = Pets.summon(state, @owner, spec)

    assert casts_at(state, foe, now) != []
  end

  # The Marauder disguise (Spell4 87488: a ReputationModify of the camp's faction): the player's own spells hurt
  # none of them then, so neither does the bot.
  test "a creature at peace with its owner through a ReputationModify aura is left alone" do
    {state, foe} = with_target(state(), 2, 0, 281)
    state = put_in(state.player_info[@owner][:auras], %{{87_488, 1} => %{reputation_override: {281, 60_000.0}}})
    refute attacked_by_order_or_stance?(state, foe, System.monotonic_time(:millisecond))
  end
end
