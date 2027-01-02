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

  # Stances (`Zone.Pets`), with the client's texts 563859 to 563867.
  @assist 1
  @stay 2
  @passive 4
  @defensive 8
  @aggressive 16
  @attacking_stances [@assist, @defensive, @aggressive]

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

  # A hostile creature at `z` (the owner is at 100), not selected.
  defp with_foe_at(state, z) do
    spawn_def = %{
      creature_id: 2,
      position: [100.0, 0.0, z],
      entity_type: 0,
      faction1: 281,
      faction2: 281,
      stat_overrides: [%{stat_id: 10, value: 20.0}]
    }

    {{:ok, guid}, zone_creatures} = Creatures.spawn_dynamic(state.zone_creatures, spawn_def)
    {%{state | zone_creatures: zone_creatures}, guid}
  end

  # Did the bot go at `target` on the last tick?
  defp seen?(state, target) do
    [pet] = Map.keys(pets(state))
    match?({^target, _, _, _}, state.zone_creatures.creatures[pet][:target_seen])
  end

  # The bot's casts at `target` over `ticks` ticks of 0.25 s (3 s).
  defp casts_at(state, target, now, ticks \\ 12) do
    Enum.reduce(0..ticks, {state, []}, fn n, {state, acc} ->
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
      Enum.any?([@stay | @attacking_stances], fn stance ->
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
  test "a bot on Assist leaves a creature its owner only selected alone, until the order or the fight" do
    {state, foe} = with_target(state(), 2, 0, 281)
    now = System.monotonic_time(:millisecond)
    state = Pets.order(state, @owner, {:stance, 0, @assist}, now)

    assert casts_at(state, foe, now) == [], "it attacked a target that was only selected"

    others = update_in(state.zone_creatures, &Creatures.enter_combat(&1, foe, @owner + 1, now))
    assert casts_at(others, foe, now) == [], "it attacked a creature that fights another player"

    assert casts_at(Pets.order(state, @owner, {:command, 0}, now), foe, now) != []
    assert casts_at(fought(state, foe, now), foe, now) != []
  end

  # Text 563859: "attack any foe that enters combat with you".
  describe "a bot on Assist or Defensive with its owner's foe not selected" do
    test "attacks the nearest that fights its owner, within 30 m" do
      now = System.monotonic_time(:millisecond)

      for stance <- [@assist, @defensive] do
        {state, near} = with_foe_at(state(), 94.0)
        {state, further} = with_foe_at(state, 88.0)
        state = Pets.order(state, @owner, {:stance, 0, stance}, now)

        assert casts_at(state, near, now) == [],
               "stance #{stance}: it attacked a creature at peace"

        both = state |> fought(near, now) |> fought(further, now)
        assert casts_at(both, near, now) != [], "stance #{stance} left its owner's foe alone"
        assert casts_at(both, further, now) == [], "stance #{stance}: it passed the nearest by"

        only = fought(state, further, now)
        assert casts_at(only, further, now) != []

        assert casts_at(only, near, now) == [],
               "stance #{stance}: it attacked a creature at peace"

        {state, far} = with_foe_at(state, 60.0)
        state = fought(state, far, now)
        assert casts_at(state, far, now) == [], "stance #{stance}: it went after one 40 m away"
      end
    end

    test "attacks the selected one first, and another when the selected one is not in the fight" do
      now = System.monotonic_time(:millisecond)

      for stance <- [@assist, @defensive] do
        {state, near} = with_foe_at(state(), 94.0)
        {state, selected} = with_foe_at(state, 88.0)
        state = put_in(state.player_info[@owner][:target], selected)
        state = state |> Pets.order(@owner, {:stance, 0, stance}, now) |> fought(near, now)

        assert casts_at(state, near, now) != [], "stance #{stance} left its owner's foe alone"
        assert casts_at(state, selected, now) == []

        both = fought(state, selected, now)
        assert casts_at(both, selected, now) != [], "stance #{stance}: not the selected one first"
        assert casts_at(both, near, now) == []
      end
    end

    test "leaves one alone that fights another player, or is on its way home" do
      now = System.monotonic_time(:millisecond)
      {state, foe} = with_foe_at(state(), 94.0)

      others = update_in(state.zone_creatures, &Creatures.enter_combat(&1, foe, @owner + 1, now))
      home = put_in(fought(state, foe, now).zone_creatures.creatures[foe].ai.state, :evade)

      for {what, state} <- [{"another's foe", others}, {"one going home", home}],
          stance <- [@assist, @defensive] do
        state = Pets.order(state, @owner, {:stance, 0, stance}, now)
        {result, _} = Pets.tick(state, now)
        refute seen?(result, foe), "stance #{stance} went at #{what}"
      end
    end
  end

  # Text 563861: "stay at their current locations and remain out of combat".
  test "a bot on Stay attacks nothing, fought or selected, unless it is ordered to" do
    now = System.monotonic_time(:millisecond)
    {state, foe} = with_target(state(), 2, 0, 281)
    state = state |> Pets.order(@owner, {:stance, 0, @stay}, now) |> fought(foe, now)

    assert casts_at(state, foe, now) == [], "it joined its owner's fight"
    assert casts_at(put_in(state.player_info[@owner][:target], nil), foe, now) == []

    elsewhere = Pets.order(state, @owner, {:go_to, {100.0, 0.0, 97.0}}, now)
    assert casts_at(elsewhere, foe, now) == [], "it joined the fight from where it was sent"

    ordered = Pets.order(state, @owner, {:command, 0}, now)
    assert casts_at(ordered, foe, now) != [], "the attack order did not go before Stay"
  end

  test "Stay and Passive end the attack order, and one given after them goes before them" do
    now = System.monotonic_time(:millisecond)
    {state, foe} = with_target(state(), 2, 0, 281)
    ordered = state |> fought(foe, now) |> Pets.order(@owner, {:command, 0}, now)
    assert casts_at(ordered, foe, now) != []

    for stance <- [@stay, @passive] do
      out = Pets.order(ordered, @owner, {:stance, 0, stance}, now)
      assert casts_at(out, foe, now) == [], "stance #{stance} left the bot in the fight"

      sent = Pets.order(out, @owner, {:command, 0}, now)
      assert casts_at(sent, foe, now) != [], "stance #{stance}: the attack order after it"

      # Pressed again, with the stance the bot has.
      again = Pets.order(sent, @owner, {:stance, 0, stance}, now)
      assert casts_at(again, foe, now) == [], "stance #{stance} pressed again"
    end

    for stance <- @attacking_stances do
      kept = Pets.order(ordered, @owner, {:stance, 0, stance}, now)
      assert [%{attack: ^foe}] = Map.values(pets(kept)), "stance #{stance} ended the attack order"
    end
  end

  # Text 368986: "Commands your bots to go to a location and stay there."
  test "a bot sent to a place attacks by its stance only what it reaches from there" do
    now = System.monotonic_time(:millisecond)
    {state, foe} = with_target(state(), 2, 0, 281)
    state = fought(state, foe, now)
    far = {100.0, 0.0, 160.0}

    for stance <- @attacking_stances, target <- [foe, nil] do
      what = "stance #{stance}, selected #{target != nil}"
      state = put_in(state.player_info[@owner][:target], target)
      state = Pets.order(state, @owner, {:stance, 0, stance}, now)
      assert casts_at(state, foe, now) != [], what

      away = Pets.order(state, @owner, {:go_to, far}, now)
      assert casts_at(away, foe, now, 80) == [], "#{what}: it came back to the fight"

      # One in reach of the place, 10 m off: once it is there (60 m at a run).
      {near, other} = with_foe_at(state, 150.0)
      near = near |> fought(other, now) |> Pets.order(@owner, {:go_to, far}, now)
      assert casts_at(near, other, now, 80) != [], "#{what}: it left a foe at its place alone"

      # The attack order goes before the place, another stance ends it.
      ordered = put_in(away.player_info[@owner][:target], foe)
      ordered = Pets.order(ordered, @owner, {:command, 0}, now)
      assert casts_at(ordered, foe, now) != [], "#{what}: the attack order"

      back = Pets.order(away, @owner, {:stance, 0, stance}, now)
      assert casts_at(back, foe, now) != [], "#{what}: a stance after it"
    end
  end

  # Text 563856: "stop their current actions and return to you".
  describe "Stop" do
    test "holds a bot off what fights its owner, selected or not, until an order, another stance or the fight's end" do
      now = System.monotonic_time(:millisecond)

      for stance <- @attacking_stances, selected? <- [true, false] do
        what = "stance #{stance}, selected #{selected?}"
        {state, foe} = with_foe_at(state(), 94.0)
        state = if selected?, do: put_in(state.player_info[@owner][:target], foe), else: state
        state = state |> Pets.order(@owner, {:stance, 0, stance}, now) |> fought(foe, now)
        assert casts_at(state, foe, now) != [], what

        held = Pets.order(state, @owner, {:command, 1}, now)
        {held, casts} = Pets.tick(held, now + 5_000)
        assert casts == []
        assert casts_at(held, foe, now + 5_000) == [], "#{what}: Stop did not hold"

        same = Pets.order(held, @owner, {:stance, 0, stance}, now)
        assert casts_at(same, foe, now + 5_000) == [], "#{what}: its own stance ended Stop"

        ordered = put_in(held.player_info[@owner][:target], foe)
        ordered = Pets.order(ordered, @owner, {:command, 0}, now)
        assert casts_at(ordered, foe, now + 5_000) != [], "#{what}: the attack order"

        again = Pets.order(held, @owner, {:stance, 0, @passive}, now)
        again = Pets.order(again, @owner, {:stance, 0, stance}, now)
        assert casts_at(again, foe, now + 5_000) != [], "#{what}: a change of stance"

        # The creature gives up and goes home; pulled again it is a new foe.
        {over, _} =
          held
          |> put_in(
            [:zone_creatures, Access.key(:creatures), foe, :ai, Access.key(:state)],
            :evade
          )
          |> Pets.tick(now + 5_000)

        back =
          put_in(
            over,
            [:zone_creatures, Access.key(:creatures), foe, :ai, Access.key(:state)],
            :combat
          )

        assert casts_at(back, foe, now + 5_250) != [], "#{what}: Stop outlived the fight"
      end
    end

    test "does not hold a bot off a foe that enters combat with its owner afterwards" do
      now = System.monotonic_time(:millisecond)
      {state, first} = with_foe_at(state(), 94.0)
      {state, second} = with_foe_at(state, 90.0)
      state = state |> fought(first, now) |> Pets.order(@owner, {:command, 1}, now)
      state = fought(state, second, now)

      assert casts_at(state, first, now) == []
      assert casts_at(state, second, now) != []
    end

    test "holds when the bot's shot under way starts the fight" do
      now = System.monotonic_time(:millisecond)
      {state, foe} = with_foe_at(state(), 94.0)
      state = Pets.order(state, @owner, {:stance, 0, @aggressive}, now)
      assert casts_at(state, foe, now) != []

      # (the shot lands some ticks after the order)
      {state, casts} = state |> Pets.order(@owner, {:command, 1}, now) |> Pets.tick(now + 250)
      assert casts == []
      assert casts_at(state, foe, now + 250) == [], "Stop did not hold for a creature at peace"

      assert casts_at(fought(state, foe, now), foe, now + 250) == [],
             "the bot's own shot ended Stop"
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
