defmodule BezgelorWorld.Scripts.PoisonBarrels do
  @moduledoc """
  The puddle round a Poison Barrel (Creature2 21627, "Little Barrels of Death" 5265): who stands in it is poisoned.

  Hazard row 50, "Poison": "Prolonged exposure to this poison will cause serious damage." A recording of the live game
  (https://www.youtube.com/watch?v=wnkfPYwQB28&t=1185, 2014-10-03) shows it at the five barrels the player went to, with
  and without the quest:

    * the meter comes at 0 and rises by 5 % every half second (0 to 55 at 19:50, 0 to 75 at 25:33): the row's
      `meterChangeRate` 1 of its `meterMaxValue` 20, once per half second. The client's window shows a hazard in percent of
      its maximum (`UI/Hazards/hazards.lua`), and the row's thresholds are percent too;
    * the row's first spell (29021, "Exposed to toxic fumes", threshold 1 %) comes with the meter's first step, and
      at 60 % the second (29022) takes its place: at 28:20.9 its icon comes as the meter turns to 60, and the first goes;
    * all of it goes at once when the player walks out, and the next barrel starts at 0 again.

  At 100 % the row's `spell4IdDamage` runs: 29025, "Suffering 425 magic damage every 0.5s". A beta recording
  (https://www.youtube.com/watch?v=GSE2S4qVyqo&t=273, level 17) shows it: once every half second the combat log says
  "Poison affects" the player "for 366 Magic damage", then 373, 348, 328, 322, 351, 327, 355. That is 425 after a
  spread and the player's magic mitigation. (They lie further apart than the server's spread allows:
  docs/design/designed-values.md.) The health goes down and the shield stays as it was. The spell's Proxy, 40375
  "Enviro Hazard Health Regen Debuff", comes with it.

  The server deals the damage, as in the Everstar pools: a spell of the player's on themselves hurts them nothing, and the
  Damage row has a multiplier (`dataBits00`) of 0, which the client's own formula makes 0 of.

  No table ties the row to the barrel (derived). Designed (docs/design/designed-values.md, Hazards): the puddle's radius.
  """
  use BezgelorWorld.Script, creature: [21_627], range: 5.0

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerCombatLog
  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BossKit

  @hazard 50
  @pulse_ms 500
  @damage_effect 0x08
  # A hit's spread in percent (`Spell.DamageCalculator`), and CombatResult Hit.
  @spread 95..102
  @hit 2

  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_enter_range(%{guid: guid}, ctx) do
    meters = Context.state(ctx)

    case Hazard.entry(@hazard) do
      nil ->
        :ok

      entry ->
        # (One timer for all who stand here: it runs while anybody does.)
        timer = if meters == %{}, do: [{:timer, :pulse, @pulse_ms}], else: []
        {Hazard.packets(guid, entry, 0, :enable) ++ timer, Map.put(meters, guid, 0.0)}
    end
  end

  @impl true
  def on_exit_range(%{guid: guid}, ctx) do
    meters = Context.state(ctx)

    case Hazard.entry(@hazard) do
      entry when is_map(entry) and is_map_key(meters, guid) ->
        auras =
          for spell <- [spell_at(entry, meters[guid])],
              spell != nil,
              do: {:remove_aura, guid, spell}

        {auras ++ Hazard.packets(guid, entry, 0, :remove), Map.delete(meters, guid)}

      _ ->
        :ok
    end
  end

  @impl true
  def on_timer(:pulse, _data, ctx) do
    entry = Hazard.entry(@hazard)
    # Leaving the map clears range membership without on_exit_range. The same player may already
    # be back elsewhere on the map by the next pulse.
    meters = Map.filter(Context.state(ctx), fn {guid, _} -> Context.in_range?(ctx, guid) end)

    if meters == %{} or entry == nil do
      {[], %{}}
    else
      risen =
        Map.new(meters, fn {guid, value} ->
          {guid, min(value + entry.meterChangeRate, entry.meterMaxValue * 1.0)}
        end)

      actions =
        Enum.flat_map(risen, fn {guid, value} -> pulse(guid, entry, meters[guid], value, ctx) end)

      {actions ++ [{:timer, :pulse, @pulse_ms}], risen}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # One half second of player `guid`: the meter from `old` to `value`, the spell of its threshold, and the damage of a
  # full one.
  defp pulse(guid, entry, old, value, ctx) do
    meter =
      if value == old,
        do: [],
        else: Hazard.packets(guid, entry, value, :update, tier(entry, value))

    switch =
      case {spell_at(entry, old), spell_at(entry, value)} do
        {same, same} ->
          []

        {from, to} ->
          if(from, do: [{:remove_aura, guid, from}], else: []) ++ [{:apply_aura, guid, to}]
      end

    meter ++ switch ++ if(value >= entry.meterMaxValue, do: poison(guid, entry, ctx), else: [])
  end

  defp poison(guid, entry, ctx) do
    spell = entry.spell4IdDamage

    case Context.player(ctx, guid) do
      %{alive?: true} = player ->
        raw = round(damage(spell) * Enum.random(@spread) / 100)
        hurt = BossKit.mitigated(ctx, player, raw, BossKit.magic())

        [
          {:apply_aura, guid, spell},
          {:packet, guid, log(player, spell, raw, hurt)},
          {:hurt, guid, hurt, nil}
        ]

      _ ->
        []
    end
  end

  # The combat log's line, from which the client also makes the floating number: the player is caster and target.
  # (Overkill and killed as `Spell.DamageCalculator.land/2` has them.)
  defp log(%{guid: guid, health: health}, spell, raw, hurt) do
    %ServerCombatLog{
      entry:
        {:damage,
         %{
           mitigated_damage: hurt,
           raw_damage: raw,
           shield: 0,
           absorption: 0,
           overkill: max(hurt - health, 0),
           glance: 0,
           target_vulnerable: false,
           killed: hurt >= health,
           periodic: false,
           damage_type: BossKit.magic(),
           effect_type: @damage_effect,
           cast_data: %{caster_id: guid, target_id: guid, spell4_id: spell, combat_result: @hit}
         }}
    }
  end

  @doc "The damage of a full meter's half second before spread and mitigation: the flat amount in the Damage row of `spell4_id` (425 for 29025)."
  @spec damage(non_neg_integer()) :: non_neg_integer()
  def damage(spell4_id) do
    Enum.find_value(Store.get_spell4_effects(spell4_id), 0, fn e ->
      if Map.get(e, :effectType) == @damage_effect, do: Map.get(e, :dataBits01) || 0
    end)
  end

  # The spell of the threshold `value` has reached. (The row's thresholds are percent of the maximum.)
  defp spell_at(entry, value),
    do: Hazard.spell(entry, tier(entry, value))

  defp tier(entry, value), do: Hazard.tier(entry, value / entry.meterMaxValue * 100)
end
