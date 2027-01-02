defmodule BezgelorWorld.Scripts.BayOfBetrayal.Canimid do
  @moduledoc """
  Varmintron (68206) and Gopherzoid (68207), the augmented canimids of the Trial of Cunning: the encounter blocks of `bay-of-betrayal.json` (their abilities on the
  generic runner) plus the part of the walkthrough that is not a rotation ([QT]: "burn down both of them simultaneously, and then mind-control both of them
  simultaneously to have them dig a hole to the next area"; "DPS them down until you get the group warning that they're able to be controlled"):

    * at 12 percent of their health they cannot be killed any more and cast Susceptible (Spell4 77378, 10 s) and tell the map script (`canimid_low`);
    * when both are low the map script opens the window; a canimid is controlled from the third pulse of Technopathy's Communing;
      both controlled at once win (the map script tells them to `controlled`: they dig, Spell4 77266, and go);
    * when the window closes with the pair not controlled the map script tells them to `recuperate`: Recuperating (77295, a 15 s channel that heals) puts them
      back at 40 percent and the fight goes on.

  The battery in the middle of the room, which floods three of four quadrants, and the charge are the map script's (`Scripts.BayOfBetrayal`).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  defp cfg(ctx), do: Map.fetch!(args(ctx).extra, "canimid")

  @impl true
  def on_load(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], Map.put(state(ctx), :canimid, :fight)} end)

  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      s = state(ctx)

      case Context.owner(ctx) do
        %{health_pct: pct, alive?: true, guid: guid, creature_id: cid} when pct <= 12.0 ->
          if Map.get(s, :canimid) == :fight, do: low(guid, cid, s, ctx), else: :ok

        _ ->
          :ok
      end
    end)
  end

  # It will not die: it waits to be controlled.
  defp low(guid, cid, s, ctx) do
    c = cfg(ctx)
    Logger.info("[Dungeon] Bay of Betrayal: canimid #{cid} is low and waits to be controlled", zone_id: ctx.world_id)
    mechanic("low", cid)

    {[{:set_flags, :self, %{invulnerable: true}}, {:cast, :self, c["susceptible"], :self}, {:signal, :map, "canimid_low", %{guid: guid, creature: cid}}], Map.put(s, :canimid, :low)}
  end

  @impl true
  def on_signal("recuperate", _data, ctx) do
    c = cfg(ctx)
    Logger.info("[Dungeon] Bay of Betrayal: a canimid recuperates", zone_id: ctx.world_id)
    mechanic("recuperate", "started")
    {[{:cast, :self, c["recuperate"], :self}, {:timer, :recuperated, c["recuperate_ms"]}], Map.put(state(ctx), :canimid, :recuperating)}
  end

  def on_signal("controlled", _data, ctx) do
    c = cfg(ctx)
    mechanic("controlled", "dig")

    {[{:cancel_timer, :recuperated}, {:set_flags, :self, %{invulnerable: true, passive: true}}, {:auto_attack, :self, false}, {:cast, :self, c["dig"], :self}], Map.put(state(ctx), :canimid, :controlled)}
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:recuperated, _data, ctx) do
    if Map.get(state(ctx), :canimid) == :recuperating do
      pct = cfg(ctx)["recuperate_to_pct"]
      {[{:set_health, :self, {:pct, pct}}, {:set_flags, :self, %{invulnerable: false}}], Map.put(state(ctx), :canimid, :fight)}
    else
      :ok
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[
         {:cancel_timer, :recuperated},
         {:set_flags, :self, %{invulnerable: false}},
         {:signal, :map, "canimid_reset", %{guid: ctx.owner}}
       ], Map.put(state(ctx), :canimid, :fight)}
    end)
  end

  defp mechanic(name, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Varmintron and Gopherzoid", mechanic: name, outcome: to_string(outcome)})
end
