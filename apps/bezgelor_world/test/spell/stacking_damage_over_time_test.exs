defmodule BezgelorWorld.Spell.StackingDamageOverTimeTest do
  @moduledoc """
  Damage over time that stacks (`Spell.Auras`, `@separate_tick_groups`): each cast ticks by itself, with the damage
  of one, as retail logs show (docs/design/designed-values.md, "Stacking damage over time ticks once for each cast").
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{AuraEffects, AuraPackets, Auras, Caster}
  alias BezgelorWorld.Zone.Instance

  @me 0x2000_0001
  @other 0x2000_0002
  @mob 0x4000_0001

  # {spell, its damage row, tick, duration, cap}
  @devastator {52_313, 123_596, 2_000, 14_000, 2}
  @mortar {77_145, 200_585, 1_000, 4_000, 2}
  @miasma {56_398, 229_638, 1_000, 3_000, 2}
  @storm {61_110, 148_457, 1_000, 7_000, 99}
  @spores {40_509, 89_935, 2_000, 10_000, 3}
  @paroxysm {72_358, 186_457, 1_500, 30_000, 100}

  for {name, data} <- [
        devastator: @devastator,
        mortar: @mortar,
        miasma: @miasma,
        storm: @storm,
        spores: @spores
      ] do
    test "#{name}: two casts tick twice as often, each tick the size of one" do
      {_, _, tick, _, _} = data = unquote(Macro.escape(data))
      {one, _} = Auras.add(%{}, dot(data, 1), 0)
      {two, _} = Auras.add(one, dot(data, 2), 300)

      assert map_size(two) == 2
      single = ticks(one, tick)
      double = ticks(two, tick + 300)
      assert [{^tick, amount}] = single
      assert [{^tick, ^amount}, {at, ^amount}] = double
      assert at == tick + 300
    end
  end

  test "a new cast gives the earlier one its time when the row has a duration of its own, not when a field has" do
    {auras, _} = Auras.add(%{}, dot(@devastator, 1), 0)
    {auras, events} = Auras.add(auras, dot(@devastator, 2), 5_000)
    assert [%{expires_at: 19_000}, %{expires_at: 19_000}] = Map.values(auras)
    assert [{:extended, %{cast_id: 1}, 14_000}, {:added, %{cast_id: 2}}] = events

    # The first keeps the moments of its ticks (2 s, 4 s, ... 18 s), as in the logs.
    assert Enum.count(ticks(auras, 30_000), fn {at, _} -> rem(at, 2_000) == 0 end) == 9

    assert {:server_spell_update_effect_duration, _} =
             update = @mob |> AuraPackets.for_events(events, auras) |> hd()

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(elem(update, 0), elem(update, 1)))

    for data <- [@storm, @miasma] do
      {_, _, _, duration, _} = data
      {auras, _} = Auras.add(%{}, dot(data, 1), 0)
      {auras, events} = Auras.add(auras, dot(data, 2), 500)

      assert auras |> Map.values() |> Enum.map(& &1.expires_at) |> Enum.sort() == [
               duration,
               duration + 500
             ]

      refute Enum.any?(events, &match?({:extended, _, _}, &1))
    end
  end

  test "at the cap a new cast takes the place of the oldest" do
    {auras, _} = Auras.add(%{}, dot(@devastator, 1), 0)
    {auras, _} = Auras.add(auras, dot(@devastator, 2), 1_000)
    {auras, events} = Auras.add(auras, dot(@devastator, 3), 2_000)
    assert auras |> Map.values() |> Enum.map(& &1.cast_id) |> Enum.sort() == [2, 3]
    assert {:removed, %{cast_id: 1}, :replaced} = hd(events)
  end

  test "another caster's copy keeps its own time" do
    {auras, _} = Auras.add(%{}, dot(@devastator, 1), 0)
    {auras, _} = Auras.add(auras, %{dot(@devastator, 2) | caster_guid: @other}, 5_000)
    assert Enum.find(Map.values(auras), &(&1.cast_id == 1)).expires_at == 14_000
  end

  test "each caster of Spores has three of its own on a target" do
    casts = for n <- 1..4, caster <- [@me, @other], do: {caster, n * 10 + rem(caster, 16)}

    auras =
      casts
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {{caster, cast}, i}, auras ->
        {auras, _} = Auras.add(auras, %{dot(@spores, cast) | caster_guid: caster}, i * 100)
        auras
      end)

    # The fourth cast of each took the place of that caster's own first.
    for {caster, last} <- [{@me, 1}, {@other, 2}] do
      mine = for {_, a} <- auras, a.caster_guid == caster, do: a.cast_id
      assert Enum.sort(mine) == for(n <- 2..4, do: n * 10 + last)
    end
  end

  test "Static Paroxysm keeps one series of ticks and counts its stacks" do
    {auras, _} = Auras.add(%{}, dot(@paroxysm, 1), 0)
    {auras, _} = Auras.add(auras, dot(@paroxysm, 2), 300)
    assert [%{stacks: 2, cast_id: 2}] = Map.values(auras)
  end

  test "two of Unsteady Miasma's fields weaken a foe once" do
    weaken = fn cast ->
      %{
        effect_unique_id: 100 + cast,
        effect_id: 229_646,
        spell4_id: 56_398,
        type: 151,
        cc_state: nil,
        caster_guid: @me,
        cast_id: cast,
        duration: 3_000,
        personal_mod: %{code: 3, multiplier: 0.8}
      }
    end

    {auras, _} = Auras.add(%{}, weaken.(1), 0)
    {auras, _} = Auras.add(auras, weaken.(2), 500)
    assert map_size(auras) == 2
    assert [%{multiplier: 0.8, expires_at: 3_500}] = Auras.personal_mods(auras)
  end

  test "a second Telekinetic Storm on a creature lies beside the first, and both tick" do
    # The storm's 7 s are the ticks of the tests above. Here it lasts 10 minutes, so that a server process that stands
    # still for longer than 7 s does not end the first before the second is seen.
    last_long(32_834)
    {zone, world} = start_zone()
    pos = {1000.0, 10.0, 1000.0}
    player = enter_player(zone, 9_471, position: pos, class: 3, level: 20)
    mob = spawn_creature(world, ahead(pos, 0.0, 4.0), health: 1_000_000, level: 20)
    :ok = Instance.update_creature(zone, mob, &Map.put(&1, :auto_attack, false))

    storms = fn ->
      zone
      |> creature(mob)
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.filter(&match?(%{periodic: %{effect: %{effectType: 8}}}, &1))
    end

    for n <- 1..2 do
      # (past the global cooldown of the first cast)
      if n > 1, do: Process.sleep(1_500)
      for vital <- 0..30, do: Instance.change_vital(zone, player, vital, 1_000)

      assert :ok =
               Instance.cast_spell(zone, player, %{
                 spell4_id: 32_814,
                 target_id: mob,
                 client_cast_id: n
               })

      assert looked_for(fn -> length(storms.()) == n end),
             "storm #{n} did not land beside the others: #{inspect(storms.())}"
    end

    assert looked_for(fn -> Enum.all?(storms.(), &(&1.next_tick_at > &1.applied_at + 1_000)) end),
           "a storm did not tick: #{inspect(storms.())}"

    assert [%{spell4_id: 32_834, stacks: 1}, %{spell4_id: 32_834, stacks: 1}] = storms.()
    assert creature(zone, mob).entity.health < 1_000_000
    assert_consistent(zone)
  end

  # Is it so at one of 80 looks, 50 ms apart? By the count and not by the clock: a pause of the whole process costs one.
  defp looked_for(fun),
    do: Enum.any?(1..80, fn _ -> fun.() or (Process.sleep(50) && false) end)

  defp last_long(spell4_id) do
    table = :bezgelor_data_spells
    [{^spell4_id, spell}] = before = :ets.lookup(table, spell4_id)
    :ets.insert(table, {spell4_id, %{spell | duration: 600_000}})
    on_exit(fn -> :ets.insert(table, before) end)
  end

  # The aura the real damage row puts on the creature, from cast `cast`.
  defp dot({spell_id, row, _, _, _}, cast) do
    {:ok, spell} = Store.get(:spells, spell_id)
    {:ok, effect} = Store.get(:spell4_effects, row)
    caster = %{guid: @me, type: :player, faction: 166, level: 50}
    entry = %{unit: foe(), flags: Map.get(effect, :targetFlags, 2), effects: []}

    assert {_, [{:apply_aura, @mob, aura}], []} =
             Caster.run_effect(
               AuraEffects.bounded(effect, spell),
               spell,
               caster,
               {[entry], [], []},
               %{effect_id: fn -> cast end}
             )

    Map.put(aura, :cast_id, cast)
  end

  defp foe do
    %{
      guid: @mob,
      type: :creature,
      entity_type: 0,
      faction: 171,
      alive?: true,
      health: 1_000_000,
      max_health: 1_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      level: 50
    }
  end

  # The damage `auras` deals up to `until`, `{ms, amount}` a tick, with fixed rolls.
  defp ticks(auras, until) do
    Enum.reduce(0..until//100, {auras, []}, fn now, {auras, seen} ->
      {auras, due} = Auras.advance_ticks(auras, now)
      {auras, _} = Auras.expire(auras, now)

      dealt =
        for aura <- due,
            {:damage, @mob, amount, _} <- Caster.periodic_tick(aura, foe(), random: &uncritical/2),
            do: {now, amount}

      {auras, seen ++ dealt}
    end)
    |> elem(1)
  end

  defp uncritical(95, 103), do: 100
  defp uncritical(_low, high), do: high - 1
end
