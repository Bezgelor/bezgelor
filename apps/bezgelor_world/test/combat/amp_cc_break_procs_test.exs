defmodule BezgelorWorld.Combat.AmpCcBreakProcsTest do
  @moduledoc """
  AMPs that act on "Performing a CC Break ..." (Proc trigger 153, `Spell.Procs` `@cc_break_amps`), in
  a real zone instance: the AMP's augment spell is put on the player as `Zone.SpecHooks` puts it, the
  player casts a class CC break (Spell4Group 623), and the AMP's spell lands. A cast outside the group
  sets nothing off.

  The dive that ends a knockdown (28770 to 28773) is one too. In the retail logs Quick Dodge's shield (60728) came in
  the same millisecond as a Knockdown that ended 988 and 1157 ms after it landed with no Calm cast, and as Calm on a
  Medic with nothing to break (reports 7YxapFPCwGMztjQV and y6jBapvgbTWk4NGx).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2

  # Bust and Move (Engineer AMP 536): augment 43210, row 98743 casts 43209 ("Performing a CC Break
  # grants a Swiftness for 5s").
  @bust_and_move 536
  @swiftness 43_209
  # Shatter Impairment (the Engineer's CC break, group 623) and a spell outside the group (Charged Shot's
  # Surge C2 stage).
  @shatter_impairment 42_803
  @not_a_break 34_765

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp engineer(ctx, id, amp) do
    player = enter_player(ctx.zone, id, class: @engineer, level: 50, position: @pos)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      {world_id, instance} = ctx.zone

      send(
        GenServer.whereis(Instance.via_tuple(world_id, instance)),
        {:spec_auras, player, [], [augment]}
      )

      eventually(
        fn ->
          Enum.any?(
            Map.values(auras(ctx, player)),
            &(&1.spell4_id == augment and is_map(&1[:proc]))
          )
        end,
        5_000,
        "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
      )
    end

    player
  end

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}

  defp has?(ctx, player, spell4),
    do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))

  defp ids(ctx, player),
    do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  defp cast_at_self(ctx, player, spell4) do
    Instance.cast_spell(ctx.zone, player, %{
      spell4_id: spell4,
      target_id: player,
      user_initiated: false
    })

    Process.sleep(400)
  end

  test "group 623 is the class CC breaks" do
    for spell4 <- [@shatter_impairment, 30_568, 33_081, 41_603, 58_428, 59_728] do
      assert 623 in BezgelorData.Store.get_spell4_groups(spell4), "#{spell4} is not in group 623"
    end

    refute 623 in BezgelorData.Store.get_spell4_groups(@not_a_break)
  end

  test "Bust and Move: a CC break grants the Swiftness", ctx do
    player = engineer(ctx, 961, @bust_and_move)

    cast_at_self(ctx, player, @shatter_impairment)

    eventually(
      fn -> has?(ctx, player, @swiftness) end,
      2_000,
      "no Swiftness (#{@swiftness}) after Shatter Impairment; the player's auras: #{inspect(ids(ctx, player))}"
    )
  end

  test "Bust and Move: a cast that is no CC break grants nothing", ctx do
    player = engineer(ctx, 962, @bust_and_move)

    cast_at_self(ctx, player, @not_a_break)

    refute has?(ctx, player, @swiftness)
  end

  test "without the AMP a CC break grants nothing", ctx do
    player = engineer(ctx, 963, nil)

    cast_at_self(ctx, player, @shatter_impairment)

    refute has?(ctx, player, @swiftness)
  end

  # {AMP, class, the row of its spell that the client is told of}: Quick Dodge's shield (60728) and Bust Out's heal
  # (60944) by their rows, Bust and Move's Swiftness (43209). Breakaway's (41802) gives a Dash Token alone.
  @quick_dodge {934, 4, 146_930}
  @bust_out {83, 1, 147_958}
  @bust_and_move_row {536, 2, 98_742}
  @breakaway 387
  @breakaway_spell 41_802
  @calm 41_603
  @knockdown 8

  # Lies the player down for `ms`, long enough ago that the client lets the player dive (GameFormula 614: 900 ms).
  defp knock_down(ctx, player, ms) do
    {world_id, instance} = ctx.zone
    now = System.monotonic_time(:millisecond)

    aura = %{
      effect_unique_id: 990_001,
      spell4_id: 43_365,
      effect_id: 99_136,
      type: 4,
      cc_state: @knockdown,
      caster_guid: 0x4000_0001,
      cast_id: 990_001,
      cast_key: {0x4000_0001, 990_001},
      persistence: [],
      stacks: 1,
      duration: ms + 1_000,
      applied_at: now - 1_000,
      expires_at: now + ms
    }

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &put_in(
        &1.player_info[player][:auras],
        Map.put(&1.player_info[player][:auras] || %{}, 990_001, aura)
      )
    )
  end

  defp down?(ctx, player),
    do: Enum.any?(Map.values(auras(ctx, player)), &(&1[:cc_state] == @knockdown))

  # The Spell4Effects rows the client is told of on `player`, with a cast or as a delayed heal lands.
  defp rows_told(sent, player) do
    Enum.flat_map(sent, fn
      {:server_spell_go, data} ->
        for t <- SpellPacketDecode.go(data).targets,
            t.unit_id == player,
            e <- t.effects,
            do: e.spell4_effect_id

      {:server_spell_effect_result_announce, data} ->
        r = SpellPacketDecode.effect_result_announce(data)
        if r.target_id == player, do: [r.spell4_effect_id], else: []

      _ ->
        []
    end)
  end

  defp holder(ctx, id, amp, class) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos, health: 10_000)
    set_player_health(ctx.zone, player, 1_000)
    {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
    {world_id, instance} = ctx.zone

    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance)),
      {:spec_auras, player, [], [augment]}
    )

    eventually(fn -> has?(ctx, player, augment) end)
    player
  end

  for {name, holder, id} <- [
        {"Quick Dodge", @quick_dodge, 964},
        {"Bust Out", @bust_out, 965},
        {"Bust and Move", @bust_and_move_row, 966}
      ] do
    @holder holder
    @id id
    test "#{name}: a dive out of a knockdown is a CC break; the knockdown's own end is none",
         ctx do
      {amp, class, row} = @holder
      player = holder(ctx, @id, amp, class)

      knock_down(ctx, player, 300)
      flush_sent()
      sent = collect(1_000, @id)
      refute down?(ctx, player)
      refute row in rows_told(sent, player), "it came as the knockdown ran out"

      knock_down(ctx, player, 5_000)
      Instance.mobility(ctx.zone, player, {:knockdown_break, 1})
      sent = collect(1_000, @id)
      refute down?(ctx, player), "the dive did not end the knockdown"

      assert row in rows_told(sent, player),
             "the client was told nothing of row #{row} after the dive"
    end
  end

  test "Breakaway: a dive out of a knockdown gives its Dash Token back", ctx do
    player = holder(ctx, 967, @breakaway, @engineer)

    dash = fn ->
      Instance.spell_state(ctx.zone, player).vitals[BezgelorWorld.Spell.Vital.dash()]
    end

    full = dash.()
    assert full == 200.0

    # The spell gives one token (100) back; the dive took one.
    assert [%{dataBits01: 100}] = BezgelorData.Store.get_spell4_effects(@breakaway_spell)
    knock_down(ctx, player, 5_000)
    Instance.mobility(ctx.zone, player, {:knockdown_break, 2})
    eventually(fn -> not down?(ctx, player) end)
    Process.sleep(200)
    assert dash.() == full, "the dive cost a Dash Token: #{dash.()} of #{full}"
  end

  test "Quick Dodge: an ordinary dash is no CC break", ctx do
    {amp, class, row} = @quick_dodge
    player = holder(ctx, 968, amp, class)
    flush_sent()
    Instance.mobility(ctx.zone, player, {:dash, 1})
    sent = collect(1_000, 968)
    assert Enum.any?(sent, &match?({:server_spell_go, _}, &1)), "no dash"
    refute row in rows_told(sent, player)
  end

  test "Quick Dodge: Calm is a CC break with no crowd control on the Medic, once in 30 s", ctx do
    {amp, class, row} = @quick_dodge
    player = holder(ctx, 969, amp, class)
    flush_sent()
    cast_at_self(ctx, player, @calm)
    assert Enum.count(rows_told(collect(1_000, 969), player), &(&1 == row)) == 1

    knock_down(ctx, player, 5_000)
    Instance.mobility(ctx.zone, player, {:knockdown_break, 1})
    refute row in rows_told(collect(1_000, 969), player), "it came twice in 30 s"
  end

  # Spells outside group 623 with a CCStateBreak row on their caster: {name, AMP, class, spell}. Breakaway is every
  # class's, so its Dash Token shows it for the classes without an AMP of their own.
  @urgency_t4 52_385
  @phase_shift_t4 49_769
  @clear_the_lines 36_649
  @cleanse_gadget 52_599
  @break_free_gadget 64_955
  @steadfast 83_533
  @extricate 42_241

  # A press with no cooldown of an earlier one in its way.
  defp press(ctx, player, spell4) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &put_in(&1.player_info[player].caster.cooldowns, %{})
    )

    flush_sent()
    cast(ctx.zone, player, {:spell4, spell4}, player)
  end

  defp dash_tokens(ctx, player),
    do: Instance.spell_state(ctx.zone, player).vitals[BezgelorWorld.Spell.Vital.dash()]

  test "the spells outside the group that break a CC on their caster, and those that do not" do
    for spell4 <- [
          @urgency_t4,
          @phase_shift_t4,
          55_166,
          @clear_the_lines,
          @cleanse_gadget,
          @break_free_gadget
        ] do
      refute 623 in BezgelorData.Store.get_spell4_groups(spell4)
      assert Procs.breaks_own_cc?(spell4), "#{spell4} breaks none"
    end

    # Urgency below Tier 4 breaks nothing, and Extricate's row aims at the allies.
    refute Procs.breaks_own_cc?(41_551)
    refute Procs.breaks_own_cc?(@extricate)
  end

  test "Quick Dodge: Urgency with its Tier 4 is a CC break, Urgency without it is none", ctx do
    {amp, class, row} = @quick_dodge
    player = holder(ctx, 970, amp, class)
    press(ctx, player, 41_551)
    sent = collect(1_000, 970)
    assert Enum.any?(sent, &match?({:server_spell_go, _}, &1)), "no Urgency"
    refute row in rows_told(sent, player)

    press(ctx, player, @urgency_t4)
    assert Enum.count(rows_told(collect(1_000, 970), player), &(&1 == row)) == 1
  end

  for {name, spell4, class, id} <- [
        {"Phase Shift's Tier 4", @phase_shift_t4, 7, 971},
        {"Clear the Lines", @clear_the_lines, 1, 972},
        {"the Cleanse gadget", @cleanse_gadget, 1, 973}
      ] do
    @spell4 spell4
    @class class
    @id id
    test "Breakaway: #{name} gives one Dash Token", ctx do
      player = holder(ctx, @id, @breakaway, @class)
      Instance.change_vital(ctx.zone, player, BezgelorWorld.Spell.Vital.dash(), -200)
      before = dash_tokens(ctx, player)
      assert before < 20
      press(ctx, player, @spell4)
      sent = collect(600, @id)
      assert Enum.any?(sent, &match?({:server_spell_go, _}, &1)), "#{@spell4} was not cast"
      assert_in_delta dash_tokens(ctx, player) - before, 100, 25
    end
  end

  test "Breakaway: a break the server sets off is none (the Steadfast rune's, on every dash)",
       ctx do
    assert Procs.breaks_own_cc?(@steadfast)
    player = holder(ctx, 974, @breakaway, 1)
    Instance.change_vital(ctx.zone, player, BezgelorWorld.Spell.Vital.dash(), -200)
    before = dash_tokens(ctx, player)
    flush_sent()
    cast_at_self(ctx, player, @steadfast)

    assert Enum.any?(collect(300, 974), &match?({:server_spell_go, _}, &1)),
           "the break was not cast"

    assert_in_delta dash_tokens(ctx, player) - before, 0, 25
  end

  test "Breakaway: a break of the group is counted once", ctx do
    player = holder(ctx, 975, @breakaway, @engineer)
    Instance.change_vital(ctx.zone, player, BezgelorWorld.Spell.Vital.dash(), -200)
    before = dash_tokens(ctx, player)
    press(ctx, player, @shatter_impairment)
    Process.sleep(600)
    assert_in_delta dash_tokens(ctx, player) - before, 100, 25
  end
end
