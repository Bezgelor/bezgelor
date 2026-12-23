defmodule BezgelorWorld.Scripts.GuardiansOfTheGrove do
  @moduledoc """
  Guardians of the Grove (public event 523, Blighthaven's Grove of Hope, world 1061): the Strain attacks Drusera's Tree of Life, and the
  daily quest 9200 asks a group to "defend the Tree of Life against the Strain by repelling their attack, or cleansing it of corruption".

  This script starts the event and rests it. The Tree of Life by the grove's centre (Creature2 56145) opens a yes or no window (Spell4 62587,
  "PE523 - Begin Event - Y/N CSI"); a yes starts the event. After an event the grove rests, and a yes gets the client's own line that the
  battle is over for now (LocalizedText 525520; the client also has a countdown to the next one, 525521, but no length for it). A yes while the
  battle runs starts nothing, and gets the line that it has begun (530671).

  The battle itself is `GuardiansOfTheGrove.Battle` (its places, waves and scale: `Plan`; its blows: `Fight`), the sproutlings' three grow
  spells are `GuardiansOfTheGrove.Grow`. What is the client's and what is designed: docs/design/designed-values.md, "Guardians of the Grove".
  """
  use BezgelorWorld.Script, map: 1061, name: "GuardiansOfTheGrove", objectives: [17_625]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.GuardiansOfTheGrove.Plan

  @event 523
  # "PE523 - Begin Event - Y/N CSI"
  @begin_spell 62_587
  # "The battle for the Grove of Hope is over... for now. Guardians will be needed to defend it from the Strain again soon!"
  @over_text 525_520

  # "The battle for the Grove of Hope has begun!"
  @begun_text 530_671

  # How long the grove rests after a battle won and after one lost (designed).
  @rest_won_ms 600_000
  @rest_lost_ms 120_000

  @doc "How long the grove rests after `result` (`:success` or `:failure`), in ms; a battle that ended quietly rests none."
  def rest_ms(:success), do: @rest_won_ms
  def rest_ms(:failure), do: @rest_lost_ms
  def rest_ms(_result), do: 0

  @impl true
  def on_load(_ctx), do: {[], %{ready_at: nil}}

  @impl true
  def on_interaction_answer(player, @begin_spell, :succeeded, ctx) do
    cond do
      BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event] != nil ->
        [line(player, @begun_text)]

      resting?(ctx) ->
        [line(player, @over_text)]

      true ->
        [{:public_event, :start, @event}]
    end
  end

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    told =
      if result in [:success, :failure],
        do:
          for(
            p <- Context.players_in_range(ctx, Plan.centre(), Plan.radius()),
            do: line(p.guid, @over_text)
          ),
        else: []

    {told, %{state(ctx) | ready_at: now(ctx) + rest_ms(result)}}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # A battle that runs hears who struck down one of the Strain: an event's own script is told of no creature's death.
  @impl true
  def on_unit_death(%{type: :creature, creature_id: id}, killer, _ctx) when is_integer(killer),
    do:
      for(
        ^id <- Plan.foes(),
        do: {:signal, {:public_event, @event}, :killed, %{killer: killer}}
      )

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  defp resting?(ctx) do
    ready_at = state(ctx).ready_at
    is_integer(ready_at) and now(ctx) < ready_at
  end

  defp line(player, text),
    do:
      {:packet, player, ServerStoryPanelCustomShow.new(:informational, text, duration_ms: 8_000)}
end
