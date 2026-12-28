defmodule BezgelorWorld.Combat.TankThreatTest do
  @moduledoc """
  The tank classes' threat abilities in a zone: every Taunt and Intimidate at its lowest and highest tier, through
  interrupt armor; the threat siphons (Code Red, Nano Spike, Portable Black Hole); Tactical Retreat's threat drop.
  Intimidate's threat match has its own tests (`IntimidateThreatTest`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @lead 100_000

  @warrior 1
  @engineer 2
  @stalker 5

  @code_red 25_819
  @nano_spike 63_137
  @tactical_retreat 23_281
  @relentless_strikes 18_309

  # {ability, class, the press (a Spell4Base or a Spell4), :taunt or :intimidate}
  @taunts [
    {"Plasma Blast, tier 1", @warrior, 18_569, :taunt},
    {"Plasma Blast, tier 9", @warrior, {:spell4, 49_864}, :taunt},
    {"Atomic Surge, tier 1", @warrior, 18_578, :intimidate},
    {"Atomic Surge, tier 9", @warrior, {:spell4, 49_532}, :intimidate},
    {"Code Red, tier 1", @engineer, @code_red, :taunt},
    {"Code Red, tier 9", @engineer, {:spell4, 55_095}, :taunt},
    {"Hyper Wave, tier 1", @engineer, 25_472, :intimidate},
    {"Hyper Wave, tier 9", @engineer, {:spell4, 54_931}, :intimidate},
    {"Reaver, tier 1", @stalker, 23_704, :taunt},
    {"Reaver, tier 9", @stalker, {:spell4, 59_789}, :taunt},
    {"Razor Storm, tier 1", @stalker, 23_892, :intimidate}
  ]

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  for {name, class, press, kind} <- @taunts do
    test "#{name}: the creature attacks the caster, through interrupt armor", ctx do
      {leader, caster, npc} = fight(ctx, unquote(class), interrupt_armor: 2)

      cast(ctx.zone, caster, unquote(Macro.escape(press)), npc)

      c =
        eventually(
          fn ->
            c = creature(ctx.zone, npc)

            if taunted_by?(c, caster) and c.ai.target_guid == caster and c.ai.threat_table[caster],
              do: c
          end,
          5_000,
          "the creature did not turn to the caster with the caster on its threat list"
        )

      case unquote(kind) do
        :intimidate -> assert c.ai.threat_table[caster] >= c.ai.threat_table[leader]
        :taunt -> assert c.ai.threat_table[caster] < c.ai.threat_table[leader]
      end
    end
  end

  test "Code Red pulls a creature that was not fighting", ctx do
    engineer = enter(ctx, 2, @engineer, @pos)
    # (passive, a script's flag: it starts no fight by itself)
    npc =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 8.0),
        level: 50,
        health: 1_000_000_000,
        faction: 171
      )

    :ok = Instance.update_creature(ctx.zone, npc, &Map.put(&1, :script_flags, %{passive: true}))
    cast(ctx.zone, engineer, @code_red, npc)

    eventually(
      fn ->
        c = creature(ctx.zone, npc)
        taunted_by?(c, engineer) and c.ai.state == :combat and c.ai.target_guid == engineer
      end,
      3_000,
      "the taunted creature did not attack the Engineer"
    )
  end

  test "Code Red: the two nearest allied players give the Engineer a quarter of their threat, not the bots",
       ctx do
    npc_at = ahead(@pos, 0.0, 4.0)
    engineer = enter(ctx, 2, @engineer, @pos)
    warrior = enter(ctx, 1, @warrior, ahead(npc_at, 0.0, 3.0), yaw: :math.pi())
    second = enter(ctx, 3, @warrior, ahead(@pos, 0.0, -6.0))
    third = enter(ctx, 4, @warrior, ahead(@pos, 0.0, -12.0))
    # Two friendly creatures nearer than any player, as the Engineer's own bots are.
    for d <- [-1.0, -2.0],
        do: spawn_creature(ctx.world_id, ahead(@pos, 0.0, d), level: 50, faction: 166)

    npc = spawn_creature(ctx.world_id, npc_at, level: 50, health: 1_000_000_000)

    cast(ctx.zone, engineer, @code_red, npc)

    eventually(
      fn -> transfers(ctx.zone, warrior) == [{engineer, 0.25}] end,
      3_000,
      "the Warrior got no Code Red buff"
    )

    assert transfers(ctx.zone, second) == [{engineer, 0.25}]
    assert transfers(ctx.zone, third) == []
    assert transfers(ctx.zone, engineer) == []

    before = creature(ctx.zone, npc)
    given0 = Map.get(before.ai.threat_table, engineer, 0)
    kept0 = Map.get(before.ai.threat_table, warrior, 0)

    cast(ctx.zone, warrior, @relentless_strikes, npc)

    after_ =
      eventually(
        fn ->
          c = creature(ctx.zone, npc)
          if Map.get(c.ai.threat_table, engineer, 0) > given0, do: c
        end,
        3_000,
        "none of the Warrior's threat reached the Engineer"
      )

    given = after_.ai.threat_table[engineer] - given0
    kept = after_.ai.threat_table[warrior] - kept0
    assert_in_delta given / (given + kept), 0.25, 0.02
  end

  for {name, class, press, share} <- [
        {"Nano Spike", @stalker, @nano_spike, 0.02},
        {"Portable Black Hole, tier 5", @engineer, {:spell4, 88_138}, 0.05}
      ] do
    test "#{name}: an ally who hits the marked creature gives the caster a share of their threat",
         ctx do
      npc_at = ahead(@pos, 0.0, 4.0)
      caster = enter(ctx, 2, unquote(class), @pos)
      warrior = enter(ctx, 1, @warrior, ahead(npc_at, 0.0, 3.0), yaw: :math.pi())
      npc = spawn_creature(ctx.world_id, npc_at, level: 50, health: 1_000_000_000)

      cast(ctx.zone, caster, unquote(Macro.escape(press)), npc)

      eventually(
        fn ->
          Enum.any?(
            Map.values(Map.get(creature(ctx.zone, npc), :auras, %{})),
            &(&1[:proc] != nil)
          )
        end,
        3_000,
        "the creature was not marked"
      )

      cast(ctx.zone, warrior, @relentless_strikes, npc)

      eventually(
        fn -> match?([{^caster, _}], transfers(ctx.zone, warrior)) end,
        2_000,
        "hitting the marked creature gave the ally no threat transfer"
      )

      [{_, share}] = transfers(ctx.zone, warrior)
      assert_in_delta share, unquote(share), 0.001
    end
  end

  # The tooltips print each tier's share: 25% at tier 1, 45% at tier 5, 65% at tier 9 (41602, 56090, 56094).
  for {tier, spell, share} <- [{5, 55_091, 0.45}, {9, 55_095, 0.65}] do
    test "Code Red, tier #{tier}: an ally hands over #{round(share * 100)}% of their threat",
         ctx do
      npc_at = ahead(@pos, 0.0, 4.0)
      engineer = enter(ctx, 2, @engineer, @pos)
      ally = enter(ctx, 1, @warrior, ahead(@pos, 0.0, -6.0))
      npc = spawn_creature(ctx.world_id, npc_at, level: 50, health: 1_000_000_000)
      cast(ctx.zone, engineer, {:spell4, unquote(spell)}, npc)

      eventually(
        fn ->
          match?(
            [{^engineer, s}] when abs(s - unquote(share)) < 0.001,
            transfers(ctx.zone, ally)
          )
        end,
        3_000,
        "the ally's Code Red buff does not transfer the tooltip's share"
      )
    end
  end

  # "Increase Threat generation by N%" for 6 s: 1% at tier 1, 9% at tier 9 (rows 178272 and 178280).
  for {tier, spell, percent} <- [{1, 41_275, 1}, {9, 54_931, 9}] do
    test "Hyper Wave, tier #{tier}: the Engineer generates #{percent}% more threat", ctx do
      {_leader, engineer, npc} = fight(ctx, @engineer, [])
      before = threat_multiplier(ctx.zone, engineer)
      cast(ctx.zone, engineer, {:spell4, unquote(spell)}, npc)

      eventually(
        fn ->
          abs(threat_multiplier(ctx.zone, engineer) - before - unquote(percent) / 100) < 0.0001
        end,
        3_000,
        "Hyper Wave did not raise the Engineer's threat generation"
      )
    end
  end

  # (43189 "Landing a Taunt or Intimidate grants you a ... absorb", 57446 "... applies a Blunder", 82021
  # "Casting a Taunt or Intimidate grants a Defense")
  for {what, passive, buff, on} <- [
        {"the Engineer's absorb AMP", 43_189, 43_190, :caster},
        {"Dirty Tricks", 57_446, 57_449, :creature},
        {"the Fearless rune", 82_021, 82_022, :caster}
      ],
      {name, press} <- [{"a Taunt", @code_red}, {"an Intimidate", 25_472}] do
    test "#{what} answers #{name}", ctx do
      {_leader, engineer, npc} = fight(ctx, @engineer, [])
      cast(ctx.zone, engineer, {:spell4, unquote(passive)}, engineer)

      eventually(
        fn -> unquote(passive) in aura_spells(ctx.zone, engineer) end,
        3_000,
        "the passive is not on the Engineer"
      )

      refute unquote(buff) in aura_spells(ctx.zone, engineer)
      cast(ctx.zone, engineer, unquote(press), npc, 2)
      holder = if unquote(on) == :caster, do: engineer, else: npc

      eventually(
        fn -> unquote(buff) in aura_spells(ctx.zone, holder) end,
        3_000,
        "nothing came of landing #{unquote(name)}"
      )

      if unquote(passive) == 57_446 do
        attacker = BezgelorWorld.Spell.Unit.from_creature(creature(ctx.zone, npc))
        assert_in_delta attacker.deflected_chance, 0.15, 0.001
      end
    end
  end

  test "Tactical Retreat drops the Stalker from the creatures within 10 m at once, stealthed or not",
       ctx do
    {leader, stalker, near} = fight(ctx, @stalker, [])
    far = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 40.0), level: 50, health: 1_000_000_000)

    for g <- [leader, stalker],
        do: {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, far, g, 10)

    {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, near, stalker, 2 * @lead)

    # The threat actions alone, so that the stealth that follows cannot be what cleared the list.
    {world, instance} = ctx.zone
    test = self()

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      {:noreply, state} =
        Instance.handle_cast(
          {:cast_spell, stalker,
           %{spell4_base_id: @tactical_retreat, target_id: stalker, client_cast_id: 1}},
          state
        )

      # The press, then the threat drop it casts.
      state = Enum.reduce([38_912, 34_298], state, &execute(&2, stalker, &1))

      send(test, {:creatures, state.zone_creatures.creatures})
      state
    end)

    assert_received {:creatures, creatures}

    refute Map.has_key?(creatures[near].ai.threat_table, stalker),
           "the near creature kept the Stalker on its list"

    assert Map.has_key?(creatures[near].ai.threat_table, leader)

    assert Map.has_key?(creatures[far].ai.threat_table, stalker),
           "a creature out of the 10 m forgot the Stalker"
  end

  defp execute(state, guid, spell4_id) do
    ids =
      for {cast_id, cast} <- state.player_info[guid].caster.pending,
          cast.spell4.id == spell4_id,
          do: cast_id

    assert ids != [], "no cast of #{spell4_id} is under way"

    Enum.reduce(ids, state, fn cast_id, state ->
      {:noreply, state} = Instance.handle_info({:spell_execute, guid, cast_id}, state)
      state
    end)
  end

  # A creature fighting `leader`, who has @lead threat; the caster is in front of it and not on its list.
  defp fight(ctx, class, opts) do
    npc_at = ahead(@pos, 0.0, 4.0)
    leader = enter(ctx, 1, @warrior, @pos)
    caster = enter(ctx, 2, class, ahead(npc_at, 0.0, 4.0), yaw: :math.pi())
    npc = spawn_creature(ctx.world_id, npc_at, [level: 50, health: 1_000_000_000] ++ opts)
    {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, npc, leader, @lead)
    {leader, caster, npc}
  end

  defp enter(ctx, id, class, at, opts \\ []),
    do:
      enter_player(
        ctx.zone,
        id,
        [class: class, position: at, level: 50, health: 100_000_000, report: false] ++ opts
      )

  defp transfers(zone, guid),
    do: Auras.threat_transfers(Map.get(zone_state(zone).player_info[guid], :auras) || %{})

  defp threat_multiplier(zone, guid) do
    auras = Map.values(Map.get(zone_state(zone).player_info[guid], :auras) || %{})
    BezgelorWorld.Spell.PropertyModifiers.apply(%{132 => 1.0}, auras, 50)[132]
  end

  defp aura_spells(zone, guid) do
    unit = zone_state(zone).player_info[guid] || creature(zone, guid)
    for {_, aura} <- Map.get(unit, :auras) || %{}, do: aura.spell4_id
  end

  defp taunted_by?(c, caster) do
    now = System.monotonic_time(:millisecond)

    Enum.any?(Map.values(Map.get(c, :auras, %{})), fn a ->
      a[:cc_state] == 13 and a.caster_guid == caster and not Auras.expired?(a, now)
    end)
  end
end
