defmodule BezgelorWorld.Combat.BotDiceTest do
  @moduledoc """
  A bot with a seed has dice of its own (`BezgelorWorld.BotDice`): the same seed gives it the same rolls, and nobody
  else's dice change.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.EntityId
  alias BezgelorWorld.BotDice
  alias BezgelorWorld.Spell.{DamageCalculator, Procs}

  @bot 900_001
  @person 900_002

  # Kick's damage row (Spell4Effects 140383), for about 1,000 at level 50.
  @effect %{
    id: 140_383,
    spellId: 58_591,
    targetFlags: 4,
    effectType: 8,
    damageType: 1,
    dataBits00: 1_065_353_216,
    parameterType00: 10,
    parameterValue00: 20.0
  }

  @creature %{
    type: :creature,
    guid: 0x4000_0001,
    level: 50,
    health: 90_000,
    max_health: 90_000,
    shield: 0,
    max_shield: 0,
    properties: %{}
  }

  setup do
    on_exit(fn -> for id <- [@bot, @person], do: BotDice.stop(id) end)
  end

  defp unit(character), do: %{@creature | type: :player, guid: EntityId.player(character)}

  defp hits(attacker, victim, opts \\ []) do
    for _ <- 1..40 do
      case DamageCalculator.calculate(attacker, victim, @effect, opts) do
        {:hit, hit} -> {hit.combat_result, hit.adjusted_damage}
        :deflect -> :deflect
      end
    end
  end

  defp seeded(seed, roll) do
    BotDice.start(@bot, seed)
    roll.()
  end

  test "without a seed a unit has no dice of its own" do
    BotDice.start(@bot, 42)
    BotDice.stop(@bot)
    assert BotDice.seed(@bot) == nil

    for guid <- [EntityId.player(@bot), EntityId.player(@person), @creature.guid, nil] do
      assert BotDice.between(guid, :hits) == nil
      assert BotDice.uniform(guid, :loot) == nil
    end

    assert BotDice.for_hit(unit(@bot), @creature, false) == nil
  end

  test "its hits repeat with the seed, and differ with another" do
    roll = fn -> hits(unit(@bot), @creature) end
    first = seeded(42, roll)
    assert length(Enum.uniq(first)) > 1
    assert seeded(42, roll) == first
    assert seeded(43, roll) != first
  end

  test "its heals repeat with the seed" do
    bot = unit(@bot)

    roll = fn ->
      for _ <- 1..40, do: DamageCalculator.heal(bot, bot, @effect).adjusted_damage
    end

    first = seeded(42, roll)
    assert length(Enum.uniq(first)) > 1
    assert seeded(42, roll) == first
  end

  test "the dice go on under the unit id of the next world" do
    guid = EntityId.player(@bot)
    draw = fn guid, n -> for _ <- 1..n, do: BotDice.between(guid, :hits).(0, 1_000_000) end
    first = seeded(42, fn -> draw.(guid, 20) end)
    assert seeded(42, fn -> draw.(guid, 10) ++ draw.(EntityId.other(guid), 10) end) == first
  end

  test "what the bot rolls in one stream, and what others roll, moves no other stream" do
    bot = unit(@bot)
    first = seeded(42, fn -> hits(bot, @creature) end)

    between = fn ->
      hits(bot, @creature, periodic: true)
      hits(@creature, bot)
      hits(unit(@person), @creature)
      BotDice.uniform(bot.guid, :loot).()
      BotDice.uniform(bot.guid, :procs).()
      hits(bot, @creature)
    end

    assert seeded(42, between) == first
  end

  test "a creature's hits on the bot repeat; a person's, and those of a person's pet, are not the bot's" do
    bot = unit(@bot)
    first = seeded(42, fn -> hits(@creature, bot) end)
    assert seeded(42, fn -> hits(@creature, bot) end) == first

    BotDice.start(@bot, 42)
    pet = Map.put(@creature, :owner_guid, EntityId.player(@person))
    for foe <- [unit(@person), pet], do: assert(BotDice.for_hit(foe, bot, false) == nil)
  end

  test "the chance of a proc it casts is its own" do
    guid = EntityId.player(@bot)

    # Void Stone (amp_focus_procs_test.exs) with half its chance and no window.
    aura = %{
      effect_unique_id: 1,
      spell4_id: 57_803,
      effect_id: 138_494,
      caster_guid: guid,
      proc: %{
        trigger: 29,
        spell4_id: 57_817,
        chance: 0.5,
        target: 9,
        cooldown_ms: 0,
        times: 1,
        filter: {2, 739}
      }
    }

    roll = fn ->
      for _ <- 1..40 do
        {_, _, casts} =
          Procs.fire(%{1 => aura}, :aura_gained, guid, guid, 0, source: %{spell4_id: 39_330})

        casts != []
      end
    end

    first = seeded(42, roll)
    assert Enum.sort(Enum.uniq(first)) == [false, true]
    assert seeded(42, roll) == first
  end
end
