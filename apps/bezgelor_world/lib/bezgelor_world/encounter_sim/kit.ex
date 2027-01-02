defmodule BezgelorWorld.EncounterSim.Kit do
  @moduledoc """
  What an encounter-simulator bot can do: its class's abilities up to its
  level, sorted by what their spell effects do (read from Spell4Effects,
  one proxy level deep), and its gear.

    * `:damage` - deals damage (SpellEffectType Damage 8);
    * `:heal` - heals (Heal 10);
    * `:interrupt` - applies an interrupting crowd control (CCStateSet 4 with
      a state `BezgelorWorld.Spell.InterruptArmor.stops_cast?/1` accepts).

  Gear (designed, docs/design/designed-values.md "Encounter simulator"): one
  level `level-2..level` item per armor slot of the class's armor type, and a
  weapon of its weapon type, by tier:

    * `:quest` (default) - quality green (else blue), the lowest item id of
      each: the quest gear a level-appropriate player would wear;
    * `:dungeon` - quality purple, the highest item power of each: what a
      level-50 group brings to a world boss after the veteran dungeons (a
      Warrior: about 46,000 health, 10,000 armor);
    * `:raid` - quality orange, the highest item power of each.
  """

  alias BezgelorCore.ItemClass
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.InterruptArmor

  @damage 0x08
  @heal 0x0A
  @cc_state_set 0x04
  @proxy 0x1A

  # Item2Type: the class's weapon, and its armor's six slot types (chest, legs, head, shoulder, feet, hands).
  @weapon %{1 => 51, 2 => 204, 3 => 46, 4 => 79, 5 => 48, 7 => 45}
  @heavy [15, 16, 17, 18, 19, 20]
  @medium [8, 9, 10, 11, 12, 13]
  @light [1, 2, 3, 4, 5, 6]
  @armor %{1 => @heavy, 2 => @heavy, 4 => @medium, 5 => @medium, 3 => @light, 7 => @light}
  # 92093 "Scaling Item Test": a test item of the client's table, no gear a player can have.
  @test_items [92_093]
  # EquippedItem: the primary weapon slot (DefaultAttack).
  @weapon_slot 16

  @doc """
  The class's abilities by kind: `%{damage: [base ids], heal: [...],
  interrupt: [...], all: [...], spell4: %{base => tier-1 Spell4 id}}`.
  """
  @spec abilities(non_neg_integer(), non_neg_integer()) :: map()
  def abilities(class, level) do
    key = {__MODULE__, :abilities, class, level}

    case :persistent_term.get(key, nil) do
      nil ->
        kit = build(class, level)
        :persistent_term.put(key, kit)
        kit

      kit ->
        kit
    end
  end

  defp build(class, level) do
    bases =
      class
      |> Store.get_class_spell_levels()
      |> Enum.filter(&(&1.characterLevel <= level and &1.prerequisiteId == 0))
      |> Enum.flat_map(fn e ->
        case Store.get(:spells, e.spell4Id) do
          {:ok, s} -> [{s.base_spell_id, e.spell4Id}]
          :error -> []
        end
      end)
      |> Enum.uniq_by(&elem(&1, 0))

    kinds = for {base, spell4} <- bases, do: {base, kinds(spell4)}

    %{
      damage: for({b, k} <- kinds, :damage in k, :heal not in k, do: b),
      heal: for({b, k} <- kinds, :heal in k, do: b),
      interrupt: for({b, k} <- kinds, :interrupt in k, do: b),
      all: Enum.map(bases, &elem(&1, 0)),
      spell4: Map.new(bases)
    }
  end

  defp kinds(spell4_id, depth \\ 0) do
    effects = List.wrap(Store.get_spell4_effects(spell4_id))

    own =
      Enum.flat_map(effects, fn e ->
        case {Map.get(e, :effectType), Map.get(e, :dataBits00)} do
          {@damage, _} -> [:damage]
          {@heal, _} -> [:heal]
          {@cc_state_set, cc} when is_integer(cc) -> if InterruptArmor.stops_cast?(cc), do: [:interrupt], else: []
          _ -> []
        end
      end)

    proxied =
      if depth < 1 do
        for %{effectType: @proxy, dataBits00: id} <- effects, is_integer(id), id > 0, k <- kinds(id, depth + 1), do: k
      else
        []
      end

    Enum.uniq(own ++ proxied)
  end

  @doc "The bot's equipment: `[%{item_id, slot}]` (see the moduledoc)."
  @spec gear(non_neg_integer(), non_neg_integer(), :quest | :dungeon | :raid) :: [map()]
  def gear(class, level, tier \\ :quest) do
    key = {__MODULE__, :gear, class, level, tier}

    case :persistent_term.get(key, nil) do
      nil ->
        g = build_gear(class, level, tier)
        :persistent_term.put(key, g)
        g

      g ->
        g
    end
  end

  # Item2 quality ids by tier (ItemQuality: 2 Average/green, 3 Good/blue, 4 Excellent/purple, 5 Superb/orange).
  @tier_quality %{quest: [2, 3], dungeon: [4], raid: [5]}

  defp build_gear(class, level, tier) do
    qualities = Map.fetch!(@tier_quality, tier)

    candidates =
      Store.list(:items)
      |> Enum.filter(
        &(&1.required_level in (level - 2)..level and &1.quality_id in qualities and ItemClass.allows?(&1.class_required, class) and
            &1.id not in @test_items)
      )

    pick = fn type ->
      of_type = Enum.filter(candidates, &(&1.type_id == type))

      case tier do
        :quest -> of_type |> Enum.sort_by(&{&1.quality_id, &1.id}) |> List.first()
        _ -> Enum.max_by(of_type, &{&1.power_level || 0, -&1.id}, fn -> nil end)
      end
    end

    armor =
      for {type, slot} <- Enum.with_index(Map.get(@armor, class, []), 0), item = pick.(type), item != nil,
          do: %{item_id: item.id, slot: slot}

    weapon =
      case Map.get(@weapon, class) && pick.(@weapon[class]) do
        nil -> []
        item -> [%{item_id: item.id, slot: @weapon_slot}]
      end

    armor ++ weapon
  end
end
