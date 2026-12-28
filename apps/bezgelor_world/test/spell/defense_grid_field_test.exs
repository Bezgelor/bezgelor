defmodule BezgelorWorld.Spell.DefenseGridFieldTest do
  @moduledoc """
  The Warrior's Defense Grid (Spell4Base 35526) is a field that stays where it was laid for its 10 s: "granting
  a Defense to allies inside the field", and at tier 8 "Restore 31.75% shield to yourself and party members when
  they enter the field" (Spell4 57685, whose Proxy row 137988 casts 78280 at each unit taken). GitHub #2911.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @warrior 17_211
  @ally 17_212
  @t0 54_475
  @t8 57_685

  @centre {1000.0, 10.0, 1000.0}
  @inside {1003.0, 10.0, 1000.0}
  @outside {1040.0, 10.0, 1000.0}

  setup do
    Persistence.reset(@warrior)
    on_exit(fn -> Persistence.reset(@warrior) end)
    {zone, _world} = start_zone()
    %{zone: zone, warrior: enter_player(zone, @warrior, level: 50, position: @centre)}
  end

  test "tier 8 restores the Warrior and an ally inside at the press, once each", %{
    zone: zone,
    warrior: warrior
  } do
    ally = enter_player(zone, @ally, level: 50, position: @inside)
    Enum.each([warrior, ally], &drain_shield(zone, &1))
    cast(zone, warrior, {:spell4, @t8})

    eventually(fn -> shield(zone, warrior) > 100 and shield(zone, ally) > 100 end)
    first = {shield(zone, warrior), shield(zone, ally)}
    Process.sleep(1_500)

    assert {shield(zone, warrior), shield(zone, ally)} == first,
           "standing in the field restores the shield once"
  end

  test "an ally who walks in later gets the Defense for the time left and, at tier 8, the shield",
       %{zone: zone, warrior: warrior} do
    ally = enter_player(zone, @ally, level: 50, position: @outside)
    drain_shield(zone, ally)
    cast(zone, warrior, {:spell4, @t8})
    eventually(fn -> defenses(zone, warrior, @t8) != [] end)
    Process.sleep(1_000)
    assert shield(zone, ally) == 100
    assert defenses(zone, ally, @t8) == []

    move(zone, ally, @inside)

    eventually(
      fn -> shield(zone, ally) > 100 end,
      2_000,
      "the ally who entered the field got no shield"
    )

    entered = defenses(zone, ally, @t8)
    assert [159, 160, 161] == entered |> Enum.map(& &1.modifier.property) |> Enum.sort()

    [laid | _] = defenses(zone, warrior, @t8)

    assert Enum.all?(entered, &(abs(&1.expires_at - laid.expires_at) <= 100)),
           "the field ends for everyone at once"
  end

  test "who leaves loses the Defense, and gets it and the shield again on coming back", %{
    zone: zone,
    warrior: warrior
  } do
    ally = enter_player(zone, @ally, level: 50, position: @inside)
    drain_shield(zone, ally)
    cast(zone, warrior, {:spell4, @t8})
    eventually(fn -> shield(zone, ally) > 100 end)

    move(zone, ally, @outside)

    eventually(
      fn -> defenses(zone, ally, @t8) == [] end,
      2_000,
      "the Defense stayed on an ally who left the field"
    )

    assert length(defenses(zone, warrior, @t8)) == 3, "the Warrior who stayed keeps it"

    drain_shield(zone, ally)
    move(zone, ally, @inside)
    eventually(fn -> shield(zone, ally) > 100 end, 2_000, "no shield on coming back")
    assert length(defenses(zone, ally, @t8)) == 3
  end

  test "the field stays where it was laid: the Warrior walks out and in, and it never follows them",
       %{zone: zone, warrior: warrior} do
    ally = enter_player(zone, @ally, level: 50, position: @outside)
    drain_shield(zone, warrior)
    drain_shield(zone, ally)
    cast(zone, warrior, {:spell4, @t8})
    eventually(fn -> shield(zone, warrior) > 100 end)
    cooldowns = Instance.spell_state(zone, warrior).cooldowns

    move(zone, warrior, @outside)

    eventually(
      fn -> defenses(zone, warrior, @t8) == [] end,
      2_000,
      "the Defense followed the Warrior out"
    )

    assert defenses(zone, ally, @t8) == [] and shield(zone, ally) == 100,
           "the field followed the Warrior to the ally"

    drain_shield(zone, warrior)
    move(zone, warrior, @centre)

    eventually(
      fn -> shield(zone, warrior) > 100 end,
      2_000,
      "the Warrior who came back got no shield"
    )

    later = Instance.spell_state(zone, warrior).cooldowns
    assert Map.keys(later) == Map.keys(cooldowns)

    assert Enum.all?(later, fn {id, left} -> left < cooldowns[id] end),
           "the field pressed its own cooldown again"
  end

  test "below tier 8 an ally who walks in gets the Defense and no shield; a foe in the field gets nothing",
       %{zone: {world, _} = zone, warrior: warrior} do
    ally = enter_player(zone, @ally, level: 50, position: @outside)
    foe = spawn_creature(world, @inside, level: 50, health: 50_000_000)
    drain_shield(zone, ally)
    cast(zone, warrior, {:spell4, @t0})
    eventually(fn -> defenses(zone, warrior, @t0) != [] end)
    move(zone, ally, @inside)

    eventually(
      fn -> length(defenses(zone, ally, @t0)) == 3 end,
      2_000,
      "the ally who entered got no Defense"
    )

    assert shield(zone, ally) == 100

    refute Enum.any?(
             Map.values(Map.get(creature(zone, foe), :auras, %{})),
             &(&1.spell4_id == @t0)
           )
  end

  test "once its 10 s are over the field is gone, for who walks in too", %{
    zone: zone,
    warrior: warrior
  } do
    ally = enter_player(zone, @ally, level: 50, position: @outside)
    drain_shield(zone, ally)
    cast(zone, warrior, {:spell4, @t8})
    eventually(fn -> defenses(zone, warrior, @t8) != [] end)
    eventually(fn -> defenses(zone, warrior, @t8) == [] end, 12_000)
    move(zone, ally, @inside)
    Process.sleep(1_000)
    assert shield(zone, ally) == 100
    assert defenses(zone, ally, @t8) == []
    eventually(fn -> zone_state(zone).player_info[warrior].caster.finishing == %{} end)
  end

  # Spell4AoeTargetConstraints 391: 10 units, chosen at random.
  test "a full field keeps the ten it took; a place that comes free goes to one who had none",
       %{zone: zone, warrior: warrior} do
    allies =
      for n <- 1..11,
          do: enter_player(zone, @ally + n, level: 50, position: @inside, report: false)

    everyone = [warrior | allies]
    covered = fn -> for guid <- everyone, defenses(zone, guid, @t0) != [], do: guid end
    cast(zone, warrior, {:spell4, @t0})
    eventually(fn -> covered.() != [] end)
    first = covered.()
    assert length(first) == 10
    Process.sleep(1_000)
    assert covered.() == first, "the field took others while its ten stood in it"

    gone = Enum.find(first, &(&1 != warrior))
    move(zone, gone, @outside)

    eventually(
      fn -> gone not in covered.() and length(covered.()) == 10 end,
      2_000,
      "the free place was not taken"
    )

    assert first -- covered.() == [gone]
  end

  defp defenses(zone, guid, spell4_id) do
    for {_id, %{spell4_id: ^spell4_id, modifier: %{property: property}} = aura} <-
          Map.get(zone_state(zone).player_info[guid], :auras, %{}),
        property in [159, 160, 161],
        do: aura
  end

  defp shield(zone, guid), do: PlayerResources.shield(zone_state(zone).player_info[guid])

  # 100 of 1,000, hit just now, so that it does not come back by itself during the test.
  defp drain_shield({world, instance}, guid) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      state
      |> update_in([:player_info, guid, :properties], &Map.put(&1, 41, 1_000.0))
      |> update_in([:player_info, guid], fn info ->
        Map.merge(info, %{
          shield: 100,
          shield_hit_at: System.monotonic_time(:millisecond) + 60_000
        })
      end)
    end)
  end
end
