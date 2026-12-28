defmodule BezgelorWorld.Combat.CreatureAbilityRotationTest do
  @moduledoc """
  The timing of an unscripted creature's abilities (`Zone.CreatureAbilityRotation`):
  which listed spells count as abilities, when the first comes up, cooldowns, the gap
  between two, range, and which goes first.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data
  use ExUnitProperties

  alias BezgelorWorld.Zone.CreatureAbilityRotation, as: Rotation

  # Spell4 rows as the store holds them (no base: a Normal cast, its cast bar is its cast time).
  defp spell(id, opts \\ []) do
    %{
      id: id,
      description: Keyword.get(opts, :description, "[TELEGRAPH] Yeti - Ground Slam"),
      cast_time: Keyword.get(opts, :cast_time, 2_000),
      cooldown: Keyword.get(opts, :cooldown, 0),
      max_range: Keyword.get(opts, :range, 0.0)
    }
  end

  defp ability(id, opts \\ []), do: id |> spell(opts) |> Rotation.ability()

  describe "which spells are abilities" do
    test "auto-attacks and passives are not; anything else is" do
      refute Rotation.usable?(spell(1, description: "Yeti Unarmed - Auto-Attack #1"))
      refute Rotation.usable?(spell(2, description: "[AUTO-ATTACK](ct) Yeti - Auto-Attack #2"))
      refute Rotation.usable?(spell(3, description: "Yeti - AutoAttack"))
      refute Rotation.usable?(spell(4, description: "Skeech - Passive - Thick Hide"))
      assert Rotation.usable?(spell(5, description: "[Brawler] Yeti - Melee Charged Attack"))
      assert Rotation.usable?(spell(6, description: nil))
      assert Rotation.usable?(Map.delete(spell(7), :description))
    end

    test "an ability's cast bar, range and cooldown (at least the floor)" do
      t = Rotation.timings()

      a = ability(3943, cast_time: 3_000, range: 25)
      assert a == %{spell4_id: 3943, range: 25.0, stand_ms: 3_000, cooldown_ms: t.min_cooldown_ms}

      assert ability(1, cooldown: 30_000).cooldown_ms == 30_000
      assert ability(2, cast_time: 0).stand_ms == 0
      assert ability(3, range: nil).range == 0.0
    end
  end

  describe "timing" do
    test "the first use comes up within the opening window" do
      t = Rotation.timings()
      {low, high} = t.first_use_ms
      abilities = [ability(1), ability(2), ability(3)]

      for _ <- 1..50 do
        ready = Rotation.start(abilities, 1_000)
        assert Map.keys(ready) |> Enum.sort() == [1, 2, 3]
        for {_, at} <- ready, do: assert(at >= 1_000 + low and at <= 1_000 + high)
      end
    end

    test "a creature that fights alone begins sooner" do
      t = Rotation.timings()
      {low, high} = t.alone_first_use_ms
      assert high <= elem(t.first_use_ms, 0)

      for _ <- 1..50 do
        ready = Rotation.start([ability(1), ability(2)], 1_000, true)
        for {_, at} <- ready, do: assert(at >= 1_000 + low and at <= 1_000 + high)
      end
    end

    test "nothing before its time; then the one that waited longest" do
      abilities = [ability(1), ability(2)]
      ready = %{1 => 5_000, 2 => 4_000}

      assert Rotation.pick(abilities, ready, nil, 0.0, 3_999) == nil
      assert Rotation.pick(abilities, ready, nil, 0.0, 4_000).spell4_id == 2
      assert Rotation.pick(abilities, ready, nil, 0.0, 6_000).spell4_id == 2
      assert Rotation.pick(abilities, %{1 => 3_000, 2 => 4_000}, nil, 0.0, 6_000).spell4_id == 1
      # One with no ready time (not started) never goes.
      assert Rotation.pick(abilities, %{}, nil, 0.0, 100_000) == nil
    end

    test "two abilities are at least the gap apart" do
      gap = Rotation.timings().gap_ms
      abilities = [ability(1)]
      ready = %{1 => 0}

      assert Rotation.pick(abilities, ready, 10_000, 0.0, 10_000 + gap - 1) == nil
      assert Rotation.pick(abilities, ready, 10_000, 0.0, 10_000 + gap).spell4_id == 1
    end

    test "an ability with a range reaches only that far (edge to edge); one without reaches what is in swing reach" do
      ranged = ability(1, range: 5.0)
      melee = ability(2, range: 0.0)

      assert Rotation.pick([ranged], %{1 => 0}, nil, 5.0, 1_000).spell4_id == 1
      assert Rotation.pick([ranged], %{1 => 0}, nil, 5.5, 1_000) == nil
      assert Rotation.pick([melee], %{2 => 0}, nil, 50.0, 1_000).spell4_id == 2
    end

    test "after use it comes up again after its cooldown, plus the jitter" do
      t = Rotation.timings()
      a = ability(1, cooldown: 12_000)

      for _ <- 1..50 do
        at = Rotation.used(%{1 => 0, 2 => 7}, a, 20_000)
        assert at[2] == 7
        assert at[1] >= 20_000 + 12_000 and at[1] <= 20_000 + 12_000 + t.cooldown_jitter_ms
      end
    end

    test "with a longer cooldown it waits 10 s at least, not 8; one of its own beyond that stays" do
      t = Rotation.timings()
      assert {t.min_cooldown_ms, t.long_cooldown_ms} == {8_000, 10_000}

      for {client, long?, floor} <- [{0, false, 8_000}, {0, true, 10_000}, {20_000, false, 20_000}, {20_000, true, 20_000}] do
        a = ability(1, cooldown: client)
        {low, high} = Enum.min_max(for _ <- 1..200, do: Rotation.used(%{}, a, 5_000, long?)[1] - 5_000)
        # (of 200 throws the lowest is in the first half of the jitter)
        assert low in floor..(floor + div(t.cooldown_jitter_ms, 2)), "#{client} #{long?}: #{low}"
        assert high in low..(floor + t.cooldown_jitter_ms), "#{client} #{long?}: #{high}"
      end
    end
  end

  # A fight of `ms` with swings due every `interval`: each due swing is an ability when one
  # is picked. Returns the casts as [{time, spell4_id}].
  defp fight(abilities, interval, ms) do
    swings = Enum.take_while(Stream.iterate(0, &(&1 + interval)), &(&1 <= ms))

    {casts, _, _} =
      Enum.reduce(swings, {[], Rotation.start(abilities, 0), nil}, fn now, {casts, ready, last} ->
        case Rotation.pick(abilities, ready, last, 0.0, now) do
          nil -> {casts, ready, last}
          a -> {[{now, a.spell4_id} | casts], Rotation.used(ready, a, now), now}
        end
      end)

    Enum.reverse(casts)
  end

  property "in any fight: no ability in the opening window, the gap between two, each ability's cooldown" do
    t = Rotation.timings()
    {low, _high} = t.first_use_ms

    check all(
            n <- StreamData.integer(1..5),
            cooldowns <- StreamData.list_of(StreamData.integer(0..40_000), length: n),
            interval <- StreamData.integer(250..3_000)
          ) do
      abilities =
        cooldowns |> Enum.with_index(1) |> Enum.map(fn {cd, id} -> ability(id, cooldown: cd) end)

      casts = fight(abilities, interval, 120_000)

      # Every ability is cast at some point in two minutes.
      assert casts |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == n

      for {at, _} <- casts, do: assert(at >= low)

      casts
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.each(fn [{a, _}, {b, _}] -> assert b - a >= t.gap_ms end)

      for a <- abilities do
        times = for {at, id} <- casts, id == a.spell4_id, do: at

        times
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.each(fn [x, y] -> assert y - x >= a.cooldown_ms end)
      end
    end
  end

  describe "kit_clock/4 (the abilities of a kit in a pack)" do
    test "a creature alone goes by the time itself, each other one on the player puts it back by 6 s" do
      wait = Rotation.timings().pack_wait_ms
      assert Rotation.kit_clock(0, 0, nil, 100_000) == 100_000
      assert Rotation.kit_clock(2, 0, nil, 100_000) == 100_000 - 2 * wait
      # A Prime leaves room for itself as well.
      assert Rotation.kit_clock(0, 1, nil, 100_000) == 100_000 - wait
    end

    test "after a cast at the player nobody of the pack casts another for as long" do
      wait = Rotation.timings().pack_wait_ms
      assert Rotation.kit_clock(2, 0, 100_000, 100_000 + 2 * wait - 1) == nil
      assert Rotation.kit_clock(2, 0, 100_000, 100_000 + 2 * wait) == 100_000
      # The others are gone.
      assert Rotation.kit_clock(0, 0, 100_000, 100_000) == 100_000
    end

    test "another creature's cast at the player, or at one beside them, is let pass first" do
      wait = Rotation.timings().pack_wait_ms
      at = {0.0, 0.0, 0.0}
      casts = %{1 => {100_000, 7, at}}

      assert Rotation.crossed?(casts, 8, 1, at, 100_000 + wait - 1)
      refute Rotation.crossed?(casts, 8, 1, at, 100_000 + wait)
      # The player ran away from there.
      assert Rotation.crossed?(casts, 8, 1, {60.0, 0.0, 0.0}, 100_000)
      # Its own cast is no other's.
      refute Rotation.crossed?(casts, 7, 1, at, 100_000)
      # Another player, 26 m from where the first one stood, and 27 m.
      assert Rotation.crossed?(casts, 8, 2, {26.0, 0.0, 0.0}, 100_000)
      refute Rotation.crossed?(casts, 8, 2, {27.0, 0.0, 0.0}, 100_000)
    end
  end
end
