defmodule BezgelorWorld.Spell.CooldownBuffTimeTest do
  @moduledoc """
  The time ServerSpellGo gives a ModifySpellCooldown (73) entry, read back from the packet. The client times a buff
  by the longest entry of its spell on the unit, and -1 is "until removed", a buff without a timer
  (docs/research/2026-12-06-buff-time.md).

    * A row with a durationTime has that time, whatever its mode.
    * A row that lasts until removed (flags 0x2) has -1.
    * An instant row has 0, alone or beside a buff: with a time the client would keep it for that long
      (docs/research/2026-12-28-instant-cut-beside-buff.md). The buff has the time of its other rows.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraPackets, Auras, Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode

  @cooldown 73
  @guid 0x2000_0001

  # Inspirational Charge's Empower (Esper): a ModifySpell row and two cooldown rows of 5 s.
  @empower 57_753
  # Rapid Fire's surged first tap (Spellslinger): a Fluff row of 1 s, a reset of group 212 for 8 s.
  @rapid_fire 76_834
  # Fusion Probe's marker (Medic): 4 s below its last tier.
  @fusion_marker 88_570
  # Neutralize's debuff (Stalker): a cost row of 8 s, an instant 2 s off Punish.
  @neutralize 58_664
  # The client's test spell "Reduces 29212 by 30 seconds": one instant row.
  @instant_alone 29_214
  # Stealth Mastery (Stalker AMP): one cooldown row, until removed.
  @stealth_mastery 59_417
  # Technician (Engineer rune set): two rows that set the cooldowns of a spell group, until removed.
  @technician 82_687

  describe "the entries of ServerSpellGo" do
    test "a lasting cooldown row has its own time, and so has the buff" do
      assert times(@empower) == %{208_792 => 5_000, 227_592 => 5_000, 227_593 => 5_000}
      assert times(@rapid_fire) == %{222_804 => 1_000, 227_596 => 8_000}
      assert %{231_894 => 4_000, 231_954 => 4_000} = marker = times(@fusion_marker)
      assert marker |> Map.values() |> Enum.max() == 4_000
    end

    test "every cooldown row with a duration has it, whatever its selector and mode" do
      rows = for row <- cooldown_rows(), duration(row) > 0, ungated?(row), do: row
      assert length(rows) > 30

      assert rows |> Enum.map(&Map.get(&1, :dataBits02, 0)) |> Enum.uniq() |> Enum.sort() == [
               0,
               2,
               3
             ]

      # (nil: an entry with no time of its own, which goes out as -1)
      sent =
        for row <- rows, {:ok, spell4} <- [Store.get(:spells, row.spellId)] do
          {row.spellId, row.id, duration(row), landed(row, spell4)}
        end

      assert length(sent) > 25
      assert Enum.reject(sent, fn {_, _, duration, time} -> time == duration end) == []
    end

    test "a cooldown row that lasts until removed has -1" do
      assert times(@stealth_mastery) == %{142_298 => -1}
    end

    test "an instant cut has 0, alone and beside a buff, which keeps its own time" do
      assert %{140_721 => 8_000, 231_055 => 0} = times(@neutralize)
      assert @instant_alone |> times() |> Map.values() == [0]

      {:ok, spell4} = Store.get(:spells, @neutralize)
      cut = Enum.find(Store.get_spell4_effects(@neutralize), &(&1.id == 231_055))
      assert duration(cut) == 0
      refute Enum.any?(land(cut, spell4), &match?({:apply_aura, _, _}, &1))
    end
  end

  describe "the end of the buff" do
    test "a cast is not taken off the client before its cooldown row has run out" do
      {auras, _go} = cast(@rapid_fire)

      {auras, events} = Auras.expire(auras, 1_500)
      assert for({:removed, aura, :expired} <- events, do: aura.effect_id) == [222_804]
      assert AuraPackets.for_events(@guid, events, auras) == []

      {auras, events} = Auras.expire(auras, 9_000)
      assert auras == %{}

      assert [{:server_spell_buff_remove_single, _}] =
               AuraPackets.for_events(@guid, events, auras)
    end

    test "a row that sets a cooldown is held for the client alone: no cooldown that starts reads it" do
      {auras, _go} = cast(@rapid_fire)
      held = auras |> Map.values() |> Enum.find(&(&1.effect_id == 227_596))
      assert held.duration == 8_000
      assert Auras.cooldown_mods(auras) == []
    end

    test "a row that sets a cooldown until removed is not held as a buff" do
      rows = Store.get_spell4_effects(@technician)

      assert Enum.map(rows, &{&1.effectType, &1.dataBits02, &1.flags, duration(&1)}) == [
               {73, 3, 2, 0},
               {73, 3, 2, 0}
             ]

      {auras, _go} = cast(@technician)
      assert for({_, aura} <- auras, do: {aura.effect_id, aura.duration}) == []
      assert times(@technician) == %{217_637 => -1, 217_640 => -1}
    end
  end

  defp cooldown_rows do
    for row <- Store.list(:spell4_effects), Map.get(row, :effectType) == @cooldown, do: row
  end

  defp duration(row), do: Map.get(row, :durationTime) || 0

  defp ungated?(row), do: (Map.get(row, :prerequisiteIdCasterApply) || 0) == 0

  # The time a row's own entry gets, run alone on its caster.
  defp landed(row, spell4) do
    {[%{effects: [entry]}], _, _} = run_row(row, spell4)
    Map.get(entry, :time_remaining)
  end

  defp land(row, spell4), do: row |> run_row(spell4) |> elem(1)

  defp run_row(row, spell4) do
    targets = [%{flags: 1, unit: player(), effects: []}]
    Caster.run_effect(row, spell4, player(), {targets, [], []}, world(), %{})
  end

  defp times(spell4_id) do
    {_auras, go} = cast(spell4_id)
    [%{unit_id: @guid, effects: effects}] = Enum.filter(go.targets, &(&1.unit_id == @guid))
    Map.new(effects, &{&1.spell4_effect_id, &1.time_remaining})
  end

  # The spell cast on its caster: the auras it left there (put on at 0) and its decoded ServerSpellGo.
  defp cast(spell4_id) do
    request = request(spell4_id)
    {caster, actions} = Caster.cast(Caster.new(), request, player(), 0, world())
    assert {:schedule, delay, id} = List.keyfind(actions, :schedule, 0)
    {_caster, actions} = Caster.execute(caster, id, player(), delay, world())
    assert {:to_all, :server_spell_go, go} = List.keyfind(actions, :server_spell_go, 1)

    auras =
      for {:apply_aura, @guid, aura} <- actions, reduce: Auras.new() do
        auras -> auras |> Auras.add(aura, 0) |> elem(0)
      end

    {auras, SpellPacketDecode.go(go)}
  end

  # The surged tap is what the ability's own press casts (under Spell Surge's buff, `player/0`).
  defp request(@rapid_fire), do: %{spell4_base_id: 21_056}
  defp request(spell4_id), do: %{spell4_id: spell4_id, user_initiated: false}

  defp player do
    %{
      guid: @guid,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      properties: PlayerProperties.base(7, 50),
      alive?: true,
      in_combat?: true,
      class: 7,
      vitals: %{9 => 100.0},
      abilities: [],
      action_set: [],
      auras: [47_439]
    }
  end

  defp world do
    %{
      units_near: fn _, _ -> [] end,
      unit: fn _ -> nil end,
      random: fn _min, max -> max end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end
end
