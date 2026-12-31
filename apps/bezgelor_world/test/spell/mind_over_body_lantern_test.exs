defmodule BezgelorWorld.Spell.MindOverBodyLanternTest do
  @moduledoc """
  Tier 8 of the Esper's Mind Over Body (Spell4 54904, tooltip 507794): "Summons a Spectral Lantern at your target which grants a
  Bastion: Increases Incoming Healing ... for 6s". Its field 54912 has a unit of its own, 33854 "Spectral Lantern", and an 8 m
  circle (TelegraphDamage 1392) drawn on it. In retail logs (581 lanterns) it stood where the ally was healed for 6 s, and an ally had the
  buff 94% of the time within 7 m of one and 3% beyond 11 m.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.GroundField
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @moduletag timeout: 120_000

  @esper 17_411
  @ally 17_420
  @t8 54_904
  @field 54_912
  @caster_field 71_011
  @lantern 33_854
  @incoming_healing 163
  @here {1000.0, 10.0, 1000.0}
  @healed_at {1000.0, 10.0, 1015.0}

  setup do
    {zone, world} = start_zone()

    esper =
      enter_player(zone, @esper,
        class: 3,
        level: 50,
        health: 100_000,
        position: @here,
        report: false
      )

    {:ok, zone: zone, world: world, esper: esper}
  end

  # `east` metres to the side of where the ally is healed.
  defp aside(east), do: put_elem(@healed_at, 0, 1000.0 + east)

  defp ally(zone, n, position, report \\ false),
    do: enter_player(zone, @ally + n, level: 50, position: position, report: report)

  defp buff(zone, guid, spell4_id \\ @field) do
    held = zone_state(zone).player_info[guid] || creature(zone, guid)

    for {_id, %{spell4_id: ^spell4_id, modifier: %{property: @incoming_healing}} = aura} <-
          Map.get(held, :auras, %{}),
        do: aura
  end

  defp has?(zone, guid), do: buff(zone, guid) != []

  defp lanterns(zone) do
    for {guid, %{entity: %{creature_id: @lantern, position: position}}} <-
          zone_state(zone).zone_creatures.creatures,
        do: {guid, position}
  end

  defp heal(zone, esper, target, n \\ 1) do
    before = length(lanterns(zone))
    cast(zone, esper, {:spell4, @t8}, target, n)
    eventually(fn -> length(lanterns(zone)) > before end, 4_000, "no lantern was set down")
  end

  test "of the fields only tier 8's at the healed unit sets down a unit of its own" do
    placed? = fn id ->
      {:ok, spell4} = Store.get(:spells, id)
      GroundField.placed_at_target?(spell4)
    end

    assert placed?.(@field)

    # The Esper's own, Defense Grid, Energy Auger's speed, Nerve Induction and Rejuvenator (which ticks).
    for id <- [@caster_field, 54_475, 82_830, 88_169, 40_664],
        do: refute(placed?.(id), "Spell4 #{id}")
  end

  test "the lantern stays where the ally was healed: who leaves loses the buff, who comes has it for the time left",
       %{zone: zone, esper: esper} do
    healed = ally(zone, 1, @healed_at)
    beside = ally(zone, 2, aside(5.0))
    comes = ally(zone, 3, aside(20.0))
    heal(zone, esper, healed)
    laid = System.monotonic_time(:millisecond)
    assert [{lantern, @healed_at}] = lanterns(zone)

    eventually(
      fn -> has?(zone, healed) and has?(zone, beside) end,
      1_000,
      "an ally in the lantern's light has no buff"
    )

    refute has?(zone, comes)
    [%{expires_at: ends}] = buff(zone, beside)

    move(zone, healed, aside(-20.0))
    move(zone, comes, aside(-3.0))

    eventually(
      fn -> not has?(zone, healed) end,
      1_000,
      "the healed ally walked off with the buff"
    )

    eventually(fn -> has?(zone, comes) end, 1_000, "the ally who came into the light got no buff")
    [%{expires_at: later}] = buff(zone, comes)
    assert_in_delta later, ends, 100
    assert [{^lantern, @healed_at}] = lanterns(zone), "the lantern moved"

    move(zone, healed, aside(2.0))
    eventually(fn -> has?(zone, healed) end, 1_000, "the healed ally came back and got no buff")

    eventually(fn -> lanterns(zone) == [] end, 8_000, "the lantern stays for ever")
    assert_in_delta System.monotonic_time(:millisecond) - laid, 6_000, 700

    eventually(
      fn -> not Enum.any?([healed, beside, comes], &has?(zone, &1)) end,
      500,
      "the buff outlasts the lantern"
    )
  end

  test "it goes on burning when the Esper walks off, and gives a foe nothing", %{
    zone: zone,
    world: world,
    esper: esper
  } do
    healed = ally(zone, 1, @healed_at)
    foe = spawn_creature(world, aside(2.0), level: 50, health: 1_000_000)
    heal(zone, esper, healed)
    eventually(fn -> has?(zone, healed) end, 1_000)
    move(zone, esper, {1060.0, 10.0, 1000.0})
    Process.sleep(1_000)
    assert [{_, @healed_at}] = lanterns(zone)
    assert has?(zone, healed)
    refute has?(zone, foe)
  end

  test "an ally in two lanterns who leaves the later one keeps the buff of the first", %{
    zone: zone,
    esper: esper
  } do
    healed = ally(zone, 1, @healed_at)
    heal(zone, esper, healed)
    move(zone, healed, aside(8.0))
    heal(zone, esper, healed, 2)
    assert length(lanterns(zone)) == 2
    Process.sleep(600)
    # 7 m from the first, 15 m from the second.
    move(zone, healed, aside(-7.0))
    Process.sleep(700)
    assert has?(zone, healed), "the later lantern took the buff of the first with it"
    move(zone, healed, aside(-20.0))
    eventually(fn -> not has?(zone, healed) end, 1_000, "the ally out of both kept the buff")
  end

  test "an Esper who heals themself has one lantern, where they stood, and loses the buff on leaving it",
       %{zone: zone, esper: esper} do
    heal(zone, esper, esper)
    eventually(fn -> has?(zone, esper) end, 1_000)
    Process.sleep(200)
    assert [{_, @here}] = lanterns(zone)
    assert buff(zone, esper, @caster_field) == []
    move(zone, esper, {1000.0, 10.0, 980.0})
    eventually(fn -> not has?(zone, esper) end, 1_000, "the Esper walked off with the buff")
  end

  # Row 181738 casts a second field (71011) at the Esper, of the same stack group (1549) and a lower priority (0 to 900) than
  # 54912, which has just put its look on them for 1 s (row 181739): its buff is refused. Retail logs show none either.
  test "an Esper out of the lantern's reach has no buff and no lantern of their own", %{
    zone: zone,
    esper: esper
  } do
    healed = ally(zone, 1, @healed_at)
    heal(zone, esper, healed)
    eventually(fn -> has?(zone, healed) end, 1_000)

    for _ <- 1..15 do
      assert buff(zone, esper, @caster_field) == [] and not has?(zone, esper)
      Process.sleep(100)
    end

    assert [{_, @healed_at}] = lanterns(zone)
  end

  test "the tiers below 8 set down none", %{zone: zone, esper: esper} do
    healed = ally(zone, 1, @healed_at)

    for {id, n} <- Enum.with_index([32_820, 54_900, 54_903], 1) do
      cast(zone, esper, {:spell4, id}, healed, n)
      Process.sleep(1_800)
      assert lanterns(zone) == [], "Spell4 #{id}"
      refute has?(zone, healed), "Spell4 #{id}"
    end
  end

  test "the client is given the lantern before the field that names it, and is told when it goes",
       %{zone: zone, esper: esper} do
    healed = ally(zone, 1, @healed_at, true)
    flush_sent()
    heal(zone, esper, healed)
    [{lantern, _}] = lanterns(zone)
    sent = collect(7_500, @ally + 1)

    created =
      Enum.find_index(
        sent,
        &match?({:server_entity_create, <<^lantern::little-32, _::binary>>}, &1)
      )

    starts =
      for {{:server_spell_start, bin}, at} <- Enum.with_index(sent),
          s = Decode.start(bin),
          s.spell4_id == @field,
          do: {at, s}

    assert is_integer(created), "the client was not sent the lantern"
    assert [{at, start}] = starts
    assert created < at, "the field came before its unit"
    assert start.primary_target_id == lantern
    assert start.field_position == @healed_at

    gos =
      for {:server_spell_go, bin} <- sent,
          g = Decode.go(bin),
          g.server_unique_id == start.server_unique_id,
          do: g

    assert [%{targets: targets} | _] = gos
    assert Enum.any?(targets, &(&1.unit_id == healed))

    assert Enum.any?(
             sent,
             &match?({:server_entity_destroy, <<^lantern::little-32, _::binary>>}, &1)
           )
  end
end
