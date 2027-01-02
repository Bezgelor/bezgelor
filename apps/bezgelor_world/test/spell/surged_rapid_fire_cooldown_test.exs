defmodule BezgelorWorld.Spell.SurgedRapidFireCooldownTest do
  @moduledoc """
  Rapid Fire's cooldown after a Spell Surged cast (GitHub #3995).

  The surged taps have no cooldown, and taps 1 and 4 hold the shared cooldown 212 at zero for 8 s
  (Spell4Effects 227596, 227598). The first normal tap takes every surged tap off its caster (227672:
  SpellForceRemove of spell group 708, which only the surged taps have), so the normal chain it opens starts
  its 5 s. The server kept the 8 s apart from the buff, where that row did not end them.

  Tiers are Spell4 tier indexes: 1, 5 and 9 are the displayed Tiers 0, 4 and 8.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellCooldownStart
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties}

  @rapid_fire 21_056
  @true_shot 21_650
  @group 212
  @surge 47_439
  @cooldown 5_000
  # Between two taps: the global cooldown.
  @step 1_000
  # How long a first tap waits for the next one.
  @window 7_000

  for tier <- [1, 5, 9] do
    describe "tier index #{tier}:" do
      @describetag tier: tier

      test "a normal chain starts the cooldown, and the client is told", %{tier: tier} do
        {ctx, at} = chain(new(tier), 0, false)
        assert_cooling(ctx, at)
      end

      test "a surged chain starts none", %{tier: tier} do
        {ctx, at} = chain(new(tier), 0, true)
        assert ctx.caster.thresholds == %{}
        assert cooldowns(ctx) == {%{}, %{}}
        assert starts(ctx) == []
        assert accepted?(ctx, at + @step, true)
        assert accepted?(ctx, at + @step, false)
      end

      test "the normal chain after a surged one starts the cooldown", %{tier: tier} do
        {ctx, at} = chain(new(tier), 0, true)
        {ctx, at} = chain(ctx, at + @step, false)

        assert at < 2 * @step + 8_000,
               "the chain must end while the surged fourth tap's 8 s would still run"

        assert_cooling(ctx, at)
      end

      test "a surged chain left after its first tap starts none, the normal chain after it does",
           %{tier: tier} do
        ctx = new(tier) |> tap(0, true) |> expire(@window)
        assert cooldowns(ctx) == {%{}, %{}}
        assert starts(ctx) == []

        {ctx, at} = chain(ctx, @window + 100, false)
        assert_cooling(ctx, at)
      end

      test "a normal chain left after its first tap starts the cooldown when its window closes",
           %{tier: tier} do
        {ctx, at} = chain(new(tier), 0, true)
        ctx = tap(ctx, at + @step, false)
        ctx = expire(ctx, at + @step + @window)
        assert_cooling(ctx, at + @step + @window)
      end

      test "Spell Surge switched on in a normal chain: the chain stays normal and starts the cooldown",
           %{tier: tier} do
        {ctx, at} = chain(new(tier), 0, true)
        [first | rest] = taps(tier, false)
        ctx = tap(ctx, at + @step, false)
        assert ctx.last == first

        {ctx, at} =
          Enum.reduce(rest, {ctx, at + @step}, fn spell4, {ctx, at} ->
            ctx = tap(ctx, at + @step, true)
            assert ctx.last == spell4
            {ctx, at + @step}
          end)

        assert_cooling(ctx, at, surged_too: false)
      end

      test "Spell Surge running out in a surged chain: the chain stays surged, and the next one starts the cooldown",
           %{tier: tier} do
        [first | rest] = taps(tier, true)
        ctx = tap(new(tier), 0, true)
        assert ctx.last == first

        {ctx, at} =
          Enum.reduce(rest, {ctx, 0}, fn spell4, {ctx, at} ->
            ctx = tap(ctx, at + @step, false)
            assert ctx.last == spell4
            {ctx, at + @step}
          end)

        assert cooldowns(ctx) == {%{}, %{}}
        {ctx, at} = chain(ctx, at + @step, false)
        assert_cooling(ctx, at)
      end
    end
  end

  # The Surge switched off and on again: a chain opened beside the first left the first one's window open, and its
  # last taps, without a first one, took no surged tap off.
  test "Spell Surge switched on for one press in a normal chain does not get the chain round its cooldown" do
    ctx = new(1) |> tap(0, false) |> tap(@step, true) |> tap(2 * @step, false)
    assert ctx.caster.thresholds == %{}
    assert_cooling(ctx, 2 * @step)
  end

  test "True Shot, the other tap chain with a surged version, keeps to its chain too" do
    {:ok, normal} = Store.get_spell4_for_tier(@true_shot, 1)
    surged = Store.get_spell4_aura(normal.id).spell4IdMechanicAlternateSpell

    for {opened, first} <- [{false, normal.id}, {true, surged}] do
      ctx = %{new(1) | request: %{spell4_base_id: @true_shot, tier: 1}} |> tap(0, opened)
      assert Map.keys(ctx.caster.thresholds) == [first]
      ctx = tap(ctx, 2_500, not opened)
      assert %{^first => %{index: 1}} = ctx.caster.thresholds
      assert map_size(ctx.caster.thresholds) == 1
    end
  end

  test "the client's rows: each normal first tap takes off every spell that holds cooldown 212 at zero" do
    for tier <- 1..9 do
      {:ok, normal} = Store.get_spell4_for_tier(@rapid_fire, tier)

      assert [selector] =
               for(
                 %{effectType: 80, dataBits00: 1, dataBits01: group} <-
                   Store.get_spell4_effects(normal.id),
                 do: {:spell_group, group}
               )

      taken = Auras.selector(selector)
      for id <- taps(tier, true), do: assert(taken.(%{spell4_id: id}), "surged #{id}")
      for id <- taps(tier, false), do: refute(taken.(%{spell4_id: id}), "normal #{id}")
    end
  end

  # A shared reset ends only with the spell that holds it: a removal that names another spell leaves it.
  test "a removal that does not name the surged taps leaves their reset" do
    ctx = tap(new(1), 0, true)
    assert map_size(ctx.caster.shared_cooldown_resets) == 1
    # Spell Surge's buff itself (209894: SpellForceRemove of another Spell4).
    ctx = %{ctx | request: %{spell4_id: @surge, target_id: ctx.unit.guid, user_initiated: false}}
    ctx = tap(ctx, @step, false)
    assert ctx.last == @surge
    assert map_size(ctx.caster.shared_cooldown_resets) == 1
  end

  # -- the player ------------------------------------------------------------------------------

  defp new(tier) do
    unit = %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {1.5, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(7, 50),
      alive?: true,
      class: 7,
      vitals: %{9 => 100.0, 19 => 100.0},
      abilities: [],
      action_set: [],
      auras: []
    }

    %{
      caster: Caster.new(),
      unit: unit,
      tier: tier,
      request: %{spell4_base_id: @rapid_fire, tier: tier},
      sent: [],
      last: nil
    }
  end

  defp taps(tier, surged?) do
    {:ok, normal} = Store.get_spell4_for_tier(@rapid_fire, tier)

    first =
      if surged?,
        do: Store.get_spell4_aura(normal.id).spell4IdMechanicAlternateSpell,
        else: normal.id

    [
      first
      | first
        |> Store.get_spell4_thresholds()
        |> Enum.sort_by(&(&1[:orderIndex] || 0))
        |> Enum.map(& &1.spell4IdToCast)
    ]
  end

  # Every tap of a chain; when the last one was pressed, which starts the cooldown.
  defp chain(ctx, at, surged?) do
    ids = taps(ctx.tier, surged?)

    ctx =
      ids
      |> Enum.with_index()
      |> Enum.reduce(ctx, fn {spell4, n}, ctx ->
        ctx = tap(ctx, at + n * @step, surged?)
        assert ctx.last == spell4, "tap #{n + 1}: #{inspect(ctx.last)}, not #{spell4}"
        ctx
      end)

    assert ctx.caster.thresholds == %{}
    {ctx, at + (length(ids) - 1) * @step}
  end

  # One press, with everything it schedules run at its time.
  defp tap(ctx, at, surged?) do
    unit = %{ctx.unit | auras: if(surged?, do: [@surge], else: [])}
    {caster, actions} = Caster.cast(ctx.caster, ctx.request, unit, at)
    drain(%{ctx | caster: caster, last: nil, sent: []}, unit, Enum.map(actions, &{at, &1}), at)
  end

  defp drain(ctx, _unit, [], _at), do: ctx

  defp drain(ctx, unit, [{t, action} | rest], at) do
    case action do
      {:schedule, delay, id} ->
        {caster, more} = Caster.execute(ctx.caster, id, unit, t + delay, world())
        drain(%{ctx | caster: caster}, unit, queue(rest, more, t + delay), at)

      {:spell_success, spell4, _} ->
        # (Not the Tier 4 passive a press casts beside its tap.)
        tap? = spell4 == @surge or spell4 in (taps(ctx.tier, false) ++ taps(ctx.tier, true))
        drain(%{ctx | last: ctx.last || (tap? && spell4) || nil}, unit, rest, at)

      {:to_caster, opcode, bin} ->
        drain(%{ctx | sent: ctx.sent ++ [{opcode, bin}]}, unit, rest, at)

      _ ->
        drain(ctx, unit, rest, at)
    end
  end

  defp queue(rest, more, t), do: Enum.sort_by(rest ++ Enum.map(more, &{t, &1}), &elem(&1, 0))

  defp expire(ctx, at) do
    [open] = Map.keys(ctx.caster.thresholds)
    {caster, actions} = Caster.threshold_expired(ctx.caster, open, ctx.unit, at)
    assert caster.thresholds == %{}
    %{ctx | caster: caster, sent: for({:to_caster, opcode, bin} <- actions, do: {opcode, bin})}
  end

  defp accepted?(ctx, at, surged?) do
    unit = %{ctx.unit | auras: if(surged?, do: [@surge], else: [])}
    {_, actions} = Caster.cast(ctx.caster, ctx.request, unit, at)
    Enum.any?(actions, &match?({:schedule, _, _}, &1))
  end

  defp cooldowns(%{caster: caster}), do: {caster.cooldowns, caster.shared_cooldowns}

  # The server's timers, the two CooldownStart packets, and the next presses.
  defp assert_cooling(ctx, at, opts \\ []) do
    [normal | _] = taps(ctx.tier, false)
    until = at + @cooldown

    assert cooldowns(ctx) == {%{normal => until}, %{@group => {normal, until}}},
           "no cooldown after a normal chain: #{inspect(cooldowns(ctx))}"

    assert Enum.sort(starts(ctx)) == Enum.sort([start(normal, nil), start(normal, @group)])
    refute accepted?(ctx, until - 1, false), "a normal press during the cooldown"
    assert accepted?(ctx, until, false)

    # The client's surged first tap has no cooldown of its own and ends the normal one (tier index 3 aside).
    if Keyword.get(opts, :surged_too, true), do: assert(accepted?(ctx, at + @step, true))
  end

  defp starts(ctx), do: for({:server_spell_cooldown_start, bin} <- ctx.sent, do: bin)

  defp start(spell4, group) do
    {:ok, writer} =
      ServerSpellCooldownStart.write(
        %ServerSpellCooldownStart{
          spell4_id: spell4,
          shared_cooldown_id: group,
          time_remaining_ms: @cooldown
        },
        PacketWriter.new()
      )

    writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary()
  end

  defp world do
    %{
      units_near: fn _, _ -> [] end,
      unit: fn _ -> nil end,
      random: fn low, _ -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end
end
