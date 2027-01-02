defmodule BezgelorWorld.Spell.EffectCoverage do
  @moduledoc """
  Which Spell4Effects rows the spell system handles, and counters of the rows
  it ran, by effect type (for telemetry and the portal's coverage view).

  `outcome/1` is the one place that says whether a row is handled; the caster
  emits `[:bezgelor, :spell, :effect]` (measurements `%{count: 1}`, metadata
  `%{type: type, outcome: outcome}`) for every row it runs, plus
  `[:bezgelor, :spell, :effect, :unhandled]` for rows with no handler, and
  bumps the counters here (an ETS table, read by `stats/0`).

  Outcomes: `:handled` (the effect does what the data says), `:visual` (no
  server logic; listed in ServerSpellGo so the client plays it) and
  `:unhandled` (skipped, as NexusForever skips types it has no handler for).
  """

  alias BezgelorWorld.Spell.{AuraEffects, SettlerCampfire, SupportEffects, Traps, UnitEffects, VectorSlide}

  @table :bezgelor_spell_effect_stats

  # Types the caster itself handles: VitalModifier, Damage (and DoTs), Proxy,
  # Activate, QuestAdvanceObjective, Teleport, RapidTransport, SummonMount, SummonVehicle
  # (the same summon, Storm the Gates' bike), UnlockMount,
  # Transference, UnlockActionBar, GiveAbilityPointsToPlayer, UnlockInlaidAugment,
  # GiveSchematic, HousingTeleport, HousingEscape, TitleGrant, LearnDyeColor,
  # UnlockPetFlair, UnlockVanityPet, SummonVanityPet (the last seven were
  # missing here, so telemetry and the portal counted their 1,181 rows as
  # unhandled; the semantic registry's generalisation test found it),
  # GiveAugmentPowerToPlayer, DistributedDamage (a Damage its targets share),
  # Resurrect (the caster offers it to the dead players it hits: it was missing here
  # too, its 20 rows counted as unhandled), AchievementAdvance, GiveItemToPlayer,
  # AddSpell, Disembark, PathXpModify, ModifyRestedXP and PetCastSpell (the zone has the pets cast), and
  # ProxyLinearAE (Spell.LinearProxy) and DamageShields (the shield drain).
  @core [0x01, 0x07, 0x08, 0x1A, 0x2A, 0x41, 0x8B, 0x24, 0x06, 0x7D, 0x05, 0x14, 0x4E, 0x7F, 0x26] ++
          [0x16, 0x74, 0x42, 0x6E, 0x7B, 0x88, 0x89, 0x80, 0x21, 0x10, 0x5C, 0x2B, 0x39, 0x84] ++
          [0x5D, 0x86, 0x6F, 0x13, 0x8A]
  @fluff 0x11

  @doc "Create the counters table. Called from `BezgelorWorld.Application.start/2`."
  @spec init_table() :: :ok
  def init_table do
    if :ets.whereis(@table) == :undefined do
      :ets.new(@table, [:set, :public, :named_table, write_concurrency: true])
    end

    :ok
  end

  @doc "How a Spell4Effects row is handled."
  @spec outcome(map()) :: :handled | :visual | :unhandled
  def outcome(effect) do
    type = Map.get(effect, :effectType, 0)

    cond do
      AuraEffects.handles?(effect) and type in AuraEffects.visual_types() -> :visual
      AuraEffects.handles?(effect) -> :handled
      type == @fluff -> :visual
      type in SupportEffects.client_only_types() -> :visual
      type in UnitEffects.types() -> :handled
      type in SupportEffects.types() and not (type == 0x0A and AuraEffects.periodic?(effect)) -> :handled
      type in @core -> :handled
      # SummonTrap (Spell.Traps): the caster places the trap unit (Zone.Traps). Missing here, its
      # 64 rows counted as unhandled although Caster.dispatch_effect/6 runs them.
      type == Traps.type() -> :handled
      # NpcExecutionDelay: how long the creature stands for its cast (CastMethod.stand_ms/1).
      type == 0x23 -> :handled
      # SettlerCampfire (Spell.SettlerCampfire): the caster puts the fire (Zone.Summons).
      type == SettlerCampfire.type() -> :handled
      # VectorSlide: Portable Black Hole's alone.
      VectorSlide.runs?(effect) -> :handled
      true -> :unhandled
    end
  end

  @doc "Count a row the caster ran (telemetry and the counters)."
  @spec record(map()) :: :ok
  def record(effect) do
    type = Map.get(effect, :effectType, 0)
    outcome = outcome(effect)
    :telemetry.execute([:bezgelor, :spell, :effect], %{count: 1}, %{type: type, outcome: outcome})

    if outcome == :unhandled,
      do: :telemetry.execute([:bezgelor, :spell, :effect, :unhandled], %{count: 1}, %{type: type})

    try do
      :ets.update_counter(@table, {type, outcome}, 1, {{type, outcome}, 0})
    rescue
      ArgumentError -> :ok
    end

    :ok
  end

  @doc "Rows run since start: `%{{type, outcome} => count}`."
  @spec stats() :: %{{non_neg_integer(), atom()} => non_neg_integer()}
  def stats do
    @table |> :ets.tab2list() |> Map.new()
  rescue
    ArgumentError -> %{}
  end

  @doc "Reset the counters (tests, the portal)."
  @spec reset() :: :ok
  def reset do
    :ets.delete_all_objects(@table)
    :ok
  rescue
    ArgumentError -> :ok
  end

  @class_spell_fields [
    :spell4IdInnateAbilityActive00,
    :spell4IdInnateAbilityActive01,
    :spell4IdInnateAbilityActive02,
    :spell4IdInnateAbilityPassive00,
    :spell4IdInnateAbilityPassive01,
    :spell4IdInnateAbilityPassive02,
    :spell4IdAttackPrimary00,
    :spell4IdAttackPrimary01,
    :spell4IdAttackUnarmed00,
    :spell4IdAttackUnarmed01
  ]

  @doc """
  A class's kit up to `level`: its SpellLevel abilities (tier 1, no
  prerequisite), its Class table innate and attack spells, and every spell
  they lead to (`closure/1`). Spell4 ids.
  """
  @spec class_kit(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  def class_kit(class_id, level \\ 15) do
    from_levels =
      for entry <- BezgelorData.Store.get_class_spell_levels(class_id),
          entry.characterLevel <= level and Map.get(entry, :prerequisiteId, 0) == 0,
          do: entry.spell4Id

    from_class =
      case BezgelorData.Store.get_class(class_id) do
        {:ok, class} -> for f <- @class_spell_fields, id = Map.get(class, f, 0), id > 0, do: id
        :error -> []
      end

    closure(from_levels ++ from_class)
  end

  @doc """
  The spells `roots` lead to, themselves included: proxies (Proxy dataBits00
  or its Spell4Base with dataBits08 = 1, a periodic Proxy's dataBits01;
  ProxyLinearAE, ProxyChannel, ProxyChannelVariableTime; each
  ProxyRandomExclusive choice), Proc spells, PetCastSpell, Spell4Thresholds
  rows, the class mechanic's alternate spell and `Spell.DesignedLinks`.
  """
  @spec closure([non_neg_integer()]) :: [non_neg_integer()]
  def closure(roots), do: roots |> do_closure(MapSet.new()) |> MapSet.to_list() |> Enum.sort()

  defp do_closure([], seen), do: seen

  defp do_closure([id | rest], seen) do
    if MapSet.member?(seen, id) do
      do_closure(rest, seen)
    else
      case BezgelorData.Store.get(:spells, id) do
        {:ok, spell4} -> do_closure(refs(spell4) ++ rest, MapSet.put(seen, id))
        :error -> do_closure(rest, seen)
      end
    end
  end

  defp refs(spell4) do
    alias BezgelorData.Store

    alternate = List.wrap(Map.get(Store.get_spell4_aura(spell4.id), :spell4IdMechanicAlternateSpell))
    thresholds = for row <- Store.get_spell4_thresholds(spell4.id), do: row.spell4IdToCast

    effects =
      Enum.flat_map(Store.get_spell4_effects(spell4.id), fn e ->
        bits = fn i -> Map.get(e, :"dataBits0#{i}", 0) || 0 end

        case Map.get(e, :effectType, 0) do
          0x1A ->
            first =
              if bits.(8) == 1,
                do: with({:ok, s} <- Store.get_spell4_for_tier(bits.(0), 1), do: [s.id], else: (_ -> [])),
                else: [bits.(0)]

            first ++ [bits.(1)]

          type when type in [0x13, 0x19, 0x5E] -> [bits.(0)]
          # PetCastSpell: the pet's summon spell and the spell the pet casts.
          0x6F -> [bits.(0), bits.(1)]
          0x60 -> for i <- [0, 2, 4, 6, 8], do: bits.(i)
          0x0E -> [bits.(1)]
          _ -> []
        end
      end)

    (alternate ++ thresholds ++ effects ++ BezgelorWorld.Spell.DesignedLinks.reachable(spell4))
    |> Enum.filter(&(is_integer(&1) and &1 > 0))
  end

  @doc """
  Coverage of a set of Spell4 ids (their effect rows): `%{rows, handled,
  visual, unhandled, by_type: %{type => %{outcome => n}}}`.
  """
  @spec coverage([non_neg_integer()]) :: map()
  def coverage(spell4_ids) do
    rows = Enum.flat_map(spell4_ids, &BezgelorData.Store.get_spell4_effects/1)

    by_type =
      Enum.reduce(rows, %{}, fn e, acc ->
        type = Map.get(e, :effectType, 0)
        Map.update(acc, type, %{outcome(e) => 1}, &Map.update(&1, outcome(e), 1, fn n -> n + 1 end))
      end)

    counts = Enum.frequencies_by(rows, &outcome/1)

    %{
      rows: length(rows),
      handled: Map.get(counts, :handled, 0),
      visual: Map.get(counts, :visual, 0),
      unhandled: Map.get(counts, :unhandled, 0),
      by_type: by_type
    }
  end
end
