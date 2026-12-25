defmodule BezgelorWorld.Spell.FieldProbesBeaconTest do
  @moduledoc """
  Field Probes' friendly field (Spell4 41404 and its tiers) gives Beacon to allies, beside the Wound its hostile field
  (55046) gives to foes (GitHub #2911, #2588). The field names Beacon only as the spell each tick casts (dataBits01);
  read from dataBits00 it was Spell4 0, whose rows harm, so the friendly field took foes
  (`BezgelorWorld.Spell.AoeTargets.disposition/1`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.AoeTargets
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  # {the press, its friendly field, Beacon, Wound}
  @t0 {41_398, 41_404, 77_068, 77_085}
  @t4 {60_441, 60_457, 77_072, 77_089}
  # The friendly fields whose ticks give Beacon alone: tiers 1 to 8 of the data, T0 to T7 in the game.
  @buff_fields [41_404 | Enum.to_list(60_454..60_460)]
  @incoming_healing 163

  defp auras(zone, guid),
    do: zone_state(zone).player_info[guid] |> Map.get(:auras, %{}) |> Map.values()

  defp creature_auras(zone, guid),
    do: zone |> creature(guid) |> Map.get(:auras, %{}) |> Map.values()

  defp ids(auras), do: auras |> Enum.map(& &1.spell4_id) |> Enum.uniq()

  # The row of a field that ticks (its Fluff row is on the unit the press aimed at, whoever that is).
  defp ticking(auras), do: for(%{periodic: %{kind: :proxy}} = aura <- auras, do: aura.spell4_id)

  defp disposition(id) do
    {:ok, spell4} = Store.get(:spells, id)
    AoeTargets.disposition(spell4)
  end

  # A Medic, a foe 3 m ahead, an ally 1 m beside the foe and another 40 m from it; the press at the foe.
  defp press(spell4_id) do
    {zone, world} = start_zone()
    id = 5_200_000 + System.unique_integer([:positive])
    medic = enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
    {x, y, z} = at = ahead(@pos, 0.0, 3.0)

    near =
      enter_player(zone, id + 1,
        class: 4,
        level: 50,
        position: {x + 1.0, y, z},
        health: 1_000_000
      )

    far =
      enter_player(zone, id + 2,
        class: 4,
        level: 50,
        position: {x + 40.0, y, z},
        health: 1_000_000
      )

    foe = spawn_creature(world, at, health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    cast(zone, medic, {:spell4, spell4_id}, foe)
    %{zone: zone, medic: medic, near: near, far: far, foe: foe}
  end

  for {name, spells, bonus} <- [{"T0", @t0, 1.1}, {"T4", @t4, 1.14}] do
    test "#{name}: Beacon is on the Medic and the ally in the field, Wound on the foe, neither on an ally outside" do
      {press, field, beacon, wound} = unquote(Macro.escape(spells))
      %{zone: zone, medic: medic, near: near, far: far, foe: foe} = press(press)

      eventually(
        fn -> wound in ids(creature_auras(zone, foe)) end,
        3_000,
        "the hostile field put no Wound on the foe"
      )

      for {who, guid} <- [{"the ally", near}, {"the Medic", medic}] do
        eventually(
          fn -> beacon in ids(auras(zone, guid)) end,
          3_000,
          "the friendly field put no Beacon on #{who} in it"
        )
      end

      assert %{duration: 4_000, modifier: %{percentage: percentage}} =
               Enum.find(
                 auras(zone, near),
                 &(&1.spell4_id == beacon and
                     match?(%{property: @incoming_healing}, &1[:modifier]))
               )

      assert_in_delta percentage, unquote(bonus), 0.011
      refute wound in ids(auras(zone, near))
      refute beacon in ids(creature_auras(zone, foe))
      refute field in ticking(creature_auras(zone, foe)), "the friendly field took the foe"
      refute beacon in ids(auras(zone, far)), "Beacon went to an ally out of the field"
    end
  end

  test "every field whose ticks give Beacon alone is for allies, and every hostile field for foes" do
    assert Enum.reject(@buff_fields, &(disposition(&1) == :allies)) == []
    assert Enum.reject([55_046 | Enum.to_list(60_462..60_469)], &(disposition(&1) == :foes)) == []
  end

  test "a periodic Proxy that does other than put a buff on allies is read as before" do
    # A scripted signal (74748), a push and a haste, one of them for foes (73272), a proc alone (76596).
    for id <- [74_748, 73_272, 76_596], do: assert(disposition(id) == :foes, "spell #{id}")
  end
end
