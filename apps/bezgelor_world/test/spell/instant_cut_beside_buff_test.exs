defmodule BezgelorWorld.Spell.InstantCutBesideBuffTest do
  @moduledoc """
  An instant cooldown change (ModifySpellCooldown, type 73, no duration) of a spell that also leaves a buff, as
  ServerSpellGo tells it. The client keeps such a row on its list of lasting cooldown changes when the entry has a time
  (WildStar64.exe 0x14046b812), and then changes the cooldowns that start later too (0x14046a890) and a running ability
  recharge by every copy on the list (0x1405a75c7). With a time of 0 it changes what runs, once, as the server does.
  The buff takes its time from its other rows (docs/research/2026-12-06-buff-time.md).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode

  @cooldown 73
  @guid 0x2000_0001

  # {ability, spell, its instant cut, the row that times the buff, that time, class}
  @buffs [
    {"Decimate after a deflect (Stalker)", 70_635, 231_551, 179_702, 5_000, 5},
    {"Analyze Weakness, Tiers 5 to 9 (Stalker)", 88_387, 231_542, 231_543, 4_000, 5},
    {"Neutralize's debuff (Stalker)", 58_664, 231_055, 140_721, 8_000, 5},
    {"Rive after Menacing Strike (Warrior)", 88_014, 230_418, 230_421, 5_000, 1},
    {"Bolstering Strike, Tier 8 (Warrior)", 83_046, 218_758, 218_757, 10_000, 1},
    {"Regenerative Pulse (Spellslinger)", 78_082, 204_582, 204_584, 5_000, 7},
    {"Well of Power (rune set)", 82_401, 216_816, 221_465, 6_000, 7},
    {"Frost Snap (Spellslinger AMP)", 57_228, 136_460, 211_137, 1_000, 7},
    {"Atomize, Tier 4 (Medic)", 54_913, 210_247, 130_891, 5_000, 4},
    {"Disabler (PvP gadget)", 64_957, 161_961, 161_959, 5_000, 1}
  ]

  for {name, spell4_id, cut, buff, ms, class} <- @buffs do
    test "#{name}: the cut has 0, the buff its #{ms} ms" do
      times = times(unquote(spell4_id), unquote(class))
      assert %{unquote(cut) => 0, unquote(buff) => unquote(ms)} = times
      assert times |> Map.values() |> Enum.max() == unquote(ms)
    end
  end

  test "every spell with an instant cut: 0 for the cut, and the buff keeps a time where it had one" do
    sent =
      for {spell4_id, cuts} <- instant_cuts(),
          times = times(spell4_id, 1),
          {id, time} <- times,
          id in cuts do
        others = for {other, ms} <- times, other not in cuts, do: ms
        {spell4_id, id, time, Enum.any?(others, &(&1 != 0))}
      end

    assert Enum.count(sent, fn {_, _, _, buff?} -> buff? end) > 25
    assert for({spell4_id, id, time, _} <- sent, time != 0, do: {spell4_id, id, time}) == []
  end

  test "a cooldown row that lasts is not sent as 0: the client must keep it on the list" do
    sent =
      for row <- Store.list(:spell4_effects),
          Map.get(row, :effectType) == @cooldown and AuraEffects.lasting?(row),
          times = times(row.spellId, 1),
          is_map_key(times, row.id),
          do: {row.spellId, row.id, times[row.id]}

    assert length(sent) > 25
    assert Enum.filter(sent, fn {_, _, time} -> time == 0 end) == []
  end

  # Spells with an instant cooldown row and the rows' ids.
  defp instant_cuts do
    Store.list(:spell4_effects)
    |> Enum.filter(&(Map.get(&1, :effectType) == @cooldown and not AuraEffects.lasting?(&1)))
    |> Enum.group_by(& &1.spellId, & &1.id)
  end

  # The TimeRemaining of each entry on the caster in the spell's ServerSpellGo, decoded (a row whose
  # prerequisite this caster does not meet has none).
  defp times(spell4_id, class) do
    request = %{spell4_id: spell4_id, user_initiated: false}
    unit = player(class)

    with {caster, actions} <- Caster.cast(Caster.new(), request, unit, 0, world()),
         {:schedule, delay, id} <- List.keyfind(actions, :schedule, 0),
         {_caster, actions} <- Caster.execute(caster, id, unit, delay, world()),
         {:to_all, :server_spell_go, go} <- List.keyfind(actions, :server_spell_go, 1) do
      for %{unit_id: @guid, effects: effects} <- SpellPacketDecode.go(go).targets,
          e <- effects,
          into: %{} do
        {e.spell4_effect_id, e.time_remaining}
      end
    else
      _ -> %{}
    end
  end

  defp player(class) do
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
      properties: PlayerProperties.base(class, 50),
      alive?: true,
      in_combat?: true,
      class: class,
      # (Atomize's cut asks for its fourth tier or higher, Prerequisite 37363: rank 5)
      ability_tiers: %{25_692 => 5},
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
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

defmodule BezgelorWorld.Spell.InstantCutBesideBuffOnAnotherUnitTest do
  @moduledoc """
  The same rule for a cut that lands on a unit other than the caster. No spell of the client's tables has an instant cut
  beside a timed row on another unit, so this test makes one: Affinity's heal (79107), whose cut lands on the healed ally,
  with its Proxy row changed into a Fluff row of 5 s, as Decimate's buff (70635) has.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode

  @effects :bezgelor_data_spell4_effects
  @affinity 79_107
  @cut 207_940
  @proxy 207_749
  @fluff 17

  @caster 0x2000_0001
  @ally 0x2000_0002

  setup do
    {:ok, row} = Store.get(:spell4_effects, @proxy)
    :ets.insert(@effects, {@proxy, Map.merge(row, %{effectType: @fluff, durationTime: 5_000})})
    on_exit(fn -> :ets.insert(@effects, {@proxy, row}) end)
  end

  test "a cut on an ally has 0, the ally's buff its 5000 ms" do
    ally = player(@ally)

    world = %{
      units_near: fn _, _ -> [ally] end,
      unit: fn guid -> if guid == @ally, do: ally end,
      random: fn _min, max -> max end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    request = %{spell4_id: @affinity, target_id: @ally, user_initiated: false}
    {caster, actions} = Caster.cast(Caster.new(), request, player(@caster), 0, world)
    assert {:schedule, delay, id} = List.keyfind(actions, :schedule, 0)
    {_caster, actions} = Caster.execute(caster, id, player(@caster), delay, world)

    assert [{:modify_cooldown_of, @ally, 2, 8, 2, -1000.0}] =
             Enum.filter(actions, &(elem(&1, 0) == :modify_cooldown_of))

    assert {:to_all, :server_spell_go, go} = List.keyfind(actions, :server_spell_go, 1)
    assert [%{unit_id: @ally, effects: effects}] = SpellPacketDecode.go(go).targets
    times = Map.new(effects, &{&1.spell4_effect_id, &1.time_remaining})
    assert %{@cut => 0, @proxy => 5_000} = times
  end

  defp player(guid) do
    %{
      guid: guid,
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
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end
end
